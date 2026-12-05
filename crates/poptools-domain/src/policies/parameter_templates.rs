//! Script metadata, placeholder defaults and substitution. Byte ranges refer to
//! the original UTF-8 script so edits preserve its whitespace and line endings.

use std::collections::{BTreeMap, HashMap, HashSet};
use std::ops::Range;
use std::sync::LazyLock;

use regex::Regex;
use serde_json::Value;

use crate::models::tool::valid_parameter_id;
use crate::{DomainError, ParameterChoice, ParameterDefinition, ParameterKind, ParameterOption};

#[derive(Debug, PartialEq)]
struct Placeholder<'a> {
    name: &'a str,
    id: &'a str,
    kind: ParameterKind,
    explicit: bool,
    default: Option<&'a str>,
    options: Vec<ParameterChoice>,
}

impl Placeholder<'_> {
    fn bare(&self) -> bool {
        !self.explicit && self.default.is_none()
    }
}

struct Token<'a> {
    span: Range<usize>,
    content: Range<usize>,
    alias: Option<&'a str>,
    definition: Placeholder<'a>,
}

impl<'a> Token<'a> {
    fn id(&self) -> &'a str {
        self.alias.unwrap_or(self.definition.id)
    }
}

fn check_id(id: &str) -> Result<(), DomainError> {
    if valid_parameter_id(id) {
        Ok(())
    } else {
        Err(DomainError::Template(format!(
            "invalid parameter ID {id:?}"
        )))
    }
}

fn parse_kind(kind: &str) -> Result<ParameterKind, DomainError> {
    match kind {
        "text" => Ok(ParameterKind::Text),
        "multiline" => Ok(ParameterKind::Multiline),
        "integer" => Ok(ParameterKind::Integer),
        "number" => Ok(ParameterKind::Number),
        "boolean" => Ok(ParameterKind::Boolean),
        "choice" => Ok(ParameterKind::Choice),
        "radio" => Ok(ParameterKind::Radio),
        "file" => Ok(ParameterKind::File),
        "dir" => Ok(ParameterKind::Directory),
        "secret" => Ok(ParameterKind::Secret),
        _ => Err(DomainError::Template(format!(
            "unknown parameter kind {kind:?}"
        ))),
    }
}

fn parse_options(text: &str, required: bool) -> Result<Vec<ParameterChoice>, DomainError> {
    if !text.split('|').all(|part| part.contains('=')) || (!required && !text.contains('|')) {
        return if required {
            Err(DomainError::Template(
                "each choice needs a label=value pair".into(),
            ))
        } else {
            Ok(Vec::new())
        };
    }
    let mut options = Vec::new();
    let mut labels = HashSet::new();
    for (label, value) in text.split('|').filter_map(|part| part.split_once('=')) {
        let (label, value) = (label.trim(), value.trim());
        if label.is_empty() || value.is_empty() || !labels.insert(label) {
            return Err(DomainError::Template(format!(
                "empty or duplicate choice in {text:?}"
            )));
        }
        options.push(ParameterChoice::Option(ParameterOption {
            label: label.into(),
            value: value.into(),
        }));
    }
    Ok(options)
}

fn parse_placeholder(content: &str) -> Result<Placeholder<'_>, DomainError> {
    let delimiter = content.find([':', '=']);
    let name = content[..delimiter.unwrap_or(content.len())].trim();
    let default = delimiter.map(|i| &content[i + 1..]);
    let colon = delimiter.is_some_and(|i| content.as_bytes()[i] == b':');
    let (id, kind, explicit) = match name.split_once('@') {
        Some((id, suffix)) => (id, parse_kind(suffix.trim())?, true),
        None => (name, ParameterKind::Text, false),
    };
    check_id(id)?;
    let choice = matches!(kind, ParameterKind::Choice | ParameterKind::Radio);
    let options = if colon
        && (choice || !explicit || matches!(kind, ParameterKind::Directory | ParameterKind::File))
    {
        parse_options(default.unwrap_or_default(), choice)?
    } else if choice {
        return Err(DomainError::Template(format!(
            "{id} needs label=value options after a colon"
        )));
    } else if !colon && !explicit {
        // Old scripts used the first label as the ID: ${on=1|off=0}.
        parse_options(content, false)?
    } else {
        Vec::new()
    };
    if !options.is_empty() {
        if matches!(kind, ParameterKind::File | ParameterKind::Directory) {
            return Err(DomainError::Template(format!(
                "{id} cannot combine a path picker and choices"
            )));
        }
        let options_text = if colon {
            default.unwrap_or_default()
        } else {
            content
        };
        let first_value = options_text
            .split('|')
            .next()
            .and_then(|pair| pair.split_once('='))
            .map(|(_, v)| v.trim());
        return Ok(Placeholder {
            name,
            id,
            kind: if choice { kind } else { ParameterKind::Choice },
            explicit,
            default: first_value,
            options,
        });
    }
    if let Some(text) = default {
        check_value(kind, id, &[], &Value::from(text))
            .map_err(|e| DomainError::Template(e.to_string()))?;
    }
    Ok(Placeholder {
        name,
        id,
        kind,
        explicit,
        default,
        options,
    })
}

