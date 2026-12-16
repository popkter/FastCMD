use crate::{AppError, AppEvent, AppResult, EventSender, ResourceOccupationCoordinator};
use chrono::Local;
use fastcmd_domain::{AppPaths, ConfigRepository, PluginKind, ResourceGuard, ResourceKind};
use fastcmd_infra::{
    android::{scrcpy_service::scrcpy_command, ScrcpyLaunchOptions},
    runtime::runtime_environment::{strip_verbatim_prefix, Executable, RuntimeEnvironment},
    storage::config_repository::JsonConfigRepository,
};
use fastcmd_platform::ProcessTerminator;
use parking_lot::Mutex;
use std::{
    fs,
    path::{Path, PathBuf},
    process::Stdio,
    sync::{Arc, Weak},
    time::Duration,
    time::Instant,
};
use tokio::{
    process::{Child, Command},
    sync::{oneshot, watch},
    time::timeout,
};
use uuid::Uuid;

struct Capture {
    dir: PathBuf,
    stop: Option<oneshot::Sender<()>>,
    done: watch::Receiver<bool>,
}
#[derive(Default)]
struct State {
    active: Option<Capture>,
    finished: Option<(PathBuf, Result<(), String>)>,
    closed: bool,
}
#[derive(Clone, Debug, serde::Serialize)]
pub struct RecordingStatus {
    pub recording: bool,
    pub capture_directory: Option<PathBuf>,
    pub default_output_directory: Option<PathBuf>,
}

pub struct AndroidRecordingService {
    paths: AppPaths,
    runtime: Arc<RuntimeEnvironment>,
    config: Arc<JsonConfigRepository>,
    terminator: Arc<dyn ProcessTerminator>,
    occupation: Weak<ResourceOccupationCoordinator>,
    events: EventSender,
    state: Arc<Mutex<State>>,
}
impl AndroidRecordingService {
    pub fn new(
        paths: AppPaths,
        runtime: Arc<RuntimeEnvironment>,
        config: Arc<JsonConfigRepository>,
        terminator: Arc<dyn ProcessTerminator>,
        occupation: Weak<ResourceOccupationCoordinator>,
        events: EventSender,
    ) -> Self {
        Self {
            paths,
            runtime,
            config,
            terminator,
            occupation,
            events,
            state: Default::default(),
        }
    }
    pub fn recording(&self) -> bool {
        self.state.lock().active.is_some()
    }
    pub fn capture_directory(&self) -> Option<PathBuf> {
        self.status().capture_directory
    }

    pub fn status(&self) -> RecordingStatus {
        let s = self.state.lock();
        RecordingStatus {
            recording: s.active.is_some(),
            capture_directory: s
                .active
                .as_ref()
                .map(|c| strip_verbatim_prefix(c.dir.clone()))
                .or_else(|| {
                    s.finished
                        .as_ref()
                        .filter(|(_, res)| res.is_ok())
                        .map(|(dir, _)| strip_verbatim_prefix(dir.clone()))
                }),
            default_output_directory: default_recording_output_dir(&self.paths),
        }
    }
    pub fn start(&self, serial: &str) -> AppResult<()> {
        let handle =
            tokio::runtime::Handle::try_current().map_err(|e| AppError::Invalid(e.to_string()))?;
        let occupation = self.occupation.upgrade().ok_or(AppError::Closed)?;
        occupation.admit(&[PluginKind::Android], || self.launch(serial, &handle))
    }

