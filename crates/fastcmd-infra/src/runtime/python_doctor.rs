use std::{collections::BTreeSet, fs, path::Path};

use crate::InfraError;
use serde::{Deserialize, Serialize};
use std::{
    io::Read,
    process::{Command, ExitStatus, Stdio},
    sync::{
        atomic::{AtomicBool, Ordering},
        mpsc,
    },
    time::{Duration, Instant},
};

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct PythonDoctorReport {
    pub imports: Vec<String>,
    pub missing: Vec<String>,
    pub interpreter: Option<String>,
    pub error: Option<String>,
}

pub struct PythonDoctor;

impl PythonDoctor {
    pub fn inspect_script(path: &Path) -> Result<Vec<String>, InfraError> {
        Self::inspect_file(path)
    }

    pub fn inspect_source(source: &str) -> Vec<String> {
        Self::imports(source, None)
    }

    pub fn inspect_file(path: &Path) -> Result<Vec<String>, InfraError> {
        Ok(Self::imports(&fs::read_to_string(path)?, path.parent()))
    }

    /// Find external top-level import names without importing modules or running user code.
    pub fn imports(source: &str, script_dir: Option<&Path>) -> Vec<String> {
        let mut imports = BTreeSet::new();
        let mut statement = Vec::new();
        let source = source.trim_start_matches('\u{feff}');
        let mut chars = source.char_indices().peekable();
        let mut brackets = 0usize;
        while let Some((start, ch)) = chars.next() {
            match ch {
                '#' => while chars.next_if(|(_, c)| *c != '\n').is_some() {},
                '\'' | '"' => {
                    skip_quoted(ch, &mut chars);
                    statement.push("<string>");
                }
                '\\' if source[start + 1..].starts_with('\n') => {
                    chars.next();
                }
                '\\' if source[start + 1..].starts_with("\r\n") => {
                    chars.next();
                    chars.next();
                }
                '(' | '[' | '{' => {
                    brackets += 1;
                    statement.push(&source[start..start + 1]);
                }
                ')' | ']' | '}' => {
                    brackets = brackets.saturating_sub(1);
                    statement.push(&source[start..start + 1]);
                }
                '\n' | ';' | ':' if brackets == 0 => {
                    collect_statement(&statement, &mut imports);
                    statement.clear();
                }
                c if c.is_whitespace() => {}
                c if c == '_' || c.is_alphabetic() => {
                    while chars
                        .next_if(|(_, c)| *c == '_' || c.is_alphanumeric())
                        .is_some()
                    {}
                    let end = chars.peek().map_or(source.len(), |(at, _)| *at);
                    statement.push(&source[start..end]);
                }
                _ => statement.push(&source[start..start + ch.len_utf8()]),
            }
        }
        collect_statement(&statement, &mut imports);
        imports
            .into_iter()
            .filter(|name| {
                !STDLIB
                    .split_ascii_whitespace()
                    .any(|module| module == *name)
                    && !script_dir.is_some_and(|dir| {
                        dir.join(format!("{name}.py")).is_file() || dir.join(name).is_dir()
                    })
            })
            .map(str::to_owned)
            .collect()
    }

    pub fn pip_package(module: &str) -> &str {
        match module {
            "bs4" => "beautifulsoup4",
            "Crypto" => "pycryptodome",
            "cv2" => "opencv-python",
            "dateutil" => "python-dateutil",
            "distutils" => "setuptools",
            "dotenv" => "python-dotenv",
            "fitz" => "PyMuPDF",
            "jwt" => "PyJWT",
            "lunar_python" => "lunar-python",
            "PIL" => "Pillow",
            "pkg_resources" => "setuptools<82",
            "serial" => "pyserial",
            "sklearn" => "scikit-learn",
            "yaml" => "PyYAML",
            "pythoncom" | "pywintypes" | "win32api" | "win32clipboard" | "win32com"
            | "win32con" | "win32console" | "win32event" | "win32file" | "win32gui"
            | "win32pipe" | "win32process" | "win32security" | "win32service" | "winerror" => {
                "pywin32"
            }
            _ => module,
        }
    }
}

// Quotes in comments and strings never introduce an import statement.
fn skip_quoted(quote: char, chars: &mut std::iter::Peekable<std::str::CharIndices<'_>>) {
    let mut next = chars.clone();
    let triple = next.next_if(|(_, c)| *c == quote).is_some()
        && next.next_if(|(_, c)| *c == quote).is_some();
    if triple {
        *chars = next;
    }
    let mut closing = 0;
    while let Some((_, c)) = chars.next() {
        if c == quote {
            closing += 1;
            if !triple || closing == 3 {
                break;
            }
        } else {
            closing = 0;
            if c == '\\' {
                chars.next();
            }
        }
    }
}

