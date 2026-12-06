mod command;
use crate::{
    features::scripts::ScriptCatalogService, utf8::Utf8Stream, AppError, AppEvent, AppResult,
    ConsoleRingBuffer, EventSender, ResourceOccupationCoordinator,
};
use fastcmd_domain::{
    AndroidDeviceMode, AppPaths, CapacityDecision, ConcurrencyPolicy, ConfigRepository,
    ExecutorDefinition, ExecutorKind, ParameterDefinition, ParameterKind, PluginKind,
    PresentationDefinition, ResourceGuard, ResourceKind, ToolDefinition, ToolOrigin, ToolSection,
};
use fastcmd_infra::{
    runtime::{
        background_process::{BackgroundProcess, OutputStream},
        runtime_environment::RuntimeEnvironment,
    },
    storage::config_repository::JsonConfigRepository,
};
use parking_lot::Mutex;
use serde_json::Value;
use std::{
    collections::HashMap,
    sync::{Arc, Weak},
    time::Duration,
};
use tokio::sync::{oneshot, watch};

type Values = HashMap<String, Value>;
const SCRCPY_PRESET: &str = "preset.android.scrcpy";

enum StreamEncodingDecoder {
    Utf8(Utf8Stream),
    Latin1,
    Utf16 {
        little_endian: bool,
        pending: Vec<u8>,
    },
    #[cfg(windows)]
    CodePage {
        page: u32,
        pending: Vec<u8>,
    },
}

impl StreamEncodingDecoder {
    fn new(encoding: &str) -> Self {
        match encoding.trim().to_ascii_lowercase().as_str() {
            "latin1" | "latin-1" | "iso-8859-1" => Self::Latin1,
            "utf-16" | "utf-16le" => Self::Utf16 {
                little_endian: true,
                pending: Vec::new(),
            },
            "utf-16be" => Self::Utf16 {
                little_endian: false,
                pending: Vec::new(),
            },
            #[cfg(windows)]
            "gbk" | "gb2312" | "cp936" => Self::code_page(936),
            #[cfg(windows)]
            "gb18030" => Self::code_page(54936),
            #[cfg(windows)]
            "big5" | "cp950" => Self::code_page(950),
            #[cfg(windows)]
            "shift_jis" | "shift-jis" | "sjis" | "cp932" => Self::code_page(932),
            #[cfg(windows)]
            "ansi" | "system" => Self::code_page(0),
            #[cfg(windows)]
            "oem" => Self::code_page(1),
            _ => Self::Utf8(Utf8Stream::default()),
        }
    }

    #[cfg(windows)]
    fn code_page(page: u32) -> Self {
        let page = match page {
            // SAFETY: these Win32 functions have no arguments or preconditions.
            0 => unsafe { GetACP() },
            1 => unsafe { GetOEMCP() },
            page => page,
        };
        if page == 65001 {
            Self::Utf8(Utf8Stream::default())
        } else {
            Self::CodePage {
                page,
                pending: Vec::new(),
            }
        }
    }

    fn push(&mut self, bytes: &[u8]) -> String {
        match self {
            Self::Utf8(decoder) => decoder.push(bytes),
            Self::Latin1 => bytes.iter().map(|&byte| char::from(byte)).collect(),
            Self::Utf16 {
                little_endian,
                pending,
            } => {
                pending.extend_from_slice(bytes);
                let mut units: Vec<_> = pending
                    .chunks_exact(2)
                    .map(|pair| {
                        let pair = [pair[0], pair[1]];
                        if *little_endian {
                            u16::from_le_bytes(pair)
                        } else {
                            u16::from_be_bytes(pair)
                        }
                    })
                    .collect();
                if units
                    .last()
                    .is_some_and(|unit| (0xD800..=0xDBFF).contains(unit))
                {
                    units.pop();
                }
                pending.drain(..units.len() * 2);
                String::from_utf16_lossy(&units)
            }
            #[cfg(windows)]
            Self::CodePage { page, pending } => {
                pending.extend_from_slice(bytes);
                // Newline is ASCII in the supported Windows code pages. Keep
                // an unfinished line, but drain long lines at character boundaries.
                let complete = pending
                    .iter()
                    .rposition(|&b| b == b'\n')
                    .map_or(0, |i| i + 1);
                let end = if pending.len() - complete >= 16 * 1024 {
                    complete + complete_code_page_prefix(*page, &pending[complete..])
                } else {
                    complete
                };
                let text = decode_code_page(*page, &pending[..end]);
                pending.drain(..end);
                text
            }
        }
    }