    fn launch(&self, serial: &str, handle: &tokio::runtime::Handle) -> AppResult<()> {
        let mut state = self.state.lock();
        if state.closed {
            return Err(AppError::Closed);
        }
        if state.active.is_some() {
            return Err(AppError::Busy("录制正在进行中".into()));
        }
        if let Some((prev_dir, result)) = &state.finished {
            if result.is_err() {
                let _ = fs::remove_dir_all(prev_dir);
                state.finished = None;
            } else {
                return Err(AppError::Busy(
                    "finish or discard the previous capture".into(),
                ));
            }
        }
        let config = self.config.load()?;
        let dir = self
            .paths
            .outputs_dir()
            .join(format!("recording-{}", Uuid::new_v4()));
        let options = ScrcpyLaunchOptions {
            serial: serial.into(),
            record_path: Some(dir.join("recording.mp4")),
            audio_source: Some("voice-performance".into()),
            no_control: true,
            no_audio_playback: true,
            ..Default::default()
        };
        let mut video = scrcpy_command(&self.runtime, &config, &options)?;
        // An off-screen SDL window still gets a taskbar button. --no-window
        // disables local video playback without disabling the MP4 stream.
        video.args(["--audio-codec=aac", "--no-window"]);
        #[cfg(windows)]
        fastcmd_platform::prepare_interruptible_command(&mut video);
        let video = Command::from(video);
        let adb = self.runtime.resolve(Executable::Adb, &config)?;
        fs::create_dir_all(&dir)?;
        let (video, log) = match spawn_capture(video, &adb, serial, &dir, Duration::from_secs(3)) {
            Ok(children) => children,
            Err(err) => {
                if let Err(error) = fs::remove_dir_all(&dir) {
                    tracing::warn!(%error,"could not remove failed capture");
                }
                return Err(err);
            }
        };
        let (stop, stopped) = oneshot::channel();
        let (finished, done) = watch::channel(false);
        state.active = Some(Capture {
            dir: dir.clone(),
            stop: Some(stop),
            done,
        });
        let state = self.state.clone();
        let events = self.events.clone();
        let terminator = self.terminator.clone();
        emit(&events, true, false, "recording");
        handle.spawn(async move {
            let result = supervise(video, log, stopped, &*terminator, &dir)
                .await
                .map_err(|e| e.to_string());
            let mut state = state.lock();
            state.active = None;
            emit(
                &events,
                false,
                false,
                result
                    .as_ref()
                    .err()
                    .map_or("ready to export", String::as_str),
            );
            state.finished = Some((dir, result));
            finished.send_replace(true);
        });
        Ok(())
    }
    pub async fn stop(&self) -> AppResult<PathBuf> {
        let done = self.state.lock().active.as_mut().map(|c| {
            if let Some(stop) = c.stop.take() {
                let _ = stop.send(());
            }
            c.done.clone()
        });
        if let Some(mut done) = done {
            let _ = done.wait_for(|d| *d).await;
        }
        match self.state.lock().finished.as_ref() {
            Some((dir, Ok(()))) => Ok(dir.clone()),
            Some((_, Err(e))) => Err(AppError::Invalid(e.clone())),
            None => Err(AppError::NotFound("capture".into())),
        }
    }
    /// Publish the two files together. Retain the capture on a failed export for retry.
    pub fn export(&self, parent: &Path) -> AppResult<PathBuf> {
        let mut s = self.state.lock();
        let (dir, result) = s
            .finished
            .as_ref()
            .ok_or_else(|| AppError::NotFound("completed capture".into()))?;
        if let Err(e) = result {
            return Err(AppError::Invalid(e.clone()));
        }
        fs::create_dir_all(parent)?;
        if parent.canonicalize()?.starts_with(dir.canonicalize()?) {
            return Err(AppError::Invalid("export folder is inside capture".into()));
        }
        let dest = unique_timestamp_dir(parent);
        let stage = parent.join(format!(".export-{}", Uuid::new_v4()));
        fs::create_dir(&stage)?;
        emit(&self.events, false, true, "exporting");
        let copied = (|| -> std::io::Result<()> {
            for name in ["recording.mp4", "logcat.txt"] {
                fs::copy(dir.join(name), stage.join(name))?;
            }
            fs::rename(&stage, &dest)
        })();
        if let Err(e) = copied {
            let _ = fs::remove_dir_all(stage);
            emit(&self.events, false, false, &e.to_string());
            return Err(e.into());
        }
        if let Err(error) = fs::remove_dir_all(dir) {
            tracing::warn!(%error,"could not remove exported capture");
        }
        s.finished = None;
        emit(&self.events, false, false, "exported");
        Ok(strip_verbatim_prefix(dest))
    }
    pub fn discard(&self) -> AppResult<()> {
        let mut s = self.state.lock();
        if s.active.is_some() {
            return Err(AppError::Busy("recording".into()));
        }
        if let Some((dir, _)) = &s.finished {
            fs::remove_dir_all(dir)?;
        }
        s.finished = None;
        emit(&self.events, false, false, "discarded");
        Ok(())
    }
    pub(crate) async fn shutdown(&self) {
        self.state.lock().closed = true;
        if self.recording() {
            let _ = self.stop().await;
        }
    }
}
fn emit(events: &EventSender, recording: bool, exporting: bool, message: &str) {
    let _ = events.send(AppEvent::RecordingStateChanged {
        recording,
        exporting,
        message: message.into(),
    });
}
/// Clear the selected device's buffer before opening the capture stream.
/// The recording RPC already runs off the Qt thread; bound this best-effort
/// command so an unresponsive device cannot prevent recording indefinitely.
fn clear_logcat(adb: &Path, serial: &str, limit: Duration) {
    let mut command = std::process::Command::new(adb);
    command
        .args(["-s", serial, "logcat", "-c"])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        command.creation_flags(0x0800_0000);
    }
    let result = (|| -> std::io::Result<()> {
        let mut child = command.spawn()?;
        let deadline = Instant::now() + limit;
        loop {
            match child.try_wait() {
                Ok(Some(status)) if status.success() => return Ok(()),
                Ok(Some(status)) => {
                    return Err(std::io::Error::other(format!(
                        "adb logcat -c exited with {status}"
                    )))
                }
                Ok(None) if Instant::now() < deadline => {
                    std::thread::sleep(Duration::from_millis(20))
                }
                result => {
                    let _ = child.kill();
                    let _ = child.wait();
                    return Err(result.err().unwrap_or_else(|| {
                        std::io::Error::new(std::io::ErrorKind::TimedOut, "adb logcat -c timed out")
                    }));
                }
            }
        }
    })();
    if let Err(error) = result {
        tracing::debug!(%error, "could not clear logcat before capture");
    }
}

