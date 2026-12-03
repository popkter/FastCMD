//! Conservative, non-executing analysis. Dynamic commands can declare their device mode.
use crate::models::tool::{
    AndroidDeviceMode, ExecutorKind, ParameterKind, ToolDefinition, ToolSection,
};
use std::collections::{HashMap, VecDeque};
use std::iter::Peekable;
use std::str::Chars;

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize)]
pub struct AdbAnalysis {
    pub uses_adb: bool,
    pub needs_device: bool,
    pub explicit_target: bool,
    pub reason: String,
}

impl AdbAnalysis {
    fn declaration(uses_adb: bool, needs_device: bool, reason: &str) -> Self {
        Self {
            uses_adb,
            needs_device,
            explicit_target: false,
            reason: reason.into(),
        }
    }
}

#[derive(Default)]
struct Calls {
    count: usize,
    needs_device: bool,
    explicit_target: bool,
}

impl Calls {
    fn record(&mut self, arguments: impl IntoIterator<Item = impl AsRef<str>>) {
        self.count += 1;
        let mut arguments = arguments.into_iter();
        let mut targeted = false;
        while let Some(argument) = arguments.next() {
            let argument = argument.as_ref();
            if !argument.starts_with('-') {
                let host = matches!(
                    argument.to_ascii_lowercase().as_str(),
                    "devices"
                        | "version"
                        | "help"
                        | "start-server"
                        | "kill-server"
                        | "connect"
                        | "disconnect"
                        | "pair"
                        | "mdns"
                        | "server-status"
                        | "host-features"
                        | "track-devices"
                );
                self.needs_device |= !host && !targeted;
                break;
            }
            targeted |= matches!(argument, "-s" | "-t" | "-d" | "-e");
            if matches!(argument, "-s" | "-t" | "-H" | "-P" | "-L") {
                arguments.next();
            }
        }
        self.explicit_target |= targeted;
    }
}

fn is_adb(program: &str) -> bool {
    let name = program.rsplit(['/', '\\']).next().unwrap_or(program);
    name.eq_ignore_ascii_case("adb") || name.eq_ignore_ascii_case("adb.exe")
}

// Command fields may contain a quoted path and inline arguments. Backslashes in
// a Windows path are literal and the executor's separate args are already split.
fn command_words(source: &str) -> Vec<String> {
    let mut words = Vec::new();
    let mut token = String::new();
    let mut quote = None;
    for ch in source.chars() {
        match quote {
            Some(end) if ch == end => quote = None,
            Some(_) => token.push(ch),
            None if matches!(ch, '\'' | '"') => quote = Some(ch),
            None if ch.is_whitespace() => {
                if !token.is_empty() {
                    words.push(std::mem::take(&mut token));
                }
            }
            None => token.push(ch),
        }
    }
    if quote.is_some() {
        return Vec::new();
    }
    if !token.is_empty() {
        words.push(token);
    }
    words
}