type CompiledPattern = LazyLock<Result<Regex, regex::Error>>;

static TOKEN_PATTERN: CompiledPattern = LazyLock::new(|| {
    Regex::new(concat!(
        r"(?m)^[ \t]*(?i:var|pval)[ \t]+(?P<alias>[^\s:=]+)[ \t]*[:=][ \t]*",
        r"\$\{(?P<definition>[^{}\r\n]+)\}[ \t]*(?:\r?\n|\z)",
        r"|\$\{(?P<inline>[^{}]+)\}",
    ))
});

static NUMBER_PATTERN: CompiledPattern =
    LazyLock::new(|| Regex::new(r"\A[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?\z"));

fn pattern(regex: &CompiledPattern) -> Result<&Regex, DomainError> {
    regex
        .as_ref()
        .map_err(|e| DomainError::Template(e.to_string()))
}

fn tokenize<'a>(pattern: &Regex, template: &'a str) -> Result<Vec<Token<'a>>, DomainError> {
    let mut tokens = Vec::new();
    for captures in pattern.captures_iter(template) {
        // Legacy declarations can annotate the alias as well. Its name is the
        // binding key; the right-hand placeholder defines the control.
        let alias = captures
            .name("alias")
            .map(|m| parse_placeholder(m.as_str()).map(|p| p.id))
            .transpose()?;
        let span = captures
            .get(0)
            .ok_or_else(|| DomainError::Template("missing token span".into()))?
            .range();
        let content = captures
            .name("definition")
            .or_else(|| captures.name("inline"))
            .ok_or_else(|| DomainError::Template("missing placeholder content".into()))?;
        tokens.push(Token {
            span,
            content: content.range(),
            alias,
            definition: parse_placeholder(content.as_str())?,
        });
    }
    Ok(tokens)
}

fn legacy_string(value: &Value) -> String {
    match value {
        Value::String(s) => s.clone(),
        Value::Bool(true) => "True".into(),
        Value::Bool(false) => "False".into(),
        Value::Null => "None".into(),
        other => other.to_string(),
    }
}

fn check_value(
    kind: ParameterKind,
    label: &str,
    options: &[ParameterChoice],
    value: &Value,
) -> Result<Value, DomainError> {
    let empty = value.is_null() || value.as_str() == Some("");
    if kind == ParameterKind::Boolean {
        return match value {
            Value::Bool(b) => Ok(Value::Bool(*b)),
            _ if empty => Ok(Value::Bool(false)),
            Value::String(s) if s.eq_ignore_ascii_case("false") => Ok(Value::Bool(false)),
            Value::String(s) if s.eq_ignore_ascii_case("true") => Ok(Value::Bool(true)),
            _ => Err(DomainError::Validation(format!(
                "{label} must be true or false"
            ))),
        };
    }
    if empty {
        return Ok(value.clone());
    }
    let valid = match kind {
        ParameterKind::Integer => {
            let number = legacy_string(value);
            let digits = number.strip_prefix(['+', '-']).unwrap_or(&number);
            !digits.is_empty() && digits.bytes().all(|b| b.is_ascii_digit())
        }
        // Preserve the spelling, but reject overflow as well as invalid syntax.
        ParameterKind::Number => {
            let number = legacy_string(value);
            pattern(&NUMBER_PATTERN)?.is_match(&number)
                && number.parse::<f64>().is_ok_and(f64::is_finite)
        }
        ParameterKind::Choice | ParameterKind::Radio => {
            let text = legacy_string(value);
            options.iter().any(|o| o.value() == text)
        }
        _ => true,
    };
    if !valid {
        return Err(DomainError::Validation(format!(
            "invalid {kind:?} value for {label:?}"
        )));
    }
    Ok(value.clone())
}

pub fn validate_parameter_value(
    param: &ParameterDefinition,
    value: &Value,
) -> Result<Value, DomainError> {
    check_value(param.kind, &param.label, &param.options, value)
}