    fn finish(&mut self) -> String {
        match self {
            Self::Utf8(decoder) => decoder.finish(),
            Self::Latin1 => String::new(),
            Self::Utf16 { pending, .. } => {
                // The only remaining bytes represent an incomplete code unit
                // or an unpaired high surrogate.
                let bytes = std::mem::take(pending);
                char::REPLACEMENT_CHARACTER
                    .to_string()
                    .repeat(bytes.len().div_ceil(2))
            }
            #[cfg(windows)]
            Self::CodePage { page, pending } => decode_code_page(*page, &std::mem::take(pending)),
        }
    }
}

// Keep escape parsing and partial secret matches across reads. Only an
// incomplete secret prefix is retained; even newline-free output stays bounded.
#[derive(Default)]
enum EscapeState {
    #[default]
    Text,
    Escape,
    Csi,
    Osc,
    OscEscape,
}

#[derive(Default)]
struct OutputCleaner {
    escape: EscapeState,
    pending: String,
}

impl OutputCleaner {
    fn push(&mut self, text: &str, secrets: &[String], finish: bool) -> String {
        use EscapeState::*;
        for c in text.chars() {
            self.escape = match self.escape {
                Text if c == '\x1b' => Escape,
                Text => {
                    self.pending.push(c);
                    Text
                }
                Escape if c == '[' => Csi,
                Escape if c == ']' => Osc,
                Escape => Text,
                Csi if ('@'..='~').contains(&c) => Text,
                Csi => Csi,
                Osc | OscEscape if c == '\x07' => Text,
                OscEscape if c == '\\' => Text,
                Osc | OscEscape if c == '\x1b' => OscEscape,
                Osc | OscEscape => Osc,
            };
        }
        let mut result = String::new();
        let mut offset = 0;
        while offset < self.pending.len() {
            let rest = &self.pending[offset..];
            if !finish
                && secrets
                    .iter()
                    .any(|secret| secret.len() > rest.len() && secret.starts_with(rest))
            {
                break;
            }
            if let Some(secret) = secrets
                .iter()
                .find(|secret| rest.starts_with(secret.as_str()))
            {
                result.push_str("***");
                offset += secret.len();
            } else if let Some(c) = rest.chars().next() {
                result.push(c);
                offset += c.len_utf8();
            }
        }
        self.pending.drain(..offset);
        result
    }
}

fn secret_values(tool: &ToolDefinition, values: &Values) -> Vec<String> {
    let mut secrets: Vec<_> = tool
        .parameters
        .iter()
        .filter(|p| p.kind == ParameterKind::Secret)
        .filter_map(|p| {
            let value = values.get(&p.id).unwrap_or(&p.default);
            if value.is_null() || value.as_str() == Some("") {
                None
            } else {
                Some(match value {
                    Value::String(s) => s.clone(),
                    Value::Bool(true) => "True".into(),
                    Value::Bool(false) => "False".into(),
                    _ => value.to_string(),
                })
            }
        })
        .collect();
    secrets.sort_by_key(|secret| std::cmp::Reverse(secret.len()));
    secrets.dedup();
    secrets
}

fn format_run_header(
    title: &str,
    parameters: &[ParameterDefinition],
    values: &Values,
    timestamp: &str,
    has_previous: bool,
) -> String {
    let summary = parameters
        .iter()
        .filter(|p| !matches!(p.kind, ParameterKind::Secret | ParameterKind::AndroidDevice))
        .filter_map(|p| {
            let value = match values.get(&p.id).unwrap_or(&p.default) {
                Value::Null => return None,
                Value::String(s) => s.clone(),
                other => other.to_string(),
            };
            let value = value.trim().replace(['\r', '\n'], " ");
            if value.is_empty() {
                return None;
            }
            let value = if value.chars().count() > 24 {
                format!("{}…", value.chars().take(23).collect::<String>())
            } else {
                value
            };
            Some(format!("{}={value}", p.label))
        })
        .take(2)
        .collect::<Vec<_>>()
        .join(", ");
    let prefix = if has_previous { "\n" } else { "" };
    if summary.is_empty() {
        format!("{prefix}── {timestamp} · {title} ──\n")
    } else {
        format!("{prefix}── {timestamp} · {title} ({summary}) ──\n")
    }
}