pub fn analyze_adb_usage(
    tool: &ToolDefinition,
    read_external: &dyn Fn(&str) -> Option<String>,
) -> AdbAnalysis {
    let executor = &tool.executor;
    match executor.android_device_mode {
        AndroidDeviceMode::None => {
            return AdbAnalysis::declaration(false, false, "已声明不使用 Android 设备。")
        }
        AndroidDeviceMode::Use => {
            return AdbAnalysis::declaration(true, true, "已声明使用 Android 设备。")
        }
        AndroidDeviceMode::Auto => {}
    }
    let requires = |name: &str| {
        executor
            .requirements
            .iter()
            .any(|r| r.eq_ignore_ascii_case(name))
    };
    let device = requires("android_device")
        || tool
            .parameters
            .iter()
            .any(|p| p.kind == ParameterKind::AndroidDevice);
    let declared = device || requires("adb");
    let declaration = || AdbAnalysis::declaration(true, device, "根据工具的 Android 依赖声明。");
    if declared && tool.section == ToolSection::Preset {
        return declaration();
    }

    let words = command_words(&executor.command);
    let mut kind = executor.kind;
    let mut unreadable = false;
    let mut source = executor.command.as_str();
    let external;
    if !source.contains(['\r', '\n']) && !matches!(kind, ExecutorKind::Url | ExecutorKind::Internal)
    {
        let mut fields = words.iter();
        let first = fields.next().and_then(|word| {
            if matches!(word.as_str(), "&" | ".")
                || word.trim_start_matches('@').eq_ignore_ascii_case("call")
            {
                fields.next()
            } else {
                Some(word)
            }
        });
        if let Some((path, script_kind)) = first.and_then(|p| script_kind(p).map(|k| (p, k))) {
            // Only the entry script is read. Imports and wrappers are never followed.
            external = read_external(path).filter(|s| s.len() <= 1024 * 1024);
            if let Some(contents) = &external {
                source = contents.trim_start_matches('\u{feff}');
                kind = script_kind;
            } else {
                unreadable = true;
            }
        }
    }
    let mut calls = Calls::default();
    match kind {
        ExecutorKind::Process => {
            if let Some((program, args)) = words.split_first() {
                if is_adb(program) {
                    calls.record(args.iter().chain(&executor.args));
                }
            }
        }
        ExecutorKind::Bash | ExecutorKind::Powershell | ExecutorKind::Batch => {
            shell_calls(source, kind, &mut calls)
        }
        ExecutorKind::Python => python_calls(source, &mut calls),
        ExecutorKind::Url | ExecutorKind::Internal => {}
    }
    if calls.count > 0 {
        AdbAnalysis {
            uses_adb: true,
            needs_device: device || calls.needs_device,
            explicit_target: calls.explicit_target,
            reason: format!("识别到 {} 处 ADB 调用。", calls.count),
        }
    } else if declared {
        declaration()
    } else {
        AdbAnalysis::declaration(
            false,
            false,
            if unreadable {
                "无法读取外部脚本；可手动选择“使用”。"
            } else {
                "未识别到 ADB 调用；动态命令或外部封装可手动选择“使用”。"
            },
        )
    }
}

fn script_kind(path: &str) -> Option<ExecutorKind> {
    match path.rsplit_once('.')?.1.to_ascii_lowercase().as_str() {
        "py" => Some(ExecutorKind::Python),
        "ps1" => Some(ExecutorKind::Powershell),
        "sh" => Some(ExecutorKind::Bash),
        "bat" | "cmd" => Some(ExecutorKind::Batch),
        _ => None,
    }
}

#[derive(Default)]
struct Word {
    text: String,
    quoted: bool,
}

fn finish_word(words: &mut Vec<Word>, word: &mut Word) {
    if !word.text.is_empty() || word.quoted {
        words.push(std::mem::take(word));
    }
}

fn is_assignment(word: &str) -> bool {
    word.split_once('=').is_some_and(|(name, _)| {
        !name.is_empty()
            && !name.starts_with(|c: char| c.is_ascii_digit())
            && name.chars().all(|c| c == '_' || c.is_ascii_alphanumeric())
    })
}

fn finish_command(words: &mut Vec<Word>, kind: ExecutorKind, invocation: bool, calls: &mut Calls) {
    let mut arguments = words.drain(..);
    let program = arguments.find(|w| {
        let word = w.text.trim_start_matches('@');
        w.quoted
            || !(is_assignment(word)
                || matches!(
                    word.to_ascii_lowercase().as_str(),
                    "call" | "then" | "do" | "else" | "if" | "elif" | "!"
                ))
    });
    if let Some(program) = program {
        if (kind != ExecutorKind::Powershell || invocation || !program.quoted)
            && is_adb(program.text.trim_start_matches('@'))
        {
            calls.record(arguments.map(|w| w.text));
        }
    }
}

fn heredoc(chars: &mut Peekable<Chars<'_>>) -> Option<(String, bool)> {
    let strip_tabs = chars.next_if_eq(&'-').is_some();
    while chars.next_if(|c| matches!(c, ' ' | '\t')).is_some() {}
    let quote = chars.next_if(|c| matches!(c, '"' | '\''));
    let mut delimiter = String::new();
    while let Some(ch) = chars.next_if(|c| c.is_alphanumeric() || matches!(c, '_' | '-' | '.')) {
        delimiter.push(ch);
    }
    if let Some(quote) = quote {
        chars.next_if_eq(&quote)?;
    }
    (!delimiter.is_empty()).then_some((delimiter, strip_tabs))
}