fn collect_statement<'a>(words: &[&'a str], modules: &mut BTreeSet<&'a str>) {
    let mut insert = |name: &'a str| {
        if name.starts_with(|c: char| c == '_' || c.is_alphabetic()) {
            modules.insert(name);
        }
    };
    match words {
        ["from", module, rest @ ..] if rest.contains(&"import") => insert(module),
        ["import", names @ ..] => {
            for name in names
                .split(|token| *token == ",")
                .filter_map(|alias| alias.first())
            {
                insert(name);
            }
        }
        _ => {}
    }
}

// Top-level CPython standard library names across the supported 3.11–3.14 runtimes.
// Leave distutils to the interpreter probe: Python 3.12 removed it, setuptools can supply it.
const STDLIB: &str = "
__future__ _abc _aix_support _android_support _apple_support _ast _ast_unparse _asyncio _bisect
_blake2 _bz2 _codecs _codecs_cn _codecs_hk _codecs_iso2022 _codecs_jp _codecs_kr _codecs_tw
_collections _collections_abc _colorize _compat_pickle _contextvars _crypt _csv _ctypes _curses
_curses_panel _datetime _dbm _decimal _elementtree _frozen_importlib _frozen_importlib_external
_functools _gdbm _hashlib _heapq _hmac _imp _interpchannels _interpqueues _interpreters _io
_ios_support _json _locale _lsprof _lzma _markupbase _md5 _msi _multibytecodec _multiprocessing
_opcode _opcode_metadata _operator _osx_support _overlapped _pickle _posixshmem _posixsubprocess
_py_abc _py_warnings _pydatetime _pydecimal _pyio _pylong _pyrepl _queue _random _remote_debugging
_scproxy _sha1 _sha2 _sha256 _sha3 _sha512 _signal _sitebuiltins _socket _sqlite3 _sre _ssl _stat
_statistics _string _strptime _struct _suggestions _symtable _sysconfig _thread _threading_local
_tkinter _tokenize _tracemalloc _types _typing _uuid _warnings _weakref _weakrefset _winapi _wmi
_xxsubinterpreters _zoneinfo _zstd abc aifc annotationlib antigravity argparse array ast asynchat
asyncio asyncore atexit audioop base64 bdb binascii bisect builtins bz2 cProfile calendar cgi
cgitb chunk cmath cmd code codecs codeop collections colorsys compileall compression concurrent
configparser contextlib contextvars copy copyreg crypt csv ctypes curses dataclasses datetime dbm
decimal difflib dis doctest email encodings ensurepip enum errno faulthandler fcntl
filecmp fileinput fnmatch fractions ftplib functools gc genericpath getopt getpass gettext glob
graphlib grp gzip hashlib heapq hmac html http idlelib imaplib imghdr imp importlib inspect io
ipaddress itertools json keyword lib2to3 linecache locale logging lzma mailbox mailcap marshal
math mimetypes mmap modulefinder msilib msvcrt multiprocessing netrc nis nntplib nt ntpath
nturl2path numbers opcode operator optparse os ossaudiodev pathlib pdb pickle pickletools pipes
pkgutil platform plistlib poplib posix posixpath pprint profile pstats pty pwd py_compile pyclbr
pydoc pydoc_data pyexpat queue quopri random re readline reprlib resource rlcompleter runpy sched
secrets select selectors shelve shlex shutil signal site smtpd smtplib sndhdr socket socketserver
spwd sqlite3 sre_compile sre_constants sre_parse ssl stat statistics string stringprep struct
subprocess sunau symtable sys sysconfig syslog tabnanny tarfile telnetlib tempfile termios
textwrap this threading time timeit tkinter token tokenize tomllib trace traceback tracemalloc tty
turtle turtledemo types typing unicodedata unittest urllib uu uuid venv warnings wave weakref
webbrowser winreg winsound wsgiref xdrlib xml xmlrpc zipapp zipfile zipimport zlib zoneinfo
";

pub fn check_missing_packages(
    interpreter: &Path,
    imports: &[String],
) -> Result<Vec<String>, InfraError> {
    probe_missing_packages(&mut Command::new(interpreter), imports)
}