#[cfg(windows)]
#[link(name = "kernel32")]
extern "system" {
    fn MultiByteToWideChar(
        code_page: u32,
        flags: u32,
        multi_byte_str: *const u8,
        cb_multi_byte: i32,
        wide_char_str: *mut u16,
        cch_wide_char: i32,
    ) -> i32;
    fn IsDBCSLeadByteEx(code_page: u32, test_char: u8) -> i32;
    fn GetACP() -> u32;
    fn GetOEMCP() -> u32;
}

#[cfg(windows)]
fn complete_code_page_prefix(page: u32, bytes: &[u8]) -> usize {
    let mut offset = 0;
    while offset < bytes.len() {
        let first = bytes[offset];
        let remaining = &bytes[offset..];
        let length = if page == 54936 && (0x81..=0xFE).contains(&first) {
            if remaining.get(1).is_some_and(u8::is_ascii_digit) {
                4
            } else {
                2
            }
        // SAFETY: this function accepts a code page and a single byte by value.
        } else if unsafe { IsDBCSLeadByteEx(page, first) } != 0 {
            2
        } else {
            1
        };
        if remaining.len() < length {
            break;
        }
        offset += length;
    }
    offset
}

#[cfg(windows)]
fn decode_code_page(page: u32, bytes: &[u8]) -> String {
    if bytes.is_empty() {
        return String::new();
    }
    let Ok(length) = i32::try_from(bytes.len()) else {
        return String::from_utf8_lossy(bytes).into_owned();
    };
    // SAFETY: the input slice has length bytes; a null output with zero
    // capacity requests the required size. The second call owns that buffer.
    let needed =
        unsafe { MultiByteToWideChar(page, 0, bytes.as_ptr(), length, std::ptr::null_mut(), 0) };
    if needed > 0 {
        let mut units = vec![0; needed as usize];
        let written = unsafe {
            MultiByteToWideChar(page, 0, bytes.as_ptr(), length, units.as_mut_ptr(), needed)
        };
        if written > 0 {
            return String::from_utf16_lossy(&units[..written as usize]);
        }
    }
    String::from_utf8_lossy(bytes).into_owned()
}

#[derive(Clone, Debug, Eq, PartialEq, serde::Serialize)]
pub struct ScrcpyWindowSession {
    pub pid: u32,
    pub title: String,
}

struct Active {
    id: String,
    title: String,
    scrcpy: bool,
    projection_target: Option<(String, u32)>,
    window: Option<ScrcpyWindowSession>,
    resources: Vec<PluginKind>,
    stop: Option<oneshot::Sender<()>>,
    done: watch::Receiver<bool>,
}
enum StartIntent {
    New,
    ConfirmReplacement(String),
    SwitchDisplay,
}
struct Pending {
    tool: ToolDefinition,
    values: Values,
    victim: String,
}
#[derive(Default)]
struct Sessions {
    active: Vec<Active>,
    pending: Option<Pending>,
    starting: Option<(String, Vec<PluginKind>)>,
    closed: bool,
}
impl Sessions {
    fn decide(&self, policy: &ConcurrencyPolicy, tool: &ToolDefinition) -> CapacityDecision {
        let fifo = self
            .active
            .iter()
            .filter(|a| !a.scrcpy)
            .map(|a| a.id.clone())
            .collect::<Vec<_>>();
        policy.decide(
            tool,
            &fifo,
            self.active.iter().any(|a| a.scrcpy),
            self.pending.is_some(),
        )
    }
    fn request_replacement(
        &mut self,
        events: &EventSender,
        tool: ToolDefinition,
        values: Values,
        victim_id: &str,
    ) {
        let victim_title = self
            .active
            .iter()
            .find(|a| a.id == victim_id)
            .map(|a| a.title.clone())
            .unwrap_or_default();
        let _ = events.send(AppEvent::ExecutionCapacityRequested {
            requested_tool_id: tool.id.clone(),
            victim_tool_id: victim_id.into(),
            victim_title,
        });
        self.pending = Some(Pending {
            tool,
            values,
            victim: victim_id.into(),
        });
    }
}
/// Covers the interval between resolving a runtime and stopping the confirmed victim.
/// Dropping a cancelled launch also releases its plugin reservation.
struct Starting<'a>(&'a Mutex<Sessions>);
impl Drop for Starting<'_> {
    fn drop(&mut self) {
        self.0.lock().starting = None;
    }
}
pub(crate) struct ExecutionServices {
    pub paths: AppPaths,
    pub config: Arc<JsonConfigRepository>,
    pub runtime: Arc<RuntimeEnvironment>,
    pub runner: BackgroundProcess,
    pub occupation: Weak<ResourceOccupationCoordinator>,
    pub events: EventSender,
}

