use std::{
    collections::BTreeMap,
    sync::{Arc, Mutex},
    time::Duration,
};

use poptools_domain::AppConfigSchema;
use tokio::process::Command;

use crate::{
    runtime::{
        background_process::OutputStream,
        runtime_environment::{Executable, RuntimeEnvironment},
    },
    InfraError,
};

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize)]
pub struct AdbDevice {
    pub serial: String,
    pub state: String,
    pub model: Option<String>,
    pub product: Option<String>,
    pub device: Option<String>,
    pub transport_id: Option<u64>,
}

pub fn parse_adb_devices(output: &str) -> Vec<AdbDevice> {
    output.lines().filter_map(parse_device).collect()
}

fn parse_device(line: &str) -> Option<AdbDevice> {
    let mut fields = line.split_whitespace();
    let serial = fields.next()?;
    let state = match fields.next()? {
        "no" if fields.next() == Some("permissions") => "no permissions",
        state @ ("device" | "offline" | "unauthorized" | "connecting" | "authorizing"
        | "recovery" | "rescue" | "sideload" | "bootloader" | "host" | "detached") => state,
        _ => return None,
    };
    let mut result = AdbDevice {
        serial: serial.into(),
        state: state.into(),
        model: None,
        product: None,
        device: None,
        transport_id: None,
    };
    for (key, value) in fields.filter_map(|field| field.split_once(':')) {
        match key {
            "model" => result.model = Some(value.into()),
            "product" => result.product = Some(value.into()),
            "device" => result.device = Some(value.into()),
            "transport_id" => result.transport_id = value.parse().ok(),
            _ => {}
        }
    }
    Some(result)
}

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize)]
pub struct AndroidDisplay {
    pub id: u32,
    pub name: Option<String>,
    pub resolution: Option<(u32, u32)>,
}

fn parse_resolution(value: &str) -> Option<(u32, u32)> {
    let (width, height) = value.split_once('x')?;
    Some((width.trim().parse().ok()?, height.trim().parse().ok()?))
}

// Older workspaces queried scrcpy --list-displays instead of dumpsys.
fn parse_scrcpy_display(line: &str) -> Option<AndroidDisplay> {
    let line = line.strip_prefix("[server] INFO:").unwrap_or(line).trim();
    let args = line.strip_prefix("--display-id")?;
    let args = args
        .strip_prefix('=')
        .or_else(|| args.strip_prefix(char::is_whitespace))?
        .trim_start();
    let mut fields = args.splitn(2, char::is_whitespace);
    let id = fields.next()?.parse().ok()?;
    let detail = fields.next().unwrap_or("").trim();
    let detail = detail
        .strip_prefix('(')
        .and_then(|v| v.strip_suffix(')'))
        .unwrap_or(detail);
    let (name, size) = detail
        .rsplit_once(',')
        .map_or((None, detail), |(name, size)| {
            (Some(name.trim().to_owned()), size)
        });
    Some(AndroidDisplay {
        id,
        name,
        resolution: parse_resolution(size),
    })
}

/// Parse the logical display IDs accepted by scrcpy. A physical display's
/// uniqueId and modeId are different identifiers and can be much larger.
pub fn parse_android_displays(output: &str) -> Vec<AndroidDisplay> {
    let mut displays = BTreeMap::new();
    let mut section_id = None;
    for line in output.lines().map(str::trim) {
        if let Some(display) = parse_scrcpy_display(line) {
            displays.insert(display.id, display);
            continue;
        }
        if let Some(id) = line
            .strip_prefix("Display ")
            .and_then(|s| s.strip_suffix(':'))
        {
            section_id = id.parse().ok();
            continue;
        }
        if let Some(id) = line.strip_prefix("mDisplayId=") {
            section_id = id.trim().parse().ok();
            continue;
        }
        let Some((field, info)) = line.split_once("DisplayInfo{") else {
            continue;
        };
        if !matches!(
            field.trim(),
            "" | "mBaseDisplayInfo=" | "mOverrideDisplayInfo=" | "mDisplayInfo="
        ) {
            continue;
        }
        let id = info
            .split(',')
            .find_map(|part| {
                let value = part.trim().strip_prefix("displayId")?;
                value.trim_start_matches([' ', '=']).parse::<u32>().ok()
            })
            .or(section_id);
        let Some(id) = id else { continue };
        let name = info
            .split_once('"')
            .and_then(|(_, rest)| rest.split_once('"'))
            .map(|(name, _)| name.to_owned());
        let resolution = info.split(',').find_map(|part| {
            let part = part.trim().strip_prefix("real ")?;
            parse_resolution(part.trim_end_matches('}'))
        });
        let display = displays.entry(id).or_insert(AndroidDisplay {
            id,
            name: None,
            resolution: None,
        });
        if let Some(name) = name {
            display.name = Some(name);
        }
        if let Some(resolution) = resolution {
            display.resolution = Some(resolution);
        }
    }
    displays.into_values().collect()
}

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct AndroidProcess {
    pub pid: u32,
    pub name: String,
    pub user: String,
}

