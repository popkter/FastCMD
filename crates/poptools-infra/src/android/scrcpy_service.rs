use std::{
    env,
    ffi::OsString,
    path::{Path, PathBuf},
    process::{Child, Command, ExitStatus, Stdio},
    sync::Arc,
};

use poptools_domain::AppConfigSchema;
use poptools_platform::ProcessTerminator;

use crate::{
    runtime::runtime_environment::{Executable, RuntimeEnvironment},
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
    let scrcpy = runtime.resolve(Executable::Scrcpy, config)?;
    let dir = scrcpy
        .parent()
        .ok_or_else(|| InfraError::Invalid("missing scrcpy directory".into()))?;
    let server = server_path(dir)?;
    let mut dirs = vec![dir.to_owned()];
    if let Some(adb_dir) = adb.parent().filter(|adb_dir| *adb_dir != dir) {
        dirs.push(adb_dir.to_owned());
    }
    if let Some(inherited) = env::var_os("PATH") {
        dirs.extend(env::split_paths(&inherited));
    }
    let path = env::join_paths(dirs)
        .map_err(|err| InfraError::Invalid(format!("invalid scrcpy PATH: {err}")))?;
    let mut cmd = Command::new(scrcpy);
    cmd.args(options.arguments())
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

fn server_path(bin_dir: &Path) -> Result<PathBuf, InfraError> {
    let bundled = bin_dir.join("scrcpy-server");
    if bundled.is_file() {
        return Ok(bundled);
    }
    // Package managers commonly place the server under PREFIX/share/scrcpy.
    if let Some(prefix) = bin_dir.parent() {
        let installed = prefix.join("share/scrcpy/scrcpy-server");
        if installed.is_file() {
            return Ok(installed);
        }
    }
    Err(InfraError::Invalid(format!(
        "missing scrcpy-server at {}",
        bundled.display()
    )))
}

impl Drop for ScrcpyController {
    fn drop(&mut self) {
        if let Err(error) = self.kill() {
            tracing::warn!(%error, "could not stop the scrcpy process tree");
        }
    }
}