fn shell_calls(source: &str, kind: ExecutorKind, calls: &mut Calls) {
    let powershell = kind == ExecutorKind::Powershell;
    let bash = kind == ExecutorKind::Bash;
    let escape = if powershell {
        '\x60'
    } else if bash {
        '\\'
    } else {
        '^'
    };
    let mut docs: VecDeque<(String, bool)> = VecDeque::new();
    let mut here_string = None;
    let mut block_comment = false;
    let mut quote = None;
    let mut word = Word::default();
    let mut words = Vec::new();
    let mut invocation = false;
    for line in source.lines() {
        let mut line = line;
        if let Some((delimiter, strip_tabs)) = docs.front() {
            let candidate = if *strip_tabs {
                line.trim_start_matches('\t')
            } else {
                line
            };
            if candidate == delimiter {
                docs.pop_front();
            }
            continue;
        }
        if let Some(end) = here_string {
            let Some(rest) = line.strip_prefix(end).and_then(|s| s.strip_prefix('@')) else {
                continue;
            };
            here_string = None;
            line = rest;
        }
        if kind == ExecutorKind::Batch && quote.is_none() {
            let content = line.trim_start().trim_start_matches('@');
            if content.starts_with("::")
                || content
                    .split_whitespace()
                    .next()
                    .is_some_and(|s| s.eq_ignore_ascii_case("rem"))
            {
                continue;
            }
        }
        let mut chars = line.chars().peekable();
        let mut continued = false;
        while let Some(ch) = chars.next() {
            if block_comment {
                if ch == '#' && chars.next_if_eq(&'>').is_some() {
                    block_comment = false;
                }
                continue;
            }
            if ch == escape && quote != Some('\'') {
                if let Some(next) = chars.next_if(|c| !bash || "\\\"$\x60;&| #".contains(*c)) {
                    word.text.push(next);
                    continue;
                }
                if chars.peek().is_none() {
                    continued = true;
                    break;
                }
            }
            if let Some(end) = quote {
                if ch == end {
                    quote = None;
                } else {
                    word.text.push(ch);
                }
            } else if ch == '$' && (powershell || bash) && chars.next_if_eq(&'{').is_some() {
                // A braced variable is part of this word, even when its name is adb.
                word.text.push_str("${");
                let mut depth = 1;
                for c in chars.by_ref() {
                    word.text.push(c);
                    match c {
                        '{' => depth += 1,
                        '}' => {
                            depth -= 1;
                            if depth == 0 {
                                break;
                            }
                        }
                        _ => {}
                    }
                }
            } else if powershell && ch == '<' && chars.next_if_eq(&'#').is_some() {
                block_comment = true;
            } else if powershell
                && ch == '@'
                && chars.peek().is_some_and(|c| matches!(c, '"' | '\''))
                && chars.clone().skip(1).all(char::is_whitespace)
            {
                here_string = chars.next();
                break;
            } else if bash && ch == '<' && chars.next_if_eq(&'<').is_some() {
                // A here-string (<<<) has no subsequent body.
                if chars.next_if_eq(&'<').is_none() {
                    if let Some(doc) = heredoc(&mut chars) {
                        docs.push_back(doc);
                    }
                }
            } else if matches!(ch, '"' | '\'') {
                word.quoted |= word.text.is_empty();
                quote = Some(ch);
            } else if ch == '#'
                && word.text.is_empty()
                && !word.quoted
                && kind != ExecutorKind::Batch
            {
                break;
            } else if ";&|{}()".contains(ch) {
                finish_word(&mut words, &mut word);
                finish_command(&mut words, kind, invocation, calls);
                invocation = ch == '&' && chars.next_if_eq(&'&').is_none();
            } else if ch.is_whitespace() {
                finish_word(&mut words, &mut word);
            } else {
                word.text.push(ch);
            }
        }
        if continued {
            continue;
        }
        if quote.is_some() {
            word.text.push('\n');
        } else {
            finish_word(&mut words, &mut word);
            finish_command(&mut words, kind, invocation, calls);
            invocation = false;
        }
    }
}