fn spawn_capture(
    mut video: Command,
    adb: &Path,
    serial: &str,
    dir: &Path,
    clear_timeout: Duration,
) -> AppResult<(Child, Child)> {
    let mut log = Command::new(adb);
    log.args(["-s", serial, "logcat", "-v", "threadtime"])
        .stdin(Stdio::null())
        .stdout(fs::File::create(dir.join("logcat.txt"))?)
        .stderr(Stdio::null())
        .kill_on_drop(true);
    #[cfg(windows)]
    log.creation_flags(0x0800_0000);
    video
        .stderr(fs::File::create(dir.join("scrcpy.log"))?)
        .stdout(Stdio::null())
        .kill_on_drop(true);
    clear_logcat(adb, serial, clear_timeout);
    let log = log.spawn()?;
    Ok((video.spawn()?, log))
}

async fn supervise(
    mut video: Child,
    mut log: Child,
    stopped: oneshot::Receiver<()>,
    terminator: &dyn ProcessTerminator,
    dir: &Path,
) -> AppResult<()> {
    let recording = dir.join("recording.mp4");
    let status = tokio::select! {
        result = video.wait() => result.map_err(AppError::from),
        result = log.wait() => {
            let _ = finish_video(&mut video, terminator, &recording).await;
            Err(AppError::Invalid(format!("logcat ended during recording: {}", result?)))
        }
        _ = stopped => finish_video(&mut video, terminator, &recording).await,
    };
    // Local stdout redirection avoids a second pull from a disconnected device.
    // Terminate the process tree so shim/wrapper child processes release logcat.txt.
    if let Some(pid) = log.id() {
        if let Err(error) = terminator.terminate_tree(pid) {
            tracing::debug!(%error, "could not terminate logcat process tree");
        }
    }
    if let Err(error) = log.kill().await {
        tracing::debug!(%error, "logcat already stopped");
    }
    let status = status?;
    if !status.success() || !has_recording_data(&recording) {
        let detail = read_scrcpy_error_tail(&dir.join("scrcpy.log"));
        let msg = if detail.is_empty() {
            format!("scrcpy capture failed ({status})")
        } else {
            format!("录屏失败（{status}）：{detail}")
        };
        return Err(AppError::Invalid(msg));
    }
    Ok(())
}

fn has_recording_data(path: &Path) -> bool {
    fs::metadata(path).is_ok_and(|meta| meta.len() > 0)
}

fn read_scrcpy_error_tail(log_path: &Path) -> String {
    fs::read_to_string(log_path)
        .ok()
        .and_then(|content| {
            content
                .lines()
                .rev()
                .map(str::trim)
                .find(|line| !line.is_empty())
                .map(str::to_owned)
        })
        .unwrap_or_default()
}