fn probe_missing_packages(
    cmd: &mut Command,
    imports: &[String],
) -> Result<Vec<String>, InfraError> {
    cmd.args([
        "-P",
        "-c",
        r#"import contextlib, importlib.util, io, json, sys
mods = list(sys.argv[1:])
stdlib = set(getattr(sys, 'stdlib_module_names', ())) | set(sys.builtin_module_names)
stdlib.discard('distutils')
missing = []
for mod in mods:
    if mod in stdlib:
        continue
    try:
        spec = importlib.util.find_spec(mod)
    except ModuleNotFoundError as exc:
        dep = (exc.name or mod).split('.')[0]
        if dep and dep not in stdlib:
            missing.append(dep)
        continue
    except (ImportError, ValueError, AttributeError):
        missing.append(mod)
        continue
    if spec is None:
        missing.append(mod)
        continue
    try:
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            importlib.import_module(mod)
    except ModuleNotFoundError as exc:
        dep = (exc.name or '').split('.')[0]
        if dep and dep not in stdlib:
            try:
                dep_spec = importlib.util.find_spec(dep)
            except (ImportError, ValueError, AttributeError):
                dep_spec = None
            if dep_spec is None:
                missing.append(dep)
        elif not dep:
            missing.append(mod)
    except (Exception, SystemExit):
        pass
print("\nPOPTOOLS_MISSING=" + json.dumps(missing))
"#,
    ])
    .args(imports.iter().filter_map(|name| name.split('.').next()));
    let mut output = String::new();
    run_lines(
        cmd,
        &AtomicBool::new(false),
        Some(Duration::from_secs(30)),
        |line| {
            if let Some(json) = line.strip_prefix("POPTOOLS_MISSING=") {
                if json.len() <= 1024 * 1024 {
                    output = json.to_owned();
                }
            }
        },
    )?;
    let missing: Vec<String> = serde_json::from_str(&output)?;
    Ok(missing
        .iter()
        .map(|s| PythonDoctor::pip_package(s).to_owned())
        .collect::<BTreeSet<_>>()
        .into_iter()
        .collect())
}

pub fn install_packages(
    interpreter: &Path,
    packages: &[String],
    cancel_flag: &AtomicBool,
    on_line: impl FnMut(&str),
) -> Result<(), InfraError> {
    if packages.is_empty() {
        return Ok(());
    }
    // Only distribution names and version constraints, never pip flags, URLs or paths.
    let pattern =
        regex::Regex::new(r"^[A-Za-z0-9][A-Za-z0-9_.-]*(?:[<>=!~]{1,2}[A-Za-z0-9.*+_-]+)?$")
            .map_err(|e| InfraError::Invalid(e.to_string()))?;
    if packages.iter().any(|p| !pattern.is_match(p)) {
        return Err(InfraError::Invalid("invalid Python package name".into()));
    }
    let mut cmd = Command::new(interpreter);
    cmd.args([
        "-u",
        "-m",
        "pip",
        "install",
        "--disable-pip-version-check",
        "--no-input",
        "--",
    ])
    .args(packages);
    run_lines(&mut cmd, cancel_flag, None, on_line)
}

pub fn run_lines(
    cmd: &mut Command,
    cancel: &AtomicBool,
    timeout: Option<Duration>,
    on_line: impl FnMut(&str),
) -> Result<(), InfraError> {
    let status = run_lines_with_status(cmd, cancel, timeout, Stdio::piped(), on_line)?;
    if status.success() {
        Ok(())
    } else {
        Err(InfraError::Invalid(format!("process exited with {status}")))
    }
}