pub struct ExecutionCoordinator {
    paths: AppPaths,
    config: Arc<JsonConfigRepository>,
    runtime: Arc<RuntimeEnvironment>,
    runner: BackgroundProcess,
    console: Arc<ConsoleRingBuffer>,
    occupation: Weak<ResourceOccupationCoordinator>,
    scripts: Arc<ScriptCatalogService>,
    events: EventSender,
    gate: tokio::sync::Mutex<()>,
    sessions: Arc<Mutex<Sessions>>,
}
impl ExecutionCoordinator {
    pub(crate) fn new(
        services: ExecutionServices,
        console: Arc<ConsoleRingBuffer>,
        scripts: Arc<ScriptCatalogService>,
    ) -> Self {
        Self {
            paths: services.paths,
            config: services.config,
            runtime: services.runtime,
            runner: services.runner,
            console,
            occupation: services.occupation,
            scripts,
            events: services.events,
            gate: Default::default(),
            sessions: Default::default(),
        }
    }
    pub fn running(&self) -> Vec<String> {
        self.sessions
            .lock()
            .active
            .iter()
            .map(|a| a.id.clone())
            .collect()
    }

    pub fn scrcpy_window_session(&self) -> Option<ScrcpyWindowSession> {
        self.sessions
            .lock()
            .active
            .iter()
            .find_map(|active| active.window.clone())
    }