// Python analysis recognizes only literal arguments to a small set of process
// APIs. Keeping strings as single tokens prevents docstrings and printed code
// from turning into invocations; dynamic expressions have no literal value.
#[derive(Debug, PartialEq)]
enum PyToken {
    Name(String),
    Text(String),
    Symbol(char),
    End,
    Dynamic,
}
use PyToken::{End, Name, Symbol, Text};

fn python_string(chars: &mut Peekable<Chars<'_>>, quote: char, raw: bool) -> Option<String> {
    let triple = chars.clone().take(2).eq([quote, quote]);
    if triple {
        chars.next();
        chars.next();
    }
    let mut text = String::new();
    while let Some(ch) = chars.next() {
        if ch == quote {
            if !triple {
                return Some(text);
            }
            if chars.clone().take(2).eq([quote, quote]) {
                chars.next();
                chars.next();
                return Some(text);
            }
        }
        if ch == '\\' {
            let escaped = chars.next()?;
            if raw {
                text.push('\\');
                text.push(escaped);
                continue;
            }
            match escaped {
                '\\' | '\'' | '"' => text.push(escaped),
                'n' => text.push('\n'),
                'r' => text.push('\r'),
                't' => text.push('\t'),
                '\n' => {}
                other => {
                    text.push('\\');
                    text.push(other);
                }
            }
        } else if ch == '\n' && !triple {
            return None;
        } else {
            text.push(ch);
        }
    }
    None
}

fn python_tokens(source: &str) -> Option<Vec<PyToken>> {
    let mut chars = source.chars().peekable();
    let mut tokens = Vec::new();
    let mut closers = Vec::new();
    while let Some(ch) = chars.next() {
        let token = match ch {
            '#' => {
                while chars.next_if(|c| *c != '\n').is_some() {}
                continue;
            }
            '\\' if chars.peek() == Some(&'\n') => {
                chars.next();
                continue;
            }
            '\n' | ';' if closers.is_empty() => End,
            ch if ch.is_whitespace() => continue,
            ch if ch == '_' || ch.is_alphabetic() => {
                let mut name = String::from(ch);
                while let Some(c) = chars.next_if(|c| *c == '_' || c.is_alphanumeric()) {
                    name.push(c);
                }
                let prefix = name.to_ascii_lowercase();
                if matches!(
                    prefix.as_str(),
                    "r" | "u" | "b" | "f" | "fr" | "rf" | "br" | "rb"
                ) && chars.peek().is_some_and(|c| matches!(c, '\'' | '"'))
                {
                    let quote = chars.next()?;
                    let text = python_string(&mut chars, quote, prefix.contains('r'))?;
                    if matches!(prefix.as_str(), "r" | "u") {
                        Text(text)
                    } else {
                        PyToken::Dynamic
                    }
                } else {
                    Name(name)
                }
            }
            '\'' | '"' => Text(python_string(&mut chars, ch, false)?),
            '(' | '[' | '{' => {
                closers.push(match ch {
                    '(' => ')',
                    '[' => ']',
                    _ => '}',
                });
                Symbol(ch)
            }
            ')' | ']' | '}' if closers.pop() != Some(ch) => return None,
            c => Symbol(c),
        };
        tokens.push(token);
    }
    closers.is_empty().then_some(tokens)
}

/// Read the comma-separated expressions following an opening delimiter.
fn python_arguments(tokens: &[PyToken]) -> Option<(Vec<&[PyToken]>, usize)> {
    let mut arguments = Vec::new();
    let mut depth = 0;
    let mut start = 0;
    for (i, token) in tokens.iter().enumerate() {
        match token {
            Symbol('(' | '[' | '{') => depth += 1,
            Symbol(')' | ']' | '}') if depth == 0 => {
                if i > start {
                    arguments.push(&tokens[start..i]);
                }
                return Some((arguments, i + 1));
            }
            Symbol(')' | ']' | '}') => depth -= 1,
            Symbol(',') if depth == 0 => {
                arguments.push(&tokens[start..i]);
                start = i + 1;
            }
            _ => {}
        }
    }
    None
}

