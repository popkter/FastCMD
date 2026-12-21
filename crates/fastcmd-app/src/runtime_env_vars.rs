use crate::{AppError, AppResult};
use fastcmd_domain::AppConfigSchema;
use fastcmd_infra::runtime::runtime_environment::{
    find_scrcpy_server, Executable, RuntimeEnvironment,
};
use std::path::{Path, PathBuf};
use std::{collections::HashSet, env};

pub(crate) fn aliases(name: &str, value: &str) -> [(String, String); 2] {
    [
        (format!("FASTCMD_{name}"), value.into()),
        (format!("POPTOOLS_{name}"), value.into()),
    ]
}

fn is_bin(dir: &Path) -> bool {
    dir.file_name().is_some_and(|name| {
        name.eq_ignore_ascii_case("Scripts") || name.eq_ignore_ascii_case("bin")
    })
}

fn adb_shadows_scrcpy(adb: &Path, scrcpy: &Path) -> bool {
    adb.parent() != scrcpy.parent()
        && adb
            .parent()
            .is_some_and(|dir| dir.join("scrcpy.exe").is_file() || dir.join("scrcpy").is_file())
}

fn scrcpy_dir_has_adb(scrcpy: &Path) -> bool {
    scrcpy
        .parent()
        .is_some_and(|dir| dir.join("adb.exe").is_file() || dir.join("adb").is_file())
}

fn merged_path(dirs: Vec<PathBuf>, inherited: Option<std::ffi::OsString>) -> AppResult<String> {
    let mut seen = HashSet::new();
    let paths = dirs
        .into_iter()
        .chain(inherited.iter().flat_map(env::split_paths))
        .filter(|dir| {
            if dir.as_os_str().is_empty() {
                return false;
            }
            #[cfg(windows)]
            if dir.as_os_str().to_string_lossy().contains('"') {
                return false;
            }
            #[cfg(windows)]
            let key = PathBuf::from(dir.to_string_lossy().to_lowercase());
            #[cfg(not(windows))]
            let key = dir.clone();
            seen.insert(key)
        })
        .collect::<Vec<_>>();
    env::join_paths(&paths)
        .or_else(|error| {
            tracing::warn!(%error, "Ignoring invalid PATH entries");
            env::join_paths(paths.iter().filter(|dir| env::join_paths([dir]).is_ok()))
        })
        .map(|p| p.to_string_lossy().into_owned())
        .map_err(|e| AppError::Invalid(e.to_string()))
}

pub(crate) fn runtime_env(
    runtime: &RuntimeEnvironment,
    config: &AppConfigSchema,
    adb: Option<&Path>,
    scrcpy_program: Option<&Path>,
) -> AppResult<Vec<(String, String)>> {
    build_env(runtime, config, adb, scrcpy_program, false)
}

pub(crate) fn terminal_runtime_env(
    runtime: &RuntimeEnvironment,
    config: &AppConfigSchema,
    adb: Option<&Path>,
) -> AppResult<Vec<(String, String)>> {
    build_env(runtime, config, adb, None, true)
}