    pub async fn stop_scrcpy_window_session(&self, pid: u32, title: &str) -> bool {
        // Hold the start/stop gate across the identity check and cancellation.
        // A timeout from an old window must never stop its replacement.
        let _gate = self.gate.lock().await;
        if self
            .scrcpy_window_session()
            .is_some_and(|s| s.pid == pid && s.title == title)
        {
            self.stop_locked(SCRCPY_PRESET).await
        } else {
            false
        }
    }
    /// Resolve the effective bundled or user tool at the time the shell requests it.
    pub async fn start_tool(&self, id: &str, values: Values) -> AppResult<CapacityDecision> {
        self.start(self.resolve_tool(id)?, values).await
    }
    fn resolve_tool(&self, id: &str) -> AppResult<ToolDefinition> {
        match self.scripts.resolve(id) {
            Err(AppError::NotFound(_)) if id == SCRCPY_PRESET => Ok(scrcpy_preset_definition()),
            result => result,
        }
    }
    pub async fn project_scrcpy_display(&self, serial: String, display_id: i32) -> AppResult<()> {
        if serial.is_empty() || serial.contains(|c: char| c.is_whitespace() || c.is_control()) {
            return Err(AppError::Invalid("invalid Android device serial".into()));
        }
        let display_id = u32::try_from(display_id)
            .map_err(|_| AppError::Invalid("invalid display ID".into()))?;
        let target = (serial, display_id);
        let _gate = self.gate.lock().await;
        {
            let state = self.sessions.lock();
            if state.closed {
                return Err(AppError::Closed);
            }
            if state.active.iter().any(|active| {
                active.id == SCRCPY_PRESET && active.projection_target.as_ref() == Some(&target)
            }) {
                return Ok(());
            }
        }
        let tool = self.resolve_tool(SCRCPY_PRESET)?;
        if tool.executor.kind != ExecutorKind::Internal
            || !tool.executor.command.eq_ignore_ascii_case("scrcpy")
        {
            return Err(AppError::Invalid(
                "projection preset must use scrcpy".into(),
            ));
        }
        let values = HashMap::from([
            ("__android_device__".into(), Value::from(target.0)),
            ("displayId".into(), Value::from(display_id)),
        ]);
        match self
            .start_locked(tool, values, StartIntent::SwitchDisplay)
            .await?
        {
            CapacityDecision::StartScrcpy => Ok(()),
            _ => Err(AppError::Busy("scrcpy is already in use".into())),
        }
    }
    pub async fn start(&self, tool: ToolDefinition, values: Values) -> AppResult<CapacityDecision> {
        let _gate = self.gate.lock().await;
        self.start_locked(tool, values, StartIntent::New).await
    }
    async fn start_locked(
        &self,
        tool: ToolDefinition,
        values: Values,
        intent: StartIntent,
    ) -> AppResult<CapacityDecision> {
        let mut values = values;
        let config = self.config.load()?;
        let policy = ConcurrencyPolicy::new(config.execution.custom_script_concurrency);
        let decision = {
            let mut state = self.sessions.lock();
            if state.closed {
                return Err(AppError::Closed);
            }
            let decision = match state.active.iter().find(|a| a.id == tool.id) {
                Some(active) if matches!(intent, StartIntent::SwitchDisplay) && active.scrcpy => {
                    CapacityDecision::StartScrcpy
                }
                Some(_) => return Ok(CapacityDecision::AlreadyRunning),
                None => state.decide(&policy, &tool),
            };
            if matches!(
                decision,
                CapacityDecision::Start
                    | CapacityDecision::StartScrcpy
                    | CapacityDecision::Replace { .. }
            ) {
                if let Err(error) = command::resolve_values(&tool, &mut values) {
                    let message = match &error {
                        AppError::Invalid(message) => message.clone(),
                        _ => error.to_string(),
                    };
                    let message = OutputCleaner::default().push(
                        &message,
                        &secret_values(&tool, &values),
                        true,
                    );
                    self.console
                        .append_chunk(&tool.id, "stderr", &format!("{message}\n"));
                    return Err(error);
                }
            }
            match &decision {
                CapacityDecision::Replace { victim_id } if !matches!(&intent, StartIntent::ConfirmReplacement(id) if id == victim_id) =>
                {
                    state.request_replacement(&self.events, tool, values, victim_id);
                    return Ok(decision);
                }
                CapacityDecision::Start
                | CapacityDecision::StartScrcpy
                | CapacityDecision::Replace { .. } => {}
                _ => return Ok(decision),
            }
            decision
        };
        let scrcpy = decision == CapacityDecision::StartScrcpy;
        // An ordinary script can call any installed runtime through a wrapper.
        // Static ADB analysis controls device setup, not plugin mutation safety.
        let resources = if scrcpy {
            vec![PluginKind::Android]
        } else {
            vec![
                PluginKind::Android,
                PluginKind::Python,
                PluginKind::Powershell,
            ]
        };
        let uses_adb = scrcpy || self.scripts.analysis.analyze(&tool).uses_adb;
        let occupation = self.occupation.upgrade().ok_or(AppError::Closed)?;
        let (mut cmd, projection) = occupation.admit(&resources, || {
            let cmd = command::build(
                &tool,
                &values,
                &self.runtime,
                &config,
                &self.paths,
                uses_adb,
            )?;
            self.sessions.lock().starting = Some((tool.title.clone(), resources.clone()));
            Ok(cmd)
        })?;
        let _reservation = Starting(&self.sessions);
        if matches!(intent, StartIntent::SwitchDisplay) {
            self.stop_locked(SCRCPY_PRESET).await;
        }
        if let CapacityDecision::Replace { victim_id } = &decision {
            self.stop_locked(victim_id).await;
            let mut state = self.sessions.lock();
            if let CapacityDecision::Replace { victim_id } = state.decide(&policy, &tool) {
                state.request_replacement(&self.events, tool, values, &victim_id);
                return Ok(CapacityDecision::Replace { victim_id });
            }
        }
        let child = self.runner.spawn(&mut cmd)?;
        let window = match projection.as_ref().and_then(|p| p.window_title.clone()) {
            Some(title) => Some(ScrcpyWindowSession {
                pid: child
                    .id()
                    .ok_or_else(|| AppError::Invalid("missing scrcpy process ID".into()))?,
                title,
            }),
            None => None,
        };
        let (stop, cancel) = oneshot::channel();
        let (finished, done) = watch::channel(false);
        let secrets = secret_values(&tool, &values);
        let id = tool.id;
        let timeout = Duration::from_secs(u64::from(tool.executor.timeout_seconds.unwrap_or(
            if scrcpy {
                u32::MAX
            } else {
                config.execution.default_timeout_seconds
            },
        )));
        self.sessions.lock().active.push(Active {
            id: id.clone(),
            title: tool.title.clone(),
            scrcpy,
            projection_target: projection.map(|p| (p.serial, p.display_id)),
            window,
            resources: resources.clone(),
            stop: Some(stop),
            done,
        });
        let _ = self.events.send(AppEvent::ExecutionStateChanged {
            tool_id: id.clone(),
            running: true,
            exit_code: None,
            status: "running".into(),
        });
        let has_previous = !self.console.snapshot(&id).is_empty();
        let timestamp = chrono::Local::now().format("%H:%M:%S").to_string();
        let header = format_run_header(
            &tool.title,
            &tool.parameters,
            &values,
            &timestamp,
            has_previous,
        );
        self.console.append_chunk(&id, "meta", &header);
        let (console, sessions, events) = (
            self.console.clone(),
            self.sessions.clone(),
            self.events.clone(),
        );
        let tool_id = id.clone();
        let encoding = tool.executor.encoding;
        tokio::spawn(async move {
            let decoders = [
                Mutex::new(StreamEncodingDecoder::new(&encoding)),
                Mutex::new(StreamEncodingDecoder::new(&encoding)),
            ];
            let cleaners = [
                Mutex::new(OutputCleaner::default()),
                Mutex::new(OutputCleaner::default()),
            ];
            let result = child
                .wait_until(
                    timeout,
                    |stream, chunk| {
                        let (i, name) = match stream {
                            OutputStream::Stdout => (0, "stdout"),
                            OutputStream::Stderr => (1, "stderr"),
                        };
                        let text = decoders[i].lock().push(chunk);
                        let clean = cleaners[i].lock().push(&text, &secrets, false);
                        console.append_chunk(&id, name, &clean);
                    },
                    async {
                        let _ = cancel.await;
                    },
                )
                .await;
            for (i, name) in ["stdout", "stderr"].iter().enumerate() {
                let text = decoders[i].lock().finish();
                let clean = cleaners[i].lock().push(&text, &secrets, true);
                console.append_chunk(&id, name, &clean);
                console.flush(&id, name);
            }
            let (code, status) = match result {
                Ok(status) => (
                    status.code(),
                    if status.success() {
                        "completed".into()
                    } else {
                        "failed".into()
                    },
                ),
                Err(fastcmd_infra::InfraError::Io(ref error))
                    if error.kind() == std::io::ErrorKind::Interrupted =>
                {
                    (None, "已停止".into())
                }
                Err(error) => (None, error.to_string()),
            };
            let mut state = sessions.lock();
            state.active.retain(|a| a.id != id);
            let _ = events.send(AppEvent::ExecutionStateChanged {
                tool_id: id,
                running: false,
                exit_code: code,
                status,
            });
            finished.send_replace(true);
        });
        if let Err(error) = self.scripts.record_tool_use(&tool_id) {
            if !matches!(error, AppError::NotFound(_)) {
                tracing::warn!(%error,tool_id,"could not record tool use");
            }
        }
        Ok(if scrcpy {
            CapacityDecision::StartScrcpy
        } else {
            CapacityDecision::Start
        })
    }
    pub async fn confirm_replacement(&self) -> AppResult<CapacityDecision> {
        let _gate = self.gate.lock().await;
        let pending = self
            .sessions
            .lock()
            .pending
            .take()
            .ok_or_else(|| AppError::NotFound("pending replacement".into()))?;
        self.start_locked(
            pending.tool,
            pending.values,
            StartIntent::ConfirmReplacement(pending.victim),
        )
        .await
    }
    pub async fn cancel_replacement(&self) -> bool {
        let _gate = self.gate.lock().await;
        self.sessions.lock().pending.take().is_some()
    }
    async fn stop_locked(&self, id: &str) -> bool {
        let mut done = {
            let mut s = self.sessions.lock();
            let Some(active) = s.active.iter_mut().find(|a| a.id == id) else {
                return false;
            };
            if let Some(stop) = active.stop.take() {
                let _ = stop.send(());
            }
            active.done.clone()
        };
        let _ = done.wait_for(|v| *v).await;
        true
    }
    pub async fn stop(&self, id: &str) -> bool {
        let _gate = self.gate.lock().await;
        self.stop_locked(id).await
    }
    pub async fn stop_all(&self) {
        let _gate = self.gate.lock().await;
        self.drain().await
    }
    pub(crate) async fn shutdown(&self) {
        let _gate = self.gate.lock().await;
        self.sessions.lock().closed = true;
        self.drain().await
    }
    async fn drain(&self) {
        self.sessions.lock().pending = None;
        for id in self.running() {
            self.stop_locked(&id).await;
        }
    }
}
impl ResourceGuard for ExecutionCoordinator {
    fn occupation_reason(&self, resource: &ResourceKind) -> Option<String> {
        let ResourceKind::Plugin(kind) = resource;
        let state = self.sessions.lock();
        if let Some((title, kinds)) = &state.starting {
            if kinds.contains(kind) {
                return Some(format!("{title} is starting"));
            }
        }
        state
            .active
            .iter()
            .find(|a| a.resources.contains(kind))
            .map(|a| format!("{} is running", a.title))
    }
}