fn default_recording_output_dir(paths: &AppPaths) -> Option<PathBuf> {
    let home = std::env::var_os("USERPROFILE")
        .or_else(|| std::env::var_os("HOME"))
        .map(PathBuf::from);
    if let Some(home) = home {
        let downloads = home.join("Downloads");
        if downloads.is_dir() {
            return Some(strip_verbatim_prefix(downloads));
        }
        if home.is_dir() {
            return Some(strip_verbatim_prefix(home));
        }
    }
    Some(strip_verbatim_prefix(paths.outputs_dir()))
}

fn unique_timestamp_dir(parent: &Path) -> PathBuf {
    let now = Local::now();
    let base = parent.join(now.format("%Y-%m-%d-%H-%M").to_string());
    if !base.exists() {
        return base;
    }
    let with_sec = parent.join(now.format("%Y-%m-%d-%H-%M-%S").to_string());
    if !with_sec.exists() {
        return with_sec;
    }
    parent.join(format!(
        "{}-{}",
        now.format("%Y-%m-%d-%H-%M-%S"),
        &Uuid::new_v4().simple().to_string()[..6]
    ))
}

async fn finish_video(
    child: &mut Child,
    terminator: &dyn ProcessTerminator,
    recording: &Path,
) -> AppResult<std::process::ExitStatus> {
    // A headless scrcpy can accept an interrupt before the first packet.
    // Wait for the MP4 header on a quick stop, reserving at least two of
    // the eight seconds for shutdown even if the encoder never starts.
    for remaining in (1..=8).rev() {
        if let Some(status) = child.try_wait()? {
            return Ok(status);
        }
        if let Some(pid) = child
            .id()
            .filter(|_| remaining <= 2 || has_recording_data(recording))
        {
            if let Err(error) = terminator.request_interrupt(pid) {
                tracing::debug!(%error, "could not interrupt scrcpy recording");
            }
        }
        if let Ok(status) = timeout(Duration::from_secs(1), child.wait()).await {
            return Ok(status?);
        }
    }
    if let Some(pid) = child.id() {
        let _ = terminator.terminate_tree(pid);
    }
    child.kill().await?;
    Err(AppError::Invalid(
        "scrcpy failed to finalize the recording".into(),
    ))
}
impl ResourceGuard for AndroidRecordingService {
    fn occupation_reason(&self, resource: &ResourceKind) -> Option<String> {
        (*resource == ResourceKind::Plugin(PluginKind::Android) && self.recording())
            .then(|| "Android recording is active".into())
    }
}

impl Drop for AndroidRecordingService {
    fn drop(&mut self) {
        if let Some(capture) = self.state.lock().active.as_mut() {
            if let Some(stop) = capture.stop.take() {
                let _ = stop.send(());
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[tokio::test]
    async fn clears_logcat_before_capture() -> Result<(), Box<dyn std::error::Error>> {
        let temp = tempfile::tempdir()?;
        let dir = temp.path();
        let marker = dir.join("cleared.txt");
        #[cfg(windows)]
        let (adb, script, video) = (
            dir.join("adb.cmd"),
            format!("@echo off\r\nif \"%4\"==\"-c\" (echo cleared>\"{}\" & exit /b 0)\r\nif exist \"{}\" echo cleared\r\n", marker.display(), marker.display()),
            { let mut cmd = Command::new("cmd.exe"); cmd.args(["/C", "exit", "0"]); cmd },
        );
        #[cfg(not(windows))]
        let (adb, script, video) = (
            dir.join("adb"),
            format!("#!/bin/sh\nif [ \"$4\" = -c ]; then touch '{}' ; exit 0; fi\n[ -f '{}' ] && echo cleared\n", marker.display(), marker.display()),
            Command::new("true"),
        );
        fs::write(&adb, script)?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            fs::set_permissions(&adb, fs::Permissions::from_mode(0o700))?;
        }
        let (mut video, mut log) =
            spawn_capture(video, &adb, "test-serial", dir, Duration::from_secs(30))?;
        log.wait().await?;
        video.wait().await?;
        assert_eq!(
            fs::read_to_string(dir.join("logcat.txt"))?.trim(),
            "cleared"
        );
        Ok(())
    }
}