fn build_env(
    runtime: &RuntimeEnvironment,
    config: &AppConfigSchema,
    adb: Option<&Path>,
    scrcpy_program: Option<&Path>,
    terminal: bool,
) -> AppResult<Vec<(String, String)>> {
    let mut vars = Vec::new();
    // An explicit scrcpy launch needs its own DLL directory first.
    let mut dirs: Vec<_> = scrcpy_program
        .and_then(Path::parent)
        .map(Path::to_owned)
        .into_iter()
        .collect();
    if let Some(adb) = adb {
        vars.extend(aliases("ADB", &adb.to_string_lossy()));
        vars.push(("ADB".into(), adb.to_string_lossy().into_owned()));
        dirs.extend(adb.parent().map(Path::to_owned));
    }
    if let Some(scrcpy) = scrcpy_program
        .map(Path::to_owned)
        .or_else(|| runtime.resolve(Executable::Scrcpy, config).ok())
    {
        vars.extend(aliases("SCRCPY", &scrcpy.to_string_lossy()));
        if let Some(server) = find_scrcpy_server(&scrcpy)
            .filter(|server| scrcpy_program.is_some() || server.parent() != scrcpy.parent())
        {
            vars.push((
                "SCRCPY_SERVER_PATH".into(),
                server.to_string_lossy().into_owned(),
            ));
        }
        if let Some(dir) = scrcpy.parent() {
            // A single PATH order cannot select both tools from overlapping
            // bundles. Keep the selected adb first and forward only scrcpy.
            let shadows_scrcpy =
                scrcpy_program.is_none() && adb.is_some_and(|adb| adb_shadows_scrcpy(adb, &scrcpy));
            if shadows_scrcpy && !scrcpy_dir_has_adb(&scrcpy) {
                dirs.insert(0, dir.to_owned());
            } else {
                #[cfg(windows)]
                if shadows_scrcpy {
                    dirs.insert(0, runtime.launcher_dir(Executable::Scrcpy)?);
                }
                dirs.push(dir.to_owned());
            }
        }
    }
    if let Ok(python) = runtime.resolve(Executable::Python, config) {
        let path = python.to_string_lossy();
        vars.extend(aliases("PYTHON", &path));
        // Legacy scripts invoke the PIP alias with "-m pip".
        vars.extend(aliases("PIP", &path));
        if let Some(site) = python_site_packages(&python) {
            vars.extend(aliases("PYTHON_SITE_PACKAGES", &site.to_string_lossy()));
        }
        if let Some(dir) = python.parent() {
            if terminal && cfg!(windows) {
                // A terminal may start in a project, or activate one later.
                // Keep python and the dynamically resolved aliases together.
                if let Some(active) = active_python_dir() {
                    dirs.push(active);
                }
                #[cfg(windows)]
                dirs.push(runtime.launcher_dir(Executable::Python)?);
            }
            dirs.push(dir.to_owned());
            let scripts = dir.join(if cfg!(windows) { "Scripts" } else { "bin" });
            if !is_bin(dir) && scripts.is_dir() {
                dirs.push(scripts.clone());
            }
            // Bare NuGet installs can have pip as a module but no launchers.
            // Fill gaps before falling through to an unrelated system Python.
            #[cfg(windows)]
            if !terminal
                && ["python3.exe", "pip.exe", "pip3.exe"].iter().any(|name| {
                    !dir.join(name).is_file() && (is_bin(dir) || !scripts.join(name).is_file())
                })
            {
                dirs.push(runtime.launcher_dir(Executable::Python)?);
            }
        }
        #[cfg(windows)]
        vars.push((
            "FASTCMD_PYTHON_FOLLOW_ENV".into(),
            if terminal { "1" } else { "0" }.into(),
        ));
    }
    if let Ok(shell) = runtime.resolve(Executable::Powershell, config) {
        if shell
            .file_name()
            .is_some_and(|n| n.eq_ignore_ascii_case("pwsh") || n.eq_ignore_ascii_case("pwsh.exe"))
        {
            dirs.extend(shell.parent().map(Path::to_owned));
        }
    }
    if !dirs.is_empty() {
        let key = if cfg!(windows) {
            env::vars_os()
                .find(|(k, _)| k.eq_ignore_ascii_case("PATH"))
                .map(|(k, _)| k.to_string_lossy().into_owned())
        } else {
            None
        };
        vars.push((
            key.unwrap_or_else(|| "PATH".into()),
            merged_path(dirs, env::var_os("PATH"))?,
        ));
    }
    Ok(vars)
}

fn active_python_dir() -> Option<PathBuf> {
    let venv = env::var_os("VIRTUAL_ENV").map(|root| PathBuf::from(root).join("Scripts"));
    let conda = env::var_os("CONDA_PREFIX").map(PathBuf::from);
    [venv, conda]
        .into_iter()
        .flatten()
        .find(|dir| dir.is_absolute() && dir.join("python.exe").is_file())
}