/// Android toolbox and toybox both place USER and PID first and NAME last.
pub fn parse_ps_output(stdout: &str) -> Vec<AndroidProcess> {
    let mut processes = BTreeMap::new();
    for line in stdout.lines() {
        let fields: Vec<_> = line.split_whitespace().collect();
        if fields.len() < 3 {
            continue;
        }
        let Ok(pid) = fields[1].parse::<u32>() else {
            continue;
        };
        if pid == 0 {
            continue;
        }
        processes.entry(pid).or_insert_with(|| AndroidProcess {
            pid,
            name: fields[fields.len() - 1].into(),
            user: fields[0].into(),
        });
    }
    processes.into_values().collect()
}

pub struct AdbDeviceService {
    runtime: Arc<RuntimeEnvironment>,
}

impl AdbDeviceService {
    pub fn new(runtime: Arc<RuntimeEnvironment>) -> Self {
        Self { runtime }
    }

    pub async fn list_devices(
        &self,
        config: &AppConfigSchema,
    ) -> Result<Vec<AdbDevice>, InfraError> {
        let stdout = self.query(config, &["devices", "-l"]).await?;
        Ok(parse_adb_devices(&String::from_utf8_lossy(&stdout)))
    }

    pub async fn list_processes(
        &self,
        config: &AppConfigSchema,
        serial: &str,
    ) -> Result<Vec<AndroidProcess>, InfraError> {
        if serial.trim().is_empty() {
            return Err(InfraError::Invalid("missing Android device serial".into()));
        }
        if let Ok(output) = self
            .query(config, &["-s", serial, "shell", "ps", "-A"])
            .await
        {
            let processes = parse_ps_output(&String::from_utf8_lossy(&output));
            if !processes.is_empty() {
                return Ok(processes);
            }
        }
        let output = self.query(config, &["-s", serial, "shell", "ps"]).await?;
        Ok(parse_ps_output(&String::from_utf8_lossy(&output)))
    }

    pub async fn list_displays(
        &self,
        config: &AppConfigSchema,
        serial: &str,
    ) -> Result<Vec<AndroidDisplay>, InfraError> {
        if serial.trim().is_empty() {
            return Err(InfraError::Invalid("missing Android device serial".into()));
        }
        let stdout = self
            .query(config, &["-s", serial, "shell", "dumpsys", "display"])
            .await?;
        let displays = parse_android_displays(&String::from_utf8_lossy(&stdout));
        if !displays.is_empty() {
            return Ok(displays);
        }
        if let Ok(scrcpy_displays) = self.list_displays_via_scrcpy(config, serial).await {
            if !scrcpy_displays.is_empty() {
                return Ok(scrcpy_displays);
            }
        }
        Ok(vec![AndroidDisplay {
            id: 0,
            name: Some("主屏幕".into()),
            resolution: None,
        }])
    }

