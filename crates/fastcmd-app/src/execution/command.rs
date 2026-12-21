use crate::{features::scripts::script_path, runtime_env_vars, AppError, AppResult};
use fastcmd_domain::{
    render_template_with_parameters, validate_parameter_value, AppConfigSchema, AppPaths,
    ExecutorKind, RuntimeSourceKind, ToolDefinition,
};
use fastcmd_infra::{
    android::{
        scrcpy_service::{prepare_embedded_window, scrcpy_command},
        ScrcpyLaunchOptions,
    },
    runtime::runtime_environment::{strip_verbatim_prefix, Executable, RuntimeEnvironment},
};
use serde_json::Value;
use std::{
    collections::HashMap,
    fs,
    io::{BufRead, BufReader},
    path::{Path, PathBuf},
};
use tokio::process::Command;
use uuid::Uuid;

fn words(line: &str) -> AppResult<Vec<String>> {
    let mut result = Vec::new();
    let mut word = String::new();
    let mut quote = None;
    let mut started = false;
    for c in line.chars() {
        match quote {
            Some(q) if c == q => quote = None,
            None if matches!(c, '\'' | '"') => {
                quote = Some(c);
                started = true;
            }
            None if c.is_whitespace() => {
                if started {
                    result.push(std::mem::take(&mut word));
                    started = false;
                }
            }
            _ => {
                word.push(c);
                started = true;
            }
        }
    }
    if quote.is_some() {
        return Err(AppError::Invalid("unclosed command quote".into()));
    }
    if started {
        result.push(word)
    }
    Ok(result)
}
pub(super) fn resolve_values(
    tool: &ToolDefinition,
    values: &mut HashMap<String, Value>,
) -> AppResult<()> {
    for p in &tool.parameters {
        let value = validate_parameter_value(p, values.get(&p.id).unwrap_or(&p.default))?;
        values.insert(p.id.clone(), value);
    }
    let missing: Vec<_> = tool
        .parameters
        .iter()
        .filter(|p| {
            p.required
                && values
                    .get(&p.id)
                    .map_or(true, |v| v.is_null() || v.as_str() == Some(""))
        })
        .map(|p| p.label.as_str())
        .collect();
    if !missing.is_empty() {
        return Err(AppError::Invalid(format!(
            "缺少必填参数：{}",
            missing.join("、")
        )));
    }
    Ok(())
}

fn truthy(value: &Value) -> bool {
    match value {
        Value::Null => false,
        Value::Bool(value) => *value,
        Value::String(value) => !value.is_empty(),
        Value::Number(value) => value.as_f64().is_some_and(|n| n != 0.0),
        Value::Array(value) => !value.is_empty(),
        Value::Object(value) => !value.is_empty(),
    }
}

fn render_arg(
    template: &str,
    tool: &ToolDefinition,
    values: &HashMap<String, Value>,
) -> AppResult<Option<String>> {
    let template = if let Some((parameter, payload)) =
        template.strip_prefix('?').and_then(|s| s.split_once(':'))
    {
        if !values.get(parameter).is_some_and(truthy) {
            return Ok(None);
        }
        payload
    } else {
        template
    };
    Ok(Some(render_template_with_parameters(
        template,
        values,
        &tool.parameters,
    )?))
}

fn process_pwsh(resolved: PathBuf, provider: RuntimeSourceKind) -> AppResult<PathBuf> {
    if provider == RuntimeSourceKind::Custom
        || resolved
            .file_name()
            .is_some_and(|n| n.eq_ignore_ascii_case("pwsh") || n.eq_ignore_ascii_case("pwsh.exe"))
    {
        Ok(resolved)
    } else {
        Err(AppError::Invalid(
            "未找到 PowerShell 7（pwsh），请在设置中安装 PowerShell 插件或配置本地路径".into(),
        ))
    }
}