struct Binding<'a> {
    id: &'a str,
    label: &'a str,
    declared: bool,
    definition: &'a Placeholder<'a>,
}

fn resolve<'a>(tokens: &'a [Token<'a>]) -> Result<Vec<Binding<'a>>, DomainError> {
    let mut result: Vec<Binding<'a>> = Vec::new();
    let mut indices: HashMap<&str, usize> = HashMap::new();
    // Aliases are declarations for the entire script, including earlier uses
    // and command/argument templates supplied separately.
    for token in tokens
        .iter()
        .filter(|t| t.alias.is_some())
        .chain(tokens.iter().filter(|t| t.alias.is_none()))
    {
        let id = token.id();
        let definition = &token.definition;
        let Some(&index) = indices.get(id) else {
            indices.insert(id, result.len());
            result.push(Binding {
                id,
                label: definition.id,
                declared: token.alias.is_some(),
                definition,
            });
            continue;
        };
        let binding = &mut result[index];
        let current = binding.definition;
        if token.alias.is_some() {
            if binding.label != definition.id
                || current.kind != definition.kind
                || current.default != definition.default
                || current.options != definition.options
            {
                return Err(DomainError::Template(format!(
                    "conflicting declarations for {id:?}"
                )));
            }
            continue;
        }
        if definition.bare() {
            continue;
        }
        if !binding.declared && current.bare() {
            binding.definition = definition;
            continue;
        }
        if current.kind != definition.kind
            || current.options != definition.options
            || matches!((current.default, definition.default), (Some(a), Some(b)) if a != b)
        {
            return Err(DomainError::Template(format!(
                "conflicting definitions for {id:?}"
            )));
        }
        if current.default.is_none() {
            binding.definition = definition;
        }
    }
    Ok(result)
}

fn parameters(
    tokens: &[Token<'_>],
    existing: &[ParameterDefinition],
) -> Result<Vec<ParameterDefinition>, DomainError> {
    let by_id: HashMap<_, _> = existing.iter().map(|p| (p.id.as_str(), p)).collect();
    resolve(tokens)?
        .into_iter()
        .map(|binding| {
            let definition = binding.definition;
            let mut param = match by_id.get(binding.id) {
                Some(&previous) => previous.clone(),
                None => ParameterDefinition {
                    required: true,
                    placeholder: format!("请输入{}", binding.id),
                    ..ParameterDefinition::new(binding.id, binding.label)
                },
            };
            if binding.declared {
                param.label = binding.label.into();
            }
            if binding.declared
                || definition.explicit
                || definition.kind != ParameterKind::Text
                || matches!(
                    param.kind,
                    ParameterKind::Choice
                        | ParameterKind::Radio
                        | ParameterKind::File
                        | ParameterKind::Directory
                )
            {
                param.kind = definition.kind;
            }
            param.options.clone_from(&definition.options);
            param.default = Value::from(definition.default.unwrap_or_default());
            if definition.kind == ParameterKind::Boolean {
                param.default = validate_parameter_value(&param, &param.default)?;
            }
            Ok(param)
        })
        .collect()
}

pub fn synchronize_parameters(
    templates: &[&str],
    existing: &[ParameterDefinition],
) -> Result<Vec<ParameterDefinition>, DomainError> {
    let pattern = pattern(&TOKEN_PATTERN)?;
    let mut tokens = Vec::new();
    for template in templates {
        tokens.extend(tokenize(pattern, template)?);
    }
    parameters(&tokens, existing)
}

pub fn render_template(
    template: &str,
    values: &HashMap<String, Value>,
) -> Result<String, DomainError> {
    let params = synchronize_parameters(&[template], &[])?;
    render_template_with_parameters(template, values, &params)
}

/// Render one part of a command using definitions resolved across all its parts.
pub fn render_template_with_parameters(
    template: &str,
    values: &HashMap<String, Value>,
    parameters: &[ParameterDefinition],
) -> Result<String, DomainError> {
    let tokens = tokenize(pattern(&TOKEN_PATTERN)?, template)?;
    let params: HashMap<_, _> = parameters.iter().map(|p| (p.id.as_str(), p)).collect();
    let mut output = String::with_capacity(template.len());
    let mut start = 0;
    for token in tokens {
        output.push_str(&template[start..token.span.start]);
        if token.alias.is_none() {
            let param = params.get(token.id()).ok_or_else(|| {
                DomainError::Template(format!("missing definition for {:?}", token.id()))
            })?;
            let value = values.get(&param.id).unwrap_or(&param.default);
            if param.kind == ParameterKind::Boolean {
                output.push_str(
                    if validate_parameter_value(param, value)? == Value::Bool(true) {
                        "true"
                    } else {
                        "false"
                    },
                );
            } else {
                output.push_str(&legacy_string(value));
            }
        }
        start = token.span.end;
    }
    output.push_str(&template[start..]);
    Ok(output)
}

/// Rewrite definitions across command, arguments and other executor templates.
/// Bare references to a definition in another part remain references.
pub fn rewrite_parameter_defaults(
    templates: &[&str],
    values: &BTreeMap<String, String>,
) -> Result<Vec<String>, DomainError> {
    let pattern = pattern(&TOKEN_PATTERN)?;
    let groups = templates
        .iter()
        .map(|template| tokenize(pattern, template))
        .collect::<Result<Vec<_>, _>>()?;
    let defined: HashSet<_> = groups
        .iter()
        .flatten()
        .filter(|token| token.alias.is_some() || !token.definition.bare())
        .map(Token::id)
        .collect();
    templates
        .iter()
        .zip(&groups)
        .map(|(template, tokens)| {
            let mut output = String::with_capacity(template.len());
            let mut start = 0;
            for token in tokens {
                let Some(value) = values.get(token.id()) else {
                    continue;
                };
                if defined.contains(token.id()) && token.definition.bare() && token.alias.is_none()
                {
                    continue;
                }
                let replacement = replacement_default(&token.definition, value)?;
                output.push_str(&template[start..token.content.start]);
                output.push_str(&replacement);
                start = token.content.end;
            }
            output.push_str(&template[start..]);
            Ok(output)
        })
        .collect()
}

/// Remove saved inputs when sharing a template. Choice options are part of the
/// parameter definition and must survive a clipboard round trip.
pub fn strip_parameter_defaults(template: &str) -> Result<String, DomainError> {
    let mut output = String::with_capacity(template.len());
    let mut start = 0;
    for token in tokenize(pattern(&TOKEN_PATTERN)?, template)? {
        if token.definition.default.is_some() && token.definition.options.is_empty() {
            output.push_str(&template[start..token.content.start]);
            output.push_str(token.definition.name);
            start = token.content.end;
        }
    }
    output.push_str(&template[start..]);
    Ok(output)
}

fn replacement_default(definition: &Placeholder<'_>, value: &str) -> Result<String, DomainError> {
    if value.contains(['{', '}', '\r', '\n']) {
        return Err(DomainError::Template(
            "default cannot be represented in the template".into(),
        ));
    }
    let mut replacement = definition.name.to_owned();
    if !definition.options.is_empty() {
        let index = definition
            .options
            .iter()
            .position(|option| option.value() == value)
            .ok_or_else(|| {
                DomainError::Validation(format!("invalid choice default for {:?}", definition.id))
            })?;
        // Use colon syntax even for legacy ${First=1|Second=2}; otherwise
        // moving the first option would also change the parameter ID.
        replacement.push(':');
        for (i, option) in std::iter::once(&definition.options[index])
            .chain(
                definition
                    .options
                    .iter()
                    .enumerate()
                    .filter_map(|(i, o)| (i != index).then_some(o)),
            )
            .enumerate()
        {
            if i != 0 {
                replacement.push('|');
            }
            if let ParameterChoice::Option(option) = option {
                replacement.push_str(&option.label);
                replacement.push('=');
                replacement.push_str(&option.value);
            }
        }
    } else if definition.kind == ParameterKind::Boolean {
        if !value.eq_ignore_ascii_case("true") && !value.eq_ignore_ascii_case("false") {
            return Err(DomainError::Validation(format!(
                "{} must be true or false",
                definition.id
            )));
        }
        replacement.push(':');
        replacement.push_str(&value.to_ascii_lowercase());
    } else if !value.is_empty() {
        replacement.push(':');
        replacement.push_str(value);
        if !parse_placeholder(&replacement)?.options.is_empty() {
            return Err(DomainError::Template(
                "this default would define choices".into(),
            ));
        }
    }
    Ok(replacement)
}

pub fn update_parameter_default(
    template: &str,
    param_id: &str,
    new_default: &str,
) -> Result<String, DomainError> {
    check_id(param_id)?;
    let tokens = tokenize(pattern(&TOKEN_PATTERN)?, template)?;
    if !tokens.iter().any(|token| token.id() == param_id) {
        return Err(DomainError::Template(format!(
            "no placeholder for {param_id:?}"
        )));
    }
    Ok(rewrite_parameter_defaults(
        &[template],
        &BTreeMap::from([(param_id.to_owned(), new_default.to_owned())]),
    )?
    .remove(0))
}
