use std::{
    env,
    ffi::OsString,
    path::{Path, PathBuf},
    process::{Child, Command, ExitStatus, Stdio},
    sync::Arc,
};

use fastcmd_domain::AppConfigSchema;
use fastcmd_platform::ProcessTerminator;

use crate::{
    runtime::runtime_environment::{
        find_scrcpy_server, resolve_shim_target, Executable, RuntimeEnvironment,
    },
    InfraError,
};

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ScrcpyLaunchOptions {
    pub serial: String,
    pub display_id: u32,
    pub window_title: Option<String>,
    pub record_path: Option<PathBuf>,
    pub audio_source: Option<String>,
    pub no_control: bool,
    pub no_audio_playback: bool,
}

impl ScrcpyLaunchOptions {
    /// Each value is one OS argument, including recording paths and titles with spaces.
    pub fn arguments(&self) -> Vec<OsString> {
        let mut args = vec![
            "--serial".into(),
            self.serial.as_str().into(),
            format!("--display-id={}", self.display_id).into(),
        ];
        if let Some(title) = &self.window_title {
            args.extend(["--window-title".into(), title.as_str().into()]);
        }
        if let Some(path) = &self.record_path {
            args.extend(["--record".into(), path.as_os_str().to_owned()]);
        }
        if let Some(source) = &self.audio_source {
            args.extend(["--audio-source".into(), source.as_str().into()]);
        }
        if self.no_control {
            args.push("--no-control".into());
        }
        if self.no_audio_playback {
            args.push("--no-audio-playback".into());
        }
        args
    }
}

pub struct ScrcpyController {
    runtime: Arc<RuntimeEnvironment>,
    terminator: Arc<dyn ProcessTerminator>,
    child: Option<Child>,
}

impl ScrcpyController {
    pub fn new(runtime: Arc<RuntimeEnvironment>, terminator: Arc<dyn ProcessTerminator>) -> Self {
        Self {
            runtime,
            terminator,
            child: None,
        }
    }

    pub fn start(
        &mut self,
        config: &AppConfigSchema,
        options: &ScrcpyLaunchOptions,
    ) -> Result<u32, InfraError> {
        self.try_wait()?;
        if self.child.is_some() {
            return Err(InfraError::Busy("scrcpy is already running".into()));
        }
        let mut cmd = scrcpy_command(&self.runtime, config, options)?;
        let child = cmd.spawn()?;
        let id = child.id();
        self.child = Some(child);
        Ok(id)
    }

    /// Return a completed session's exit status once and release its handle.
    pub fn try_wait(&mut self) -> Result<Option<ExitStatus>, InfraError> {
        let Some(child) = &mut self.child else {
            return Ok(None);
        };
        let status = child.try_wait()?;
        if status.is_some() {
            self.child = None;
        }
        Ok(status)
    }

    pub fn kill(&mut self) -> Result<(), InfraError> {
        let Some(child) = &mut self.child else {
            return Ok(());
        };
        // Keep the process handle alive while the adapter enumerates descendants.
        let tree_result = self.terminator.terminate_tree(child.id());
        if child.try_wait()?.is_none() {
            child.kill()?;
            child.wait()?;
        }
        self.child = None;
        Ok(tree_result?)
    }
}

pub fn scrcpy_command(
    runtime: &RuntimeEnvironment,
    config: &AppConfigSchema,
    options: &ScrcpyLaunchOptions,
) -> Result<Command, InfraError> {
    if options.serial.trim().is_empty() {
        return Err(InfraError::Invalid("missing Android device serial".into()));
    }
    let adb = runtime.resolve(Executable::Adb, config)?;
    let scrcpy = resolve_shim_target(&runtime.resolve(Executable::Scrcpy, config)?);
    let dir = scrcpy
        .parent()
        .ok_or_else(|| InfraError::Invalid("missing scrcpy directory".into()))?;
    let server = find_scrcpy_server(&scrcpy).ok_or_else(|| {
        InfraError::Invalid(format!(
            "scrcpy 目录缺少 scrcpy-server（{}），请安装完整 Android 工具插件或完整 scrcpy 发行包",
            dir.display()
        ))
    })?;
    let mut dirs = vec![dir.to_owned()];
    if let Some(adb_dir) = adb.parent().filter(|adb_dir| *adb_dir != dir) {
        dirs.push(adb_dir.to_owned());
    }
    if let Some(inherited) = env::var_os("PATH") {
        dirs.extend(env::split_paths(&inherited));
    }
    let path = env::join_paths(dirs)
        .map_err(|err| InfraError::Invalid(format!("invalid scrcpy PATH: {err}")))?;
    let mut cmd = Command::new(&scrcpy);
    cmd.args(options.arguments())
        .current_dir(dir)
        .env("ADB", adb)
        .env("SCRCPY_SERVER_PATH", server)
        .env("PATH", path)
        .stdin(Stdio::null());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x0800_0000); // CREATE_NO_WINDOW
    }
    #[cfg(unix)]
    {
        use std::os::unix::process::CommandExt;
        cmd.process_group(0);
    }
    Ok(cmd)
}

/// Start the SDL window out of view until the desktop shell attaches it.
/// The shell fits the child to the video aspect ratio, including on scrcpy 3.x.
pub fn prepare_embedded_window(cmd: &mut Command, scrcpy_exe: &Path) {
    let is_sdl3 = scrcpy_exe
        .parent()
        .is_some_and(|dir| dir.join("SDL3.dll").is_file() || dir.join("libSDL3.0.dylib").is_file());
    // SDL shows its top-level window before Qt can attach it. Keep keyboard
    // focus (including a held Alt) in FastCmd during that first show.
    cmd.env("SDL_WINDOW_NO_ACTIVATION_WHEN_SHOWN", "1") // SDL2
        .env("SDL_WINDOW_ACTIVATE_WHEN_SHOWN", "0") // SDL3
        .env("SDL_WINDOW_ACTIVATE_WHEN_RAISED", "0");
    cmd.args([
        "--no-audio",
        "--window-borderless",
        "--window-x=-32000",
        "--window-y=-32000",
    ]);
    // SDL2 needs a real initial viewport; SDL3 can start tiny as long as
    // its own aspect-ratio lock does not fight the native host's geometry.
    if is_sdl3 {
        cmd.args([
            "--no-window-aspect-ratio-lock",
            "--window-width=1",
            "--window-height=1",
        ]);
    }
}

impl Drop for ScrcpyController {
    fn drop(&mut self) {
        if let Err(error) = self.kill() {
            tracing::warn!(%error, "could not stop the scrcpy process tree");
        }
    }
}
