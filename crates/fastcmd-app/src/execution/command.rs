use crate::{features::scripts::script_path, runtime_env_vars, AppError, AppResult};
use fastcmd_domain::{
    render_template_with_parameters, validate_parameter_value, AppConfigSchema, AppPaths,
    ExecutorKind, ToolDefinition,
};
use fastcmd_infra::{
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
                    .then(|| format!("FastCmd-scrcpy-{}", Uuid::new_v4().simple())),
                ..Default::default()
            };
            let mut cmd = scrcpy_command(runtime, config, &options)?;
            if options.window_title.is_some() {
                let scrcpy_exe = PathBuf::from(cmd.get_program());
                prepare_embedded_window(&mut cmd, &scrcpy_exe);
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
            let program = if first.eq_ignore_ascii_case("adb") {
                runtime.resolve(Executable::Adb, config)?
            } else if file.is_file() {
                file
            } else {
                PathBuf::from(first)
            };
            let mut cmd = Command::new(program);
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
                        cmd.arg("-Command").arg(format!(
                            "$OutputEncoding = [System.Text.UTF8Encoding]::new($false); [Console]::OutputEncoding = [System.Text.Encoding]::UTF8; {source}"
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
            let file = if source_file.is_file() {
                source_file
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
    let adb = runtime.resolve(Executable::Adb, config);
    let adb = if uses_adb { Some(adb?) } else { adb.ok() };
    if let Some(adb) = adb {
        cmd.envs(runtime_env_vars::aliases("ADB", &adb.to_string_lossy()));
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
        .envs(runtime_env_vars::aliases(
            "OUTPUT_DIR",
            &output.to_string_lossy(),
        ))
        .envs(runtime_env_vars::python_env(runtime, config))
        .env("PYTHONUTF8", "1")
        .env("NO_COLOR", "1")
        .env("TERM", "dumb")
        .env("PYTHONIOENCODING", "utf-8")
        .env("PYTHONUNBUFFERED", "1");
    for (k, v) in &exec.env {
        cmd.env(k, render(v)?);
    }
    Ok((cmd, projection))
}

#[cfg(test)]
mod tests {
    use super::*;
    use fastcmd_domain::RuntimeSourceKind;
    use fastcmd_platform::create_platform_integration;
    use serde_json::json;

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
