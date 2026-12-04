mod command;
use crate::{
    features::scripts::ScriptCatalogService, utf8::Utf8Stream, AppError, AppEvent, AppResult,
    ConsoleRingBuffer, EventSender, ResourceOccupationCoordinator,
};
use parking_lot::Mutex;
use poptools_domain::{
    AndroidDeviceMode, AppPaths, CapacityDecision, ConcurrencyPolicy, ConfigRepository,
    ExecutorDefinition, ExecutorKind, PluginKind, PresentationDefinition, ResourceGuard,
    ResourceKind, ToolDefinition, ToolOrigin, ToolSection,
};
use poptools_infra::{
    runtime::{
        background_process::{BackgroundProcess, OutputStream},
        runtime_environment::RuntimeEnvironment,
    },
    storage::config_repository::JsonConfigRepository,
};
use serde_json::Value;
use std::{
    collections::HashMap,
    sync::{Arc, Weak},
    time::Duration,
};
use tokio::sync::{oneshot, watch};

type Values = HashMap<String, Value>;
const SCRCPY_PRESET: &str = "preset.android.scrcpy";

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
                values.clone(),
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
            title: tool.title,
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
        let (console, sessions, events) = (
            self.console.clone(),
            self.sessions.clone(),
            self.events.clone(),
        );
        let tool_id = id.clone();
        tokio::spawn(async move {
            let decoders = [
                Mutex::new(Utf8Stream::default()),
                Mutex::new(Utf8Stream::default()),
            ];
            let result = child
                .wait_until(
                    timeout,
                    |stream, chunk| {
                        let (i, name) = match stream {
                            OutputStream::Stdout => (0, "stdout"),
                            OutputStream::Stderr => (1, "stderr"),
                        };
                        console.append_chunk(&id, name, &decoders[i].lock().push(chunk));
                    },
                    async {
                        let _ = cancel.await;
                    },
                )
                .await;
            for (i, name) in ["stdout", "stderr"].iter().enumerate() {
                console.append_chunk(&id, name, &decoders[i].lock().finish());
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
                Err(poptools_infra::InfraError::Io(ref error))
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