    async fn list_displays_via_scrcpy(
        &self,
        config: &AppConfigSchema,
        serial: &str,
    ) -> Result<Vec<AndroidDisplay>, InfraError> {
        let scrcpy = crate::runtime::runtime_environment::resolve_shim_target(
            &self.runtime.resolve(Executable::Scrcpy, config)?,
        );
        let adb = self.runtime.resolve(Executable::Adb, config)?;
        let mut command = Command::new(&scrcpy);
        command
            .args(["--serial", serial, "--list-displays"])
            .env("ADB", adb);
        if let Some(server) = crate::runtime::runtime_environment::find_scrcpy_server(&scrcpy) {
            command.env("SCRCPY_SERVER_PATH", server);
        }
        let output = Mutex::new(Vec::new());
        let status = self
            .runtime
            .background_process()
            .run(&mut command, Duration::from_secs(15), |_, bytes| {
                let mut out = output.lock().unwrap_or_else(|err| err.into_inner());
                let n = bytes.len().min((256 * 1024usize).saturating_sub(out.len()));
                out.extend_from_slice(&bytes[..n]);
            })
            .await?;
        let output = output.into_inner().unwrap_or_else(|err| err.into_inner());
        let displays = parse_android_displays(&String::from_utf8_lossy(&output));
        if status.success() || !displays.is_empty() {
            Ok(displays)
        } else {
            Ok(Vec::new())
        }
    }

    async fn query(&self, config: &AppConfigSchema, args: &[&str]) -> Result<Vec<u8>, InfraError> {
        let mut command = Command::new(self.runtime.resolve(Executable::Adb, config)?);
        command.args(args);
        // Some dumpsys implementations include a long history. Drain both pipes
        // to completion and report a truncated result instead of parsing a prefix.
        let stdout = Mutex::new(Vec::new());
        let stderr = Mutex::new(Vec::new());
        const STDOUT_LIMIT: usize = 16 * 1024 * 1024;
        let status = self
            .runtime
            .background_process()
            .run(&mut command, Duration::from_secs(15), |stream, bytes| {
                let (target, limit) = match stream {
                    OutputStream::Stdout => (&stdout, STDOUT_LIMIT + 1),
                    OutputStream::Stderr => (&stderr, 16 * 1024),
                };
                let mut out = target.lock().unwrap_or_else(|err| err.into_inner());
                let n = bytes.len().min(limit - out.len());
                out.extend_from_slice(&bytes[..n]);
            })
            .await?;
        if !status.success() {
            let stderr = stderr.into_inner().unwrap_or_else(|err| err.into_inner());
            return Err(InfraError::Invalid(format!(
                "adb exited with {status}: {}",
                String::from_utf8_lossy(&stderr).trim()
            )));
        }
        let stdout = stdout.into_inner().unwrap_or_else(|err| err.into_inner());
        if stdout.len() > STDOUT_LIMIT {
            return Err(InfraError::Invalid("adb output exceeded 16 MiB".into()));
        }
        Ok(stdout)
    }
}

#[cfg(test)]
mod process_tests {
    use super::*;
    #[test]
    fn parses_modern_ps() {
        let rows = parse_ps_output("USER PID PPID VSZ RSS WCHAN ADDR S NAME\nu0_a12 42 1 10 9 0 0 S com.example\nroot 1 0 0 0 0 0 S init\nu0_a12 42 1 10 9 0 0 S com.example");
        assert_eq!(rows.len(), 2);
        assert_eq!(rows[0].pid, 1);
        assert_eq!(
            rows[1],
            AndroidProcess {
                pid: 42,
                name: "com.example".into(),
                user: "u0_a12".into()
            }
        );
    }
    #[test]
    fn parses_legacy_ps() {
        let rows = parse_ps_output("USER PID PPID VSIZE RSS WCHAN PC NAME\nsystem 123 1 1024 512 ffffffff 0000 system_server");
        assert_eq!(
            rows,
            vec![AndroidProcess {
                pid: 123,
                name: "system_server".into(),
                user: "system".into()
            }]
        );
    }
    #[test]
    fn skips_malformed_ps() {
        assert!(
            parse_ps_output("\nUSER PID NAME\ninvalid\nroot nope init\nroot 12\nroot 0 init")
                .is_empty()
        );
    }
}