// Discover the private venv's site-packages without executing a Python probe.
fn python_site_packages(python: &Path) -> Option<PathBuf> {
    let bin = python.parent()?;
    let root = if is_bin(bin) { bin.parent()? } else { bin };
    if cfg!(windows) {
        let candidate = root.join("Lib/site-packages");
        return candidate.is_dir().then_some(candidate);
    }
    let lib = root.join("lib");
    let mut candidates = std::fs::read_dir(lib)
        .ok()?
        .filter_map(Result::ok)
        .filter(|entry| entry.file_name().to_string_lossy().starts_with("python"))
        .map(|entry| entry.path().join("site-packages"))
        .filter(|path| path.is_dir())
        .collect::<Vec<_>>();
    // Avoid guessing between different Python versions installed under a shared prefix.
    if candidates.len() == 1 {
        candidates.pop()
    } else {
        None
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use fastcmd_domain::{AppPaths, RuntimeSourceKind};
    use fastcmd_platform::create_platform_integration;
    use std::fs;

    pub(crate) fn fixture(root: &Path) -> AppResult<AppConfigSchema> {
        let mut config = AppConfigSchema::default();
        let file = |name: &str| -> std::io::Result<String> {
            let path = root.join(name);
            fs::create_dir_all(path.parent().unwrap_or(root))?;
            fs::write(&path, "fixture")?;
            Ok(path.to_string_lossy().into_owned())
        };
        config.android.runtime.provider = RuntimeSourceKind::Custom;
        config.android.runtime.custom_executable = Some(file("adb/adb.exe")?);
        config.android.custom_scrcpy = Some(file("mirror/scrcpy.exe")?);
        file("mirror/scrcpy-server")?;
        config.python.provider = RuntimeSourceKind::Custom;
        config.python.custom_executable = Some(file("py/python.exe")?);
        #[cfg(windows)]
        {
            file("py/python3.exe")?;
            file("py/Scripts/pip3.exe")?;
        }
        file(if cfg!(windows) {
            "py/Scripts/pip.exe"
        } else {
            "py/bin/pip"
        })?;
        file(if cfg!(windows) {
            "py/Lib/site-packages/test.py"
        } else {
            "py/lib/python3/site-packages/test.py"
        })?;
        config.powershell.provider = RuntimeSourceKind::Custom;
        config.powershell.custom_executable = Some(file("shell/pwsh.exe")?);
        Ok(config)
    }

    #[test]
    fn prepends_runtime_directories_and_exports_aliases() -> AppResult<()> {
        let temp = tempfile::tempdir()?;
        let canonical = fastcmd_infra::runtime::runtime_environment::strip_verbatim_prefix(
            temp.path().canonicalize()?,
        );
        let root = canonical.as_path();
        let config = fixture(root)?;
        let runtime = RuntimeEnvironment::new(
            AppPaths::new(root),
            create_platform_integration().process_terminator(),
        );
        let adb = runtime.resolve(Executable::Adb, &config)?;
        let vars = runtime_env(&runtime, &config, Some(&adb), None)?;
        let get = |name: &str| {
            PathBuf::from(
                vars.iter()
                    .find(|(k, _)| k.eq_ignore_ascii_case(name))
                    .map(|(_, v)| v.as_str())
                    .unwrap_or_default(),
            )
        };
        for (name, file) in [
            ("ADB", "adb/adb.exe"),
            ("SCRCPY", "mirror/scrcpy.exe"),
            ("PYTHON", "py/python.exe"),
            ("PIP", "py/python.exe"),
        ] {
            for prefix in ["FASTCMD", "POPTOOLS"] {
                assert_eq!(get(&format!("{prefix}_{name}")), root.join(file));
            }
        }
        assert_eq!(get("ADB"), adb);
        assert!(!vars.iter().any(|(key, _)| key == "SCRCPY_SERVER_PATH"));
        assert!(get("FASTCMD_PYTHON_SITE_PACKAGES").is_dir());
        let expected = [
            "adb",
            "mirror",
            "py",
            if cfg!(windows) {
                "py/Scripts"
            } else {
                "py/bin"
            },
            "shell",
        ]
        .map(|d| root.join(d));
        assert_eq!(
            env::split_paths(&get("PATH")).take(5).collect::<Vec<_>>(),
            expected
        );
        fs::write(root.join("adb/scrcpy.exe"), "old")?;
        let server = root.join("share/scrcpy/scrcpy-server");
        fs::create_dir_all(root.join("share/scrcpy"))?;
        fs::rename(root.join("mirror/scrcpy-server"), &server)?;
        let updated = runtime_env(&runtime, &config, Some(&adb), None)?;
        assert!(updated
            .iter()
            .any(|(k, v)| k == "SCRCPY_SERVER_PATH" && Path::new(v) == server));
        assert!(updated.iter().any(|(k, v)| k.eq_ignore_ascii_case("PATH")
            && env::split_paths(v).next() == Some(root.join("mirror"))));
        #[cfg(windows)]
        assert_eq!(
            merged_path(
                vec![PathBuf::new(), r#"C:\bad"dir"#.into(), "good".into()],
                None
            )?,
            "good"
        );
        let duplicate = if cfg!(windows) { "ADB" } else { "adb" };
        let inherited = env::join_paths([duplicate, "other", "mirror"])
            .map_err(|e| AppError::Invalid(e.to_string()))?;
        let path = merged_path(
            vec!["adb".into(), "mirror".into(), "adb".into()],
            Some(inherited),
        )?;
        assert_eq!(
            env::split_paths(&path).collect::<Vec<_>>(),
            ["adb", "mirror", "other"].map(PathBuf::from)
        );
        Ok(())
    }

    #[cfg(windows)]
    #[test]
    fn bare_python_uses_selected_interpreter_for_batch_launchers() -> AppResult<()> {
        let temp = tempfile::tempdir()?;
        let root = temp.path();
        let runtime = RuntimeEnvironment::new(
            AppPaths::new(root),
            create_platform_integration().process_terminator(),
        );
        let mut config = fixture(root)?;
        let bare = root.join("bare runtime");
        fs::create_dir(&bare)?;
        let python = bare.join("python.cmd");
        fs::write(&python, "@echo TARGET:%~1 %~2 %~3\r\n")?;
        config.python.custom_executable = Some(python.to_string_lossy().into_owned());
        let vars = runtime_env(&runtime, &config, None, None)?;
        let script = root.join("test.bat");
        fs::write(
            &script,
            "@echo off\r\npython3 first\r\npip second\r\npip3 third\r\necho AFTER\r\n",
        )?;
        let output = std::process::Command::new("cmd.exe")
            .envs(vars)
            .args(["/d", "/c"])
            .arg(script)
            .output()?;
        let text = String::from_utf8_lossy(&output.stdout);
        for token in [
            "TARGET:first",
            "TARGET:-m pip second",
            "TARGET:-m pip third",
            "AFTER",
        ] {
            assert!(text.contains(token), "{output:?}");
        }
        Ok(())
    }
}
