use std::{collections::BTreeSet, fs, path::Path};

use crate::InfraError;

pub struct PythonDoctor;

impl PythonDoctor {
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
            "dotenv" => "python-dotenv",
            "fitz" => "PyMuPDF",
            "jwt" => "PyJWT",
            "lunar_python" => "lunar-python",
            "PIL" => "Pillow",
            "pkg_resources" => "setuptools<82",
            "serial" => "pyserial",
            "sklearn" => "scikit-learn",
            "yaml" => "PyYAML",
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
decimal difflib dis distutils doctest email encodings ensurepip enum errno faulthandler fcntl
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