// Probes can inspect nonzero exits and keep diagnostics out of machine-readable output.
pub(super) fn run_lines_with_status(
    cmd: &mut Command,
    cancel: &AtomicBool,
    timeout: Option<Duration>,
    stderr: Stdio,
    mut on_line: impl FnMut(&str),
) -> Result<ExitStatus, InfraError> {
    super::archive_installer::check_cancel(cancel)?;
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x08000000);
    }
    let mut child = cmd
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(stderr)
        .spawn()?;
    let start = Instant::now();
    let (tx, rx) = mpsc::sync_channel(64);
    fn reader(mut stream: impl Read + Send + 'static, tx: mpsc::SyncSender<String>) {
        std::thread::spawn(move || {
            let mut bytes = [0u8; 4096];
            let mut line = Vec::new();
            while let Ok(n) = stream.read(&mut bytes) {
                if n == 0 {
                    break;
                }
                for &byte in &bytes[..n] {
                    if byte == b'\n' || line.len() >= 64 * 1024 {
                        if tx
                            .send(
                                String::from_utf8_lossy(&line)
                                    .trim_end_matches('\r')
                                    .to_owned(),
                            )
                            .is_err()
                        {
                            return;
                        }
                        line.clear();
                    }
                    if byte != b'\n' {
                        line.push(byte);
                    }
                }
            }
            if !line.is_empty() {
                let _ = tx.send(String::from_utf8_lossy(&line).into_owned());
            }
        });
    }
    if let Some(stderr) = child.stderr.take() {
        reader(stderr, tx.clone());
    }
    reader(
        child
            .stdout
            .take()
            .ok_or_else(|| InfraError::Invalid("missing stdout pipe".into()))?,
        tx,
    );
    loop {
        let cancelled = cancel.load(Ordering::Acquire);
        if cancelled || timeout.is_some_and(|t| start.elapsed() >= t) {
            let _ = fastcmd_platform::create_platform_integration().terminate_tree(child.id());
            let _ = child.kill();
            let _ = child.wait();
            return if cancelled {
                Err(InfraError::Invalid("已取消安装".into()))
            } else {
                Err(InfraError::Timeout)
            };
        }
        match rx.recv_timeout(Duration::from_millis(50)) {
            Ok(line) => on_line(&line),
            Err(mpsc::RecvTimeoutError::Disconnected) => {
                if let Some(status) = child.try_wait()? {
                    return Ok(status);
                }
                std::thread::sleep(Duration::from_millis(50));
            }
            Err(mpsc::RecvTimeoutError::Timeout) => {}
        }
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used)]
mod tests {
    use super::*;
    #[test]
    fn extracts_imports_and_maps_aliases() {
        assert_eq!(
            PythonDoctor::inspect_source(
                "import os, PIL as image\nfrom cv2 import imread\n# import ignored\n"
            ),
            ["PIL", "cv2"]
        );
        assert_eq!(PythonDoctor::pip_package("win32gui"), "pywin32");
        assert_eq!(PythonDoctor::pip_package("PIL"), "Pillow");
    }
    #[test]
    fn probes_direct_distutils_imports() -> Result<(), Box<dyn std::error::Error>> {
        let imports = PythonDoctor::inspect_source("from distutils.version import LooseVersion");
        assert_eq!(imports, ["distutils"]);

        // Ignore site-packages so an installed setuptools cannot mask a missing distutils.
        let isolated = ["-I", "-S"];
        let Ok(probe) = Command::new("python")
            .args(isolated)
            .args([
                "-c",
                "import importlib.util; print(importlib.util.find_spec('distutils') is None)",
            ])
            .output()
        else {
            return Ok(());
        };
        if probe.status.success() {
            let missing = probe_missing_packages(Command::new("python").args(isolated), &imports)?;
            if String::from_utf8(probe.stdout)?.trim() == "True" {
                assert_eq!(missing, ["setuptools"]);
            } else {
                assert!(missing.is_empty());
            }
        }
        Ok(())
    }
    #[test]
    fn probes_real_python_if_available() {
        let python = Path::new("python");
        if Command::new(python)
            .arg("--version")
            .output()
            .is_ok_and(|o| o.status.success())
        {
            assert_eq!(
                check_missing_packages(
                    python,
                    &[
                        "sys".into(),
                        "json".into(),
                        "poptools_nonexistent_module_85471".into()
                    ]
                )
                .unwrap(),
                ["poptools_nonexistent_module_85471"]
            );
        }
    }
    #[test]
    fn probes_transitive_imports() -> Result<(), Box<dyn std::error::Error>> {
        let python = Path::new("python");
        if !Command::new(python)
            .arg("--version")
            .output()
            .is_ok_and(|output| output.status.success())
        {
            return Ok(());
        }

        let dir = tempfile::tempdir()?;
        fs::write(dir.path().join("wexpect.py"), "import pkg_resources\n")?;
        fs::write(
            dir.path().join("noisy.py"),
            "import os\nprint('banner', end='')\nos.write(1, b'fd banner')\n",
        )?;
        fs::write(
            dir.path().join("broken.py"),
            "raise RuntimeError('unavailable at runtime')\n",
        )?;
        let internal = dir.path().join("internal");
        fs::create_dir(&internal)?;
        fs::write(internal.join("__init__.py"), "import internal.missing\n")?;

        let mut cmd = Command::new(python);
        // Skip site-packages so the fixtures behave the same on every interpreter.
        cmd.arg("-S").env("PYTHONPATH", dir.path());
        let imports = ["wexpect", "noisy", "broken", "internal"].map(str::to_owned);
        assert_eq!(
            probe_missing_packages(&mut cmd, &imports)?,
            ["setuptools<82"]
        );
        Ok(())
    }
    #[test]
    fn cancels_running_interpreter_and_streams_output() {
        let python = Path::new("python");
        if Command::new(python)
            .arg("--version")
            .output()
            .is_ok_and(|o| o.status.success())
        {
            let cancel = AtomicBool::new(false);
            let mut seen = false;
            let result = run_lines(
                Command::new(python).args([
                    "-u",
                    "-c",
                    "import time; print('ready'); time.sleep(60)",
                ]),
                &cancel,
                Some(Duration::from_secs(5)),
                |line| {
                    if line == "ready" {
                        seen = true;
                        cancel.store(true, Ordering::Release);
                    }
                },
            );
            assert!(seen);
            assert!(result.unwrap_err().to_string().contains("已取消安装"));
        }
    }
}