// Match ASCII command names even in batch files saved in a legacy code page.
fn batch_mentions_scrcpy(source: &str, file: Option<&Path>) -> bool {
    let mentions_scrcpy = |line: &[u8]| {
        line.split(|c| !c.is_ascii_alphanumeric() && *c != b'_')
            .any(|word| word.eq_ignore_ascii_case(b"scrcpy"))
    };
    let Some(path) = file else {
        return mentions_scrcpy(source.as_bytes());
    };
    fs::File::open(path).is_ok_and(|file| {
        BufReader::new(file)
            .split(b'\n')
            .map_while(Result::ok)
            .any(|line| mentions_scrcpy(&line))
    })
}

const SCRCPY_FORWARDER: &str = "function scrcpy { if ($MyInvocation.ExpectingInput) { $input | & $env:FASTCMD_SCRCPY @args } else { & $env:FASTCMD_SCRCPY @args } }; ";

pub(super) fn build(
    tool: &ToolDefinition,
    values: &HashMap<String, Value>,
    runtime: &RuntimeEnvironment,
    config: &AppConfigSchema,
    paths: &AppPaths,
    uses_adb: bool,
) -> AppResult<(Command, Option<ScrcpyLaunchOptions>)> {
    tool.validate()?;
    if !tool.enabled {
        return Err(AppError::Invalid("tool is disabled".into()));
    }
    let render = |s: &str| render_template_with_parameters(s, values, &tool.parameters);
    let exec = &tool.executor;
    let source = render(&exec.command)?;
    if source.trim().is_empty() {
        return Err(AppError::Invalid("empty command".into()));
    }
    let args = exec
        .args
        .iter()
        .map(|s| render_arg(s, tool, values))
        .collect::<AppResult<Vec<_>>>()?
        .into_iter()
        .flatten()
        .collect::<Vec<_>>();
    let device = values
        .get("__android_device__")
        .and_then(Value::as_str)
        .or_else(|| {
            config
                .android
                .tool_devices
                .get(&tool.id)
                .map(String::as_str)
        })
        .unwrap_or(&config.android.selected_device);
    let output = paths.outputs_dir().join(Uuid::new_v4().to_string());
    let source_file = script_path(paths, source.trim_matches('"'));
    let adb = if exec.kind == ExecutorKind::Url {
        None
    } else {
        let adb = runtime.resolve(Executable::Adb, config);
        if uses_adb {
            Some(adb?)
        } else {
            adb.ok()
        }
    };
    let mut projection = None;
    let mut scrcpy_program = None;
    let mut cmd = match exec.kind {
        ExecutorKind::Internal if source.eq_ignore_ascii_case("scrcpy") => {
            let display = values
                .get("displayId")
                .map(|v| v.as_str().map_or_else(|| v.to_string(), str::to_string))
                .unwrap_or_else(|| "0".into());
            let options = ScrcpyLaunchOptions {
                serial: device.into(),
                display_id: display
                    .parse()
                    .map_err(|_| AppError::Invalid("invalid display ID".into()))?,
                window_title: (cfg!(windows) && tool.id == super::SCRCPY_PRESET)
                    .then(|| format!("FastCmd-scrcpy-{}", Uuid::new_v4().simple())),
                ..Default::default()
            };
            let mut cmd = scrcpy_command(runtime, config, &options)?;
            let scrcpy_exe = PathBuf::from(cmd.get_program());
            if options.window_title.is_some() {
                prepare_embedded_window(&mut cmd, &scrcpy_exe);
            }
            scrcpy_program = Some(scrcpy_exe);
            projection = Some(options);
            Command::from(cmd)
        }
        ExecutorKind::Internal => {
            return Err(AppError::Invalid(
                "preset requires its feature service".into(),
            ))
        }
        ExecutorKind::Process => {
            let parts = if source_file.is_file() {
                Vec::new()
            } else {
                // Remove declaration-only lines before splitting the command;
                // render each word afterwards so values containing spaces stay
                // a single argument, just as separately supplied args do.
                let mut body = String::new();
                for line in exec.command.split_inclusive('\n') {
                    if !render(line)?.is_empty() {
                        body.push_str(line);
                    }
                }
                words(&body)?
            };
            let (first, rest) = if source_file.is_file() {
                (source.trim_matches('"').to_owned(), &[][..])
            } else {
                let (first, rest) = parts
                    .split_first()
                    .ok_or_else(|| AppError::Invalid("missing program".into()))?;
                (render(first)?.trim_matches('"').to_owned(), rest)
            };
            let file = script_path(paths, &first);
            let name = first.to_ascii_lowercase();
            let name = name.strip_suffix(".exe").unwrap_or(&name);
            let program = match name {
                "adb" => runtime.resolve(Executable::Adb, config)?,
                "scrcpy" => {
                    let program = runtime.resolve(Executable::Scrcpy, config)?;
                    scrcpy_program = Some(program.clone());
                    program
                }
                "python" | "python3" | "pip" | "pip3" => {
                    runtime.resolve(Executable::Python, config)?
                }
                "pwsh" => process_pwsh(
                    runtime.resolve(Executable::Powershell, config)?,
                    config.powershell.provider,
                )?,
                _ if file.is_file() => file,
                _ => PathBuf::from(first),
            };
            let mut cmd = Command::new(program);
            if matches!(name, "pip" | "pip3") {
                cmd.args(["-m", "pip"]);
            }
            for arg in rest {
                if let Some(arg) = render_arg(arg, tool, values)? {
                    cmd.arg(arg);
                }
            }
            cmd.args(args);
            cmd
        }
        ExecutorKind::Python | ExecutorKind::Bash | ExecutorKind::Powershell => {
            let executable = match exec.kind {
                ExecutorKind::Python => Executable::Python,
                ExecutorKind::Bash => Executable::Bash,
                _ => Executable::Powershell,
            };
            let mut cmd = Command::new(runtime.resolve(executable, config)?);
            if executable == Executable::Powershell {
                cmd.args(["-NoProfile", "-ExecutionPolicy", "Bypass"]);
            }
            let parts = if source.contains(['\n', '\r']) {
                Vec::new()
            } else {
                words(&source).unwrap_or_default()
            };
            let file = parts
                .first()
                .map(|p| script_path(paths, p))
                .filter(|p| p.is_file());
            if source_file.is_file() || file.is_some() {
                if executable == Executable::Powershell {
                    cmd.arg("-File");
                }
                if source_file.is_file() {
                    cmd.arg(source_file);
                } else if let Some(file) = file {
                    cmd.arg(file).args(parts.iter().skip(1));
                }
            } else {
                match executable {
                    Executable::Powershell => {
                        let conflict = adb.as_deref().is_some_and(|adb| {
                            runtime
                                .resolve(Executable::Scrcpy, config)
                                .is_ok_and(|scrcpy| {
                                    runtime_env_vars::adb_shadows_scrcpy(adb, &scrcpy)
                                        && runtime_env_vars::scrcpy_dir_has_adb(&scrcpy)
                                })
                        });
                        let forwarder = if conflict { SCRCPY_FORWARDER } else { "" };
                        cmd.arg("-Command").arg(format!(
                            "$OutputEncoding = [System.Text.UTF8Encoding]::new($false); [Console]::OutputEncoding = [System.Text.Encoding]::UTF8; {forwarder}{source}"
                        ));
                    }
                    Executable::Bash => {
                        cmd.arg("-lc").arg(source);
                    }
                    _ => {
                        cmd.arg("-c").arg(source);
                    }
                }
                if executable == Executable::Bash && !args.is_empty() {
                    cmd.arg("--");
                }
            }
            cmd.args(args);
            cmd
        }
        ExecutorKind::Batch => {
            if !cfg!(windows) {
                return Err(AppError::Invalid("batch requires Windows".into()));
            }
            let local = source_file.is_file().then_some(source_file);
            if !uses_adb && batch_mentions_scrcpy(&source, local.as_deref()) {
                scrcpy_program = runtime.resolve(Executable::Scrcpy, config).ok();
            }
            let file = if let Some(file) = local {
                file
            } else {
                fs::create_dir_all(&output)?;
                let file = output.join("command.bat");
                fs::write(
                    &file,
                    source
                        .replace("\r\n", "\n")
                        .replace('\r', "\n")
                        .replace('\n', "\r\n"),
                )?;
                file
            };
            let mut cmd = Command::new("cmd.exe");
            cmd.args(["/d", "/q", "/c"])
                .arg(file)
                .args(args)
                .stdin(std::process::Stdio::null());
            cmd
        }
        ExecutorKind::Url => {
            let target = if source.starts_with("https://") || source.starts_with("http://") {
                source
            } else if source_file.is_file() {
                strip_verbatim_prefix(source_file.canonicalize()?)
                    .to_string_lossy()
                    .into_owned()
            } else {
                return Err(AppError::Invalid(
                    "expected a web URL or an existing file".into(),
                ));
            };
            let mut cmd = Command::new(if cfg!(windows) {
                "rundll32.exe"
            } else if cfg!(target_os = "macos") {
                "open"
            } else {
                "xdg-open"
            });
            if cfg!(windows) {
                cmd.arg("url.dll,FileProtocolHandler");
            }
            cmd.arg(target);
            cmd
        }
    };
    let cwd = exec
        .cwd
        .as_deref()
        .filter(|s| !s.trim().is_empty())
        .map(render)
        .transpose()?
        .map(PathBuf::from);
    if exec.kind == ExecutorKind::Url {
        if let Some(dir) = cwd {
            cmd.current_dir(dir);
        }
    } else {
        cmd.envs(runtime_env_vars::runtime_env(
            runtime,
            config,
            adb.as_deref(),
            scrcpy_program.as_deref(),
        )?);
        if adb.is_some() && !device.is_empty() {
            cmd.env("ANDROID_SERIAL", device);
        }
        fs::create_dir_all(&output)?;
        let cwd = cwd.unwrap_or_else(|| output.clone());
        cmd.current_dir(cwd)
            .envs(runtime_env_vars::aliases(
                "OUTPUT_DIR",
                &output.to_string_lossy(),
            ))
            .env("PYTHONUTF8", "1")
            .env("NO_COLOR", "1")
            .env("TERM", "dumb")
            .env("PYTHONIOENCODING", "utf-8")
            .env("PYTHONUNBUFFERED", "1");
    }
    for (k, v) in &exec.env {
        cmd.env(k, render(v)?);
    }
    Ok((cmd, projection))
}