impl Drop for ExecutionCoordinator {
    fn drop(&mut self) {
        for active in &mut self.sessions.lock().active {
            if let Some(cancel) = active.stop.take() {
                let _ = cancel.send(());
            }
        }
    }
}

fn scrcpy_preset_definition() -> ToolDefinition {
    ToolDefinition {
        schema_version: 1,
        id: SCRCPY_PRESET.into(),
        revision: 1,
        origin: ToolOrigin::Builtin,
        section: ToolSection::Preset,
        title: "安卓投屏".into(),
        description: "查看并控制 Android 设备".into(),
        tags: vec!["Android".into(), "投屏".into(), "scrcpy".into()],
        editable: false,
        enabled: true,
        executor: ExecutorDefinition {
            kind: ExecutorKind::Internal,
            command: "scrcpy".into(),
            args: Vec::new(),
            cwd: None,
            timeout_seconds: None,
            encoding: "utf-8".into(),
            env: HashMap::new(),
            requirements: vec!["adb".into(), "scrcpy".into()],
            android_device_mode: AndroidDeviceMode::Use,
        },
        parameters: Vec::new(),
        presentation: PresentationDefinition {
            icon: "cast".into(),
            order: 902,
            confirm_before_run: false,
            output_mode: "inline".into(),
        },
    }
}

