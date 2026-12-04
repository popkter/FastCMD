use crate::{features::scripts::script_path, AppError, AppResult};
use poptools_domain::{
    render_template, validate_parameter_value, AppConfigSchema, AppPaths, ExecutorKind,
    ToolDefinition,
};
use poptools_infra::{
    android::{
        scrcpy_service::{prepare_embedded_window, scrcpy_command},
        ScrcpyLaunchOptions,
    },
    runtime::runtime_environment::{strip_verbatim_prefix, Executable, RuntimeEnvironment},
};
use serde_json::Value;
use std::{collections::HashMap, fs, path::PathBuf};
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
pub(super) fn build(
    tool: &ToolDefinition,
    mut values: HashMap<String, Value>,
    runtime: &RuntimeEnvironment,
    config: &AppConfigSchema,
    paths: &AppPaths,
    uses_adb: bool,
) -> AppResult<(Command, Option<ScrcpyLaunchOptions>)> {
    tool.validate()?;
    if !tool.enabled {
        return Err(AppError::Invalid("tool is disabled".into()));
    }
    for p in &tool.parameters {
        let value = validate_parameter_value(p, values.get(&p.id).unwrap_or(&p.default))?;
        values.insert(p.id.clone(), value);
    }
    let render = |s: &str| render_template(s, &values);
    let exec = &tool.executor;
    let source = render(&exec.command)?;
    if source.trim().is_empty() {
        return Err(AppError::Invalid("empty command".into()));
    }
    let args = exec
        .args
        .iter()
        .map(|s| render(s))
        .collect::<Result<Vec<_>, _>>()?;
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
    let mut projection = None;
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
                    .then(|| format!("PopTools-scrcpy-{}", Uuid::new_v4().simple())),
                ..Default::default()
            };
            let mut cmd = scrcpy_command(runtime, config, &options)?;
            if options.window_title.is_some() {
                prepare_embedded_window(&mut cmd);
            }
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
                vec![exec.command.clone()]
            } else {
                words(&exec.command)?
            };
            let (first, rest) = parts
                .split_first()
                .ok_or_else(|| AppError::Invalid("missing program".into()))?;
            let first = render(first)?.trim_matches('"').to_owned();
            let file = script_path(paths, &first);
            let program = if first.eq_ignore_ascii_case("adb") {
                runtime.resolve(Executable::Adb, config)?
            } else if file.is_file() {
                file
            } else {
                PathBuf::from(first)
            };
            let mut cmd = Command::new(program);
            for arg in rest {
                cmd.arg(render(arg)?);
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
                cmd.args(["-NoLogo", "-NoProfile", "-NonInteractive"]);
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
                cmd.arg(if executable == Executable::Powershell {
                    "-Command"
                } else {
                    "-c"
                })
                .arg(source);
                if executable == Executable::Bash {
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
            let file = if source_file.is_file() {
                source_file
            } else {
                fs::create_dir_all(&output)?;
                let file = output.join("command.bat");
                fs::write(&file, source.replace("\r\n", "\n").replace('\n', "\r\n"))?;
                file
            };
            let mut cmd = Command::new("cmd.exe");
            cmd.args(["/d", "/q", "/c"]).arg(file).args(args);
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
    let adb = runtime.resolve(Executable::Adb, config);
    let adb = if uses_adb { Some(adb?) } else { adb.ok() };
    if let Some(adb) = adb {
        cmd.env("POPTOOLS_ADB", &adb);
        if let Some(dir) = adb.parent() {
            let inherited = std::env::var_os("PATH").unwrap_or_default();
            let path = std::env::join_paths(
                std::iter::once(dir.to_owned()).chain(std::env::split_paths(&inherited)),
            )
            .map_err(|e| AppError::Invalid(e.to_string()))?;
            cmd.env("PATH", path);
        }
        if !device.is_empty() {
            cmd.env("ANDROID_SERIAL", device);
        }
    }
    fs::create_dir_all(&output)?;
    let cwd = exec
        .cwd
        .as_deref()
        .filter(|s| !s.trim().is_empty())
        .map(render)
        .transpose()?
        .map(PathBuf::from)
        .unwrap_or_else(|| output.clone());
    cmd.current_dir(cwd)
        .env("POPTOOLS_OUTPUT_DIR", output)
        .env("PYTHONIOENCODING", "utf-8")
        .env("PYTHONUNBUFFERED", "1");
    for (k, v) in &exec.env {
        cmd.env(k, render(v)?);
    }
    Ok((cmd, projection))
}