#[cfg(test)]
mod tests {
    use super::*;
    use fastcmd_platform::create_platform_integration;
    use serde_json::json;

    fn command_env<'a>(cmd: &'a std::process::Command, key: &str) -> &'a std::ffi::OsStr {
        cmd.get_envs()
            .find(|(k, _)| k.eq_ignore_ascii_case(key))
            .and_then(|(_, value)| value)
            .unwrap_or_default()
    }

    #[test]
    fn resolves_runtime_commands_and_injects_shell_paths() -> AppResult<()> {
        let temp = tempfile::tempdir()?;
        let root = temp.path();
        let paths = AppPaths::new(root);
        paths.ensure()?;
        let runtime = RuntimeEnvironment::new(
            paths.clone(),
            create_platform_integration().process_terminator(),
        );
        let mut config = runtime_env_vars::tests::fixture(root)?;
        config.android.selected_device = "test-device".into();
        let command = |kind: &str, source: &str| -> AppResult<_> {
            let tool = ToolDefinition::from_json_value(json!({
                "id":"draft","section":"custom","title":"test","executor":{"kind":kind,"command":source}
            }))?;
            Ok(
                build(&tool, &HashMap::new(), &runtime, &config, &paths, false)?
                    .0
                    .into_std(),
            )
        };
        for (name, file) in [
            ("adb", "adb/adb.exe"),
            ("scrcpy", "mirror/scrcpy.exe"),
            ("python", "py/python.exe"),
            ("python3", "py/python.exe"),
            ("pip", "py/python.exe"),
            ("pip3", "py/python.exe"),
            ("pwsh", "shell/pwsh.exe"),
        ] {
            for program in [name.to_owned(), format!("{name}.exe").to_uppercase()] {
                let cmd = command("process", &format!("{program} --version"))?;
                assert_eq!(cmd.get_program(), root.join(file));
                let args = if name.starts_with("pip") {
                    vec!["-m", "pip", "--version"]
                } else {
                    vec!["--version"]
                };
                assert_eq!(cmd.get_args().collect::<Vec<_>>(), args);
            }
        }
        assert!(command("url", "https://example.org")?
            .get_envs()
            .next()
            .is_none());
        for kind in ["python", "powershell", "batch", "internal", "process"] {
            if kind == "batch" && !cfg!(windows) {
                continue;
            }
            let cmd = command(kind, "scrcpy")?;
            let get = |key: &str| command_env(&cmd, key);
            let explicit_scrcpy = matches!(kind, "internal" | "process" | "batch");
            let dirs = if explicit_scrcpy {
                ["mirror", "adb", "py"]
            } else {
                ["adb", "mirror", "py"]
            };
            assert_eq!(
                std::env::split_paths(get("PATH"))
                    .take(3)
                    .collect::<Vec<_>>(),
                dirs.map(|d| root.join(d))
            );
            assert_eq!(get("ADB"), root.join("adb/adb.exe"));
            if explicit_scrcpy {
                assert_eq!(get("SCRCPY_SERVER_PATH"), root.join("mirror/scrcpy-server"));
            } else {
                assert!(get("SCRCPY_SERVER_PATH").is_empty());
            }
            assert_eq!(get("ANDROID_SERIAL"), "test-device");
        }
        Ok(())
    }

    #[test]
    fn routes_adb_and_scrcpy_to_separately_configured_android_bundles() -> AppResult<()> {
        let temp = tempfile::tempdir()?;
        let root = temp.path();
        let paths = AppPaths::new(root);
        paths.ensure()?;
        let runtime = RuntimeEnvironment::new(
            paths.clone(),
            create_platform_integration().process_terminator(),
        );
        let config = runtime_env_vars::tests::fixture(root)?;
        let command = |kind: &str, source: &str, uses_adb: bool| -> AppResult<_> {
            let tool = ToolDefinition::from_json_value(json!({
                "id":"draft","section":"custom","title":"test","executor":{"kind":kind,"command":source}
            }))?;
            Ok(
                build(&tool, &HashMap::new(), &runtime, &config, &paths, uses_adb)?
                    .0
                    .into_std(),
            )
        };
        let dirs = |cmd: &std::process::Command| {
            std::env::split_paths(command_env(cmd, "PATH"))
                .take(2)
                .collect::<Vec<_>>()
        };
        let adb_first = [root.join("adb"), root.join("mirror")];
        let scrcpy_first = [root.join("mirror"), root.join("adb")];
        fs::write(root.join("adb/scrcpy.exe"), "old")?;
        let one_way = command("powershell", "scrcpy --version", false)?;
        assert_eq!(dirs(&one_way), scrcpy_first);
        assert!(!one_way
            .get_args()
            .any(|s| s.to_string_lossy().contains("function scrcpy")));

        fs::write(root.join("mirror/adb.exe"), "other")?;
        let process = command("process", "scrcpy --version", false)?;
        assert_eq!(process.get_program(), root.join("mirror/scrcpy.exe"));
        assert_eq!(dirs(&process), scrcpy_first);
        let shell = command("powershell", "adb version; scrcpy --version", true)?;
        assert_eq!(dirs(&shell), adb_first);
        for key in ["ADB", "FASTCMD_ADB"] {
            assert_eq!(command_env(&shell, key), root.join("adb/adb.exe"));
        }
        assert_eq!(
            command_env(&shell, "FASTCMD_SCRCPY"),
            root.join("mirror/scrcpy.exe")
        );
        assert!(command_env(&shell, "SCRCPY_SERVER_PATH").is_empty());
        assert!(shell.get_args().any(|s| s.to_string_lossy().ends_with(
            "UTF8; function scrcpy { if ($MyInvocation.ExpectingInput) { $input | & $env:FASTCMD_SCRCPY @args } else { & $env:FASTCMD_SCRCPY @args } }; adb version; scrcpy --version"
        )));
        fs::write(paths.scripts_dir().join("check.ps1"), "scrcpy --version")?;
        let file = command("powershell", "check.ps1", false)?;
        assert!(file.get_args().any(|s| s == "-File"));
        assert!(!file
            .get_args()
            .any(|s| s.to_string_lossy().contains("function scrcpy")));

        if cfg!(windows) {
            fs::write(
                paths.scripts_dir().join("check.bat"),
                b"@echo off\r\nSCRCPY.exe --version",
            )?;
            for source in ["scrcpy --version", "check.bat"] {
                let cmd = command("batch", source, false)?;
                assert_eq!(dirs(&cmd), scrcpy_first);
                assert_eq!(command_env(&cmd, "ADB"), root.join("adb/adb.exe"));
                assert_eq!(
                    command_env(&cmd, "SCRCPY_SERVER_PATH"),
                    root.join("mirror/scrcpy-server")
                );
            }
            assert_eq!(
                dirs(&command("batch", "adb version\nscrcpy --version", true)?),
                adb_first
            );
            assert_eq!(
                dirs(&command("batch", "echo scrcpy_helper myscrcpy", false)?),
                adb_first
            );
        }
        Ok(())
    }

    #[test]
    fn process_pwsh_rejects_legacy_fallback() {
        assert!(process_pwsh("powershell.exe".into(), RuntimeSourceKind::Managed).is_err());
        assert!(process_pwsh("pwsh.exe".into(), RuntimeSourceKind::Managed).is_ok());
        assert!(process_pwsh("custom.exe".into(), RuntimeSourceKind::Custom).is_ok());
    }

    #[test]
    fn inline_shell_flags_match_v1() -> AppResult<()> {
        let temp = tempfile::tempdir()?;
        let paths = AppPaths::new(temp.path());
        paths.ensure()?;
        let runtime = RuntimeEnvironment::new(
            paths.clone(),
            create_platform_integration().process_terminator(),
        );
        let executable = std::env::current_exe()?.to_string_lossy().into_owned();
        let mut config = AppConfigSchema::default();
        config.powershell.provider = RuntimeSourceKind::Custom;
        config.powershell.custom_executable = Some(executable.clone());
        config.bash.provider = RuntimeSourceKind::Custom;
        config.bash.custom_executable = Some(executable);
        for (kind, expected) in [
            ("powershell", vec!["-NoProfile", "-ExecutionPolicy", "Bypass", "-Command",
                "$OutputEncoding = [System.Text.UTF8Encoding]::new($false); [Console]::OutputEncoding = [System.Text.Encoding]::UTF8; echo hello"]),
            ("bash", vec!["-lc", "echo hello"]),
        ] {
            let tool = ToolDefinition::from_json_value(json!({
                "id": "draft", "section": "custom", "title": "shell", "executor": {"kind": kind, "command": "echo hello"},
            }))?;
            let (command, _) = build(&tool, &HashMap::new(), &runtime, &config, &paths, false)?;
            assert_eq!(command.as_std().get_args().collect::<Vec<_>>(), expected);
        }
        Ok(())
    }
}