#[cfg(test)]
mod tests {
    use super::{
        format_run_header, ConsoleRingBuffer, OutputCleaner, ParameterDefinition, ParameterKind,
        StreamEncodingDecoder, Values,
    };
    use serde_json::json;

    #[test]
    fn run_headers_summarize_only_non_secret_parameters() {
        let parameters = vec![
            ParameterDefinition {
                kind: ParameterKind::Secret,
                default: json!("private-default"),
                ..ParameterDefinition::new("secret", "Secret")
            },
            ParameterDefinition {
                kind: ParameterKind::AndroidDevice,
                default: json!("device-id"),
                ..ParameterDefinition::new("device", "Device")
            },
            ParameterDefinition::new("empty", "Empty"),
            ParameterDefinition::new("body", "Body"),
            ParameterDefinition {
                default: json!("12345678901234567890123456789"),
                ..ParameterDefinition::new("long", "Long")
            },
            ParameterDefinition {
                default: json!("ignored"),
                ..ParameterDefinition::new("extra", "Extra")
            },
        ];
        let values = Values::from([
            ("secret".into(), json!("private-value")),
            ("body".into(), json!("  hello\r\nworld  ")),
        ]);
        assert_eq!(
            format_run_header("Script", &parameters, &values, "12:34:56", false),
            "── 12:34:56 · Script (Body=hello  world, Long=12345678901234567890123…) ──\n"
        );
        assert_eq!(
            format_run_header("Script", &parameters[..3], &values, "12:34:57", true),
            "\n── 12:34:57 · Script ──\n"
        );
    }

