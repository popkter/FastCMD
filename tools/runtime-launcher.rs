//! Standalone Windows console executable, embedded by fastcmd-infra/build.rs.
//! Keep stdin, stdout, stderr and the native exit status across shell boundaries.

use std::env;
use std::io;
use std::path::{Path, PathBuf};
use std::process::Command;

fn configured(key: &str) -> io::Result<PathBuf> {
    env::var_os(key)
        .map(PathBuf::from)
        .filter(|path| path.is_absolute())
        .ok_or_else(|| io::Error::other(format!("missing absolute {key} path")))
}

fn python(launcher: &Path) -> io::Result<PathBuf> {
    let selected = configured("FASTCMD_PYTHON")?;
    if env::var_os("FASTCMD_PYTHON_FOLLOW_ENV").as_deref() != Some("1".as_ref()) {
        return Ok(selected);
    }
    // A project activated after the terminal opened may have python.exe but
    // neither python3.exe nor pip.exe. Always use the same interpreter for pip.
    for (key, file) in [
        ("VIRTUAL_ENV", "Scripts/python.exe"),
        ("CONDA_PREFIX", "python.exe"),
    ] {
        if let Ok(root) = configured(key) {
            let candidate = root.join(file);
            if candidate.is_file() {
                return Ok(candidate);
            }
        }
    }
    // Only consider PATH overrides ahead of our launcher. An unrelated system
    // Python further down PATH must never receive a managed pip install.
    if let (Some(path), Some(folder)) = (env::var_os("PATH"), launcher.parent()) {
        let dirs: Vec<_> = env::split_paths(&path).collect();
        let overrides = dirs
            .iter()
            .position(|dir| dir.as_os_str().eq_ignore_ascii_case(folder.as_os_str()))
            .unwrap_or(0);
        for dir in &dirs[..overrides] {
            if dir.is_absolute() {
                for file in ["python.exe", "python.cmd", "python.bat"] {
                    let candidate = dir.join(file);
                    if candidate.is_file() && !is_store_stub(&candidate) {
                        return Ok(candidate);
                    }
                }
            }
        }
    }
    Ok(selected)
}

fn is_store_stub(path: &Path) -> bool {
    path.to_string_lossy()
        .to_ascii_lowercase()
        .contains(r"\microsoft\windowsapps\")
        && path.metadata().is_ok_and(|meta| meta.len() == 0)
}

fn run() -> io::Result<i32> {
    let launcher = env::current_exe()?;
    let name = launcher
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or_default();
    let target = match name.to_ascii_lowercase().as_str() {
        "scrcpy" => configured("FASTCMD_SCRCPY")?,
        "python3" | "pip" | "pip3" => python(&launcher)?,
        _ => return Err(io::Error::other("unknown FastCmd launcher")),
    };
    if target.canonicalize()? == launcher.canonicalize()? {
        return Err(io::Error::other("FastCmd launcher cannot call itself"));
    }
    let mut command = Command::new(target);
    if name.eq_ignore_ascii_case("pip") || name.eq_ignore_ascii_case("pip3") {
        command.args(["-m", "pip"]);
    }
    let status = command.args(env::args_os().skip(1)).status()?;
    Ok(status.code().unwrap_or(1))
}

fn main() -> io::Result<()> {
    let code = run()?;
    // ExitCode::from(u8) would truncate Windows exit codes (e.g. 256 to 0).
    std::process::exit(code)
}