#[derive(Clone)]
enum Literal {
    Text(String),
    Argv(Vec<String>),
}

fn python_literal(tokens: &[PyToken], bindings: &HashMap<String, Literal>) -> Option<Literal> {
    match tokens {
        [Name(name)] => bindings.get(name).cloned(),
        [Text(s)] => Some(Literal::Text(s.clone())),
        [Symbol('[' | '('), rest @ ..] => {
            let (parts, consumed) = python_arguments(rest)?;
            if consumed != rest.len() {
                return None;
            }
            let args = parts
                .into_iter()
                .map(|part| match part {
                    [Text(s)] => s.clone(),
                    [Name(n)] => match bindings.get(n) {
                        Some(Literal::Text(s)) => s.clone(),
                        _ => "?".into(),
                    },
                    _ => "?".into(),
                })
                .collect();
            Some(Literal::Argv(args))
        }
        _ => None,
    }
}

fn python_imports(statement: &[PyToken], aliases: &mut HashMap<String, String>) {
    let (module, imports) = match statement {
        [Name(from), Name(module), Name(import), rest @ ..]
            if from == "from" && import == "import" =>
        {
            (Some(module), rest)
        }
        [Name(import), rest @ ..] if import == "import" => (None, rest),
        _ => return,
    };
    let imports = if let [Symbol('('), rest @ .., Symbol(')')] = imports {
        rest
    } else {
        imports
    };
    for import in imports.split(|t| *t == Symbol(',')) {
        let (name, alias) = match import {
            [Name(name)] => (name, name),
            [Name(name), Name(keyword), Name(alias)] if keyword == "as" => (name, alias),
            _ => continue,
        };
        let qualified = module.map_or_else(|| name.clone(), |m| format!("{m}.{name}"));
        aliases.insert(alias.clone(), qualified);
    }
}

fn python_calls(source: &str, calls: &mut Calls) {
    let Some(tokens) = python_tokens(source) else {
        return;
    };
    let mut bindings = HashMap::new();
    let mut aliases = HashMap::new();
    for statement in tokens.split(|t| *t == End) {
        python_imports(statement, &mut aliases);
        for (i, token) in statement.iter().enumerate() {
            let Name(name) = token else { continue };
            if i > 0 && statement[i - 1] == Symbol('.') {
                continue;
            }
            let mut rest = &statement[i + 1..];
            let mut qualified = aliases.get(name).unwrap_or(name).clone();
            while let [Symbol('.'), Name(attr), remaining @ ..] = rest {
                qualified.push('.');
                qualified.push_str(attr);
                rest = remaining;
            }
            if !matches!(
                qualified.as_str(),
                "os.system"
                    | "subprocess.run"
                    | "subprocess.Popen"
                    | "subprocess.call"
                    | "subprocess.check_call"
                    | "subprocess.check_output"
            ) {
                continue;
            }
            let [Symbol('('), rest @ ..] = rest else {
                continue;
            };
            let Some((args, _)) = python_arguments(rest) else {
                continue;
            };
            let arg = args.into_iter().find_map(|arg| match arg {
                [Name(key), Symbol('='), value @ ..] => {
                    matches!(key.as_str(), "args" | "command").then_some(value)
                }
                _ => Some(arg),
            });
            match arg.and_then(|arg| python_literal(arg, &bindings)) {
                Some(Literal::Text(cmd)) => shell_calls(&cmd, ExecutorKind::Bash, calls),
                Some(Literal::Argv(argv)) => {
                    if let Some((program, args)) = argv.split_first() {
                        if is_adb(program) {
                            calls.record(args);
                        }
                    }
                }
                None => {}
            }
        }
        if let [Name(name), Symbol('='), value @ ..] = statement {
            if let Some(literal) = python_literal(value, &bindings) {
                bindings.insert(name.clone(), literal);
            } else {
                bindings.remove(name);
            }
            aliases.remove(name);
        }
    }
}