    #[test]
    fn repeated_run_headers_publish_separate_meta_lines() {
        let console = ConsoleRingBuffer::new(20);
        for timestamp in ["12:34:56", "12:34:57"] {
            let header = format_run_header(
                "Script",
                &[],
                &Values::new(),
                timestamp,
                !console.snapshot("script").is_empty(),
            );
            console.append_chunk("script", "meta", &header);
            console.append_chunk("script", "stdout", "output\n");
        }
        let lines = console.snapshot("script");
        assert_eq!(
            lines
                .iter()
                .map(|line| (line.stream.as_str(), line.text.as_str()))
                .collect::<Vec<_>>(),
            vec![
                ("meta", "── 12:34:56 · Script ──"),
                ("stdout", "output"),
                ("meta", ""),
                ("meta", "── 12:34:57 · Script ──"),
                ("stdout", "output"),
            ]
        );
        assert!(console.snapshot("other").is_empty());
    }

    #[test]
    fn cleans_split_escapes_and_secret_matches_before_publishing() {
        let secrets = vec!["secret-key".to_owned(), "secret".to_owned()];
        let mut cleaner = OutputCleaner::default();
        let mut output = cleaner.push("before \x1b[3", &secrets, false);
        output.push_str(&cleaner.push("1msec", &secrets, false));
        output.push_str(&cleaner.push("ret\x1b[0m-key \x1b]title", &secrets, false));
        output.push_str(&cleaner.push("\x1b", &secrets, false));
        output.push_str(&cleaner.push("\\after secret", &secrets, false));
        output.push_str(&cleaner.push("", &secrets, true));
        assert_eq!(output, "before *** after ***");
    }

    #[test]
    fn decode_utf8_and_utf16_across_reads() {
        let mut decoder = StreamEncodingDecoder::new(" UTF8 ");
        let bytes = "测试中文\n".as_bytes();
        let mut text = decoder.push(&bytes[..2]);
        text.push_str(&decoder.push(&bytes[2..]));
        text.push_str(&decoder.finish());
        assert_eq!(text, "测试中文\n");
        for (name, little_endian) in [("utf-16le", true), ("utf-16be", false)] {
            let mut decoder = StreamEncodingDecoder::new(name);
            let bytes: Vec<_> = "测试🙂\n"
                .encode_utf16()
                .flat_map(|u| {
                    if little_endian {
                        u.to_le_bytes()
                    } else {
                        u.to_be_bytes()
                    }
                })
                .collect();
            let mut text = String::new();
            for byte in bytes {
                text.push_str(&decoder.push(&[byte]));
            }
            text.push_str(&decoder.finish());
            assert_eq!(text, "测试🙂\n");
        }
        let mut latin1 = StreamEncodingDecoder::new("ISO-8859-1");
        assert_eq!(latin1.push(&[0xE9, b'\n']), "é\n");
    }

    #[cfg(windows)]
    #[test]
    fn decode_gbk_and_gb18030_across_reads() {
        let bytes = [0xB2, 0xE2, 0xCA, 0xD4, 0xD6, 0xD0, 0xCE, 0xC4];
        for encoding in ["gbk", "cp936", "gb2312", "gb18030"] {
            let mut decoder = StreamEncodingDecoder::new(encoding);
            assert_eq!(decoder.push(&bytes), "");
            assert_eq!(decoder.finish(), "测试中文");
            assert_eq!(decoder.push(&bytes[..3]), "");
            assert_eq!(decoder.push(&bytes[3..7]), "");
            assert_eq!(decoder.push(&[bytes[7], b'\n']), "测试中文\n");
            assert_eq!(decoder.finish(), "");
        }
        let mut decoder = StreamEncodingDecoder::new("gb18030");
        let mut bytes = vec![b'a'; 16 * 1024];
        bytes.extend([0x90, 0x30, 0x81]);
        assert_eq!(decoder.push(&bytes), "a".repeat(16 * 1024));
        assert_eq!(decoder.push(&[0x30, b'\n']), "𐀀\n");
    }
}
