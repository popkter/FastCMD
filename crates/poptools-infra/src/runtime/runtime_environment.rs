use std::{
    env, fs,
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
    time::Duration,
};

use poptools_domain::{AppConfigSchema, AppPaths, PluginKind, RuntimeSourceKind};
use poptools_platform::ProcessTerminator;
use tokio::process::Command;

use super::{
    background_process::{BackgroundProcess, OutputStream},
    plugin_service::PluginService,
};
use crate::InfraError;

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Executable {
    Python,
    Adb,
    Scrcpy,
    Powershell,
    Bash,
}

impl Executable {
    fn name(self) -> &'static str {
        match self {
            Self::Python => "python",
            Self::Adb => "adb",
            Self::Scrcpy => "scrcpy",
            Self::Powershell => "pwsh",
            Self::Bash => "bash",
        }
    }
}

pub struct RuntimeEnvironment {
    paths: AppPaths,
    plugins: PluginService,
    runner: BackgroundProcess,
    search_path: Vec<PathBuf>,
}

impl RuntimeEnvironment {
    pub fn new(paths: AppPaths, terminator: Arc<dyn ProcessTerminator>) -> Self {
        let mut search_path: Vec<PathBuf> = env::var_os("PATH")
            .map(|value| {
                env::split_paths(&value)
                    .filter(|dir| dir.is_absolute())
                    .collect()
            })
            .unwrap_or_default();
        // Git for Windows normally adds only its cmd directory to PATH.
        if cfg!(windows) {
            if let Some(programs) = env::var_os("ProgramFiles") {
                let git = PathBuf::from(programs).join("Git");
                search_path.extend([git.join("bin"), git.join("usr/bin")]);
            }
        }
        Self {
            plugins: PluginService::new(paths.clone()),
            paths,
            runner: BackgroundProcess::new(terminator),
            search_path,
        }
    }

    pub(crate) fn background_process(&self) -> &BackgroundProcess {
        &self.runner
    }

    pub fn resolve(
        &self,
        kind: Executable,
        config: &AppConfigSchema,
    ) -> Result<PathBuf, InfraError> {
        let (settings, custom) = match kind {
            Executable::Python => (&config.python, &config.python.custom_executable),
            Executable::Powershell => (&config.powershell, &config.powershell.custom_executable),
            Executable::Adb => (
                &config.android.runtime,
                &config.android.runtime.custom_executable,
            ),
            Executable::Scrcpy => (&config.android.runtime, &config.android.custom_scrcpy),
            Executable::Bash => (&config.bash, &config.bash.custom_executable),
        };
        let path = match settings.provider {
            RuntimeSourceKind::Custom => {
                let path = Path::new(custom.as_deref().unwrap_or(""));
                if !path.is_absolute() {
                    return Err(InfraError::Invalid(
                        "select an absolute executable path".into(),
                    ));
                }
                let path = fs::canonicalize(path)?;
                match fs::canonicalize(self.paths.plugins_dir()) {
                    Ok(managed) if path.starts_with(&managed) => {
                        return Err(InfraError::Invalid(
                            "custom executable is inside managed plugins".into(),
                        ))
                    }
                    Err(err) if err.kind() != std::io::ErrorKind::NotFound => {
                        return Err(err.into())
                    }
                    _ => {}
                }
                path
            }
            RuntimeSourceKind::Managed => match kind {
                Executable::Python => self.plugins.executable(PluginKind::Python)?,
                Executable::Powershell => self.plugins.executable(PluginKind::Powershell)?,
                Executable::Scrcpy => self.plugins.executable(PluginKind::Android)?,
                Executable::Adb => self
                    .plugins
                    .executable(PluginKind::Android)?
                    .with_file_name(native_name("adb")),
                Executable::Bash => {
                    return Err(InfraError::Invalid(
                        "Bash requires an automatic or custom provider".into(),
                    ))
                }
            },
            RuntimeSourceKind::Auto => {
                let name = native_name(kind.name());
                self.search_path
                    .iter()
                    .map(|dir| dir.join(&name))
                    .find(|p| p.is_file())
                    .ok_or_else(|| InfraError::Invalid(format!("{name} unavailable on PATH")))?
            }
        };
        if !path.is_file() {
            return Err(InfraError::Invalid(format!(
                "missing executable {}",
                path.display()
            )));
        }
        Ok(path)
    }

    /// Validate the identity and supported version of the selected executable before using it.
    pub async fn probe(
        &self,
        kind: Executable,
        config: &AppConfigSchema,
    ) -> Result<String, InfraError> {
        let path = self.resolve(kind, config)?;
        let mut cmd = Command::new(&path);
        let args: &[&str] = match kind {
            Executable::Python => &["-I", "-S", "-c", "import platform; print(platform.python_implementation(), platform.python_version())"],
            Executable::Powershell => &["-NoLogo","-NoProfile","-NonInteractive","-Command","'PowerShell ' + $PSVersionTable.PSVersion.ToString()"],
            Executable::Adb => &["version"],
            Executable::Scrcpy | Executable::Bash => &["--version"],
        };
        if kind == Executable::Scrcpy && !path.with_file_name("scrcpy-server").is_file() {
            return Err(InfraError::Invalid(
                "missing scrcpy-server beside scrcpy".into(),
            ));
        }
        cmd.args(args);
        let stdout = Mutex::new(Vec::new());
        let stderr = Mutex::new(Vec::new());
        let status = self
            .runner
            .run(&mut cmd, Duration::from_secs(15), |stream, chunk| {
                let target = match stream {
                    OutputStream::Stdout => &stdout,
                    OutputStream::Stderr => &stderr,
                };
                let mut out = target.lock().unwrap_or_else(|err| err.into_inner());
                let remaining = (16 * 1024usize).saturating_sub(out.len());
                out.extend_from_slice(&chunk[..chunk.len().min(remaining)]);
            })
            .await?;
        let stderr = stderr.into_inner().unwrap_or_else(|err| err.into_inner());
        if !status.success() {
            return Err(InfraError::Invalid(format!(
                "{} probe exited with {status}: {}",
                kind.name(),
                String::from_utf8_lossy(&stderr).trim()
            )));
        }
        let mut output = stdout.into_inner().unwrap_or_else(|err| err.into_inner());
        output.push(b'\n');
        output.extend(stderr);
        parse_version(kind, &String::from_utf8_lossy(&output))
    }
}

fn native_name(name: &str) -> String {
    format!("{name}{}", env::consts::EXE_SUFFIX)
}

fn parse_version(kind: Executable, output: &str) -> Result<String, InfraError> {
    let (marker, minimum) = match kind {
        Executable::Python => ("CPython ", (3, 11)),
        Executable::Powershell => ("PowerShell ", (7, 0)),
        Executable::Adb => ("Android Debug Bridge version ", (1, 0)),
        Executable::Scrcpy => ("scrcpy ", (1, 0)),
        Executable::Bash => ("GNU bash, version ", (1, 0)),
    };
    let version = output
        .lines()
        .find_map(|line| line.trim().strip_prefix(marker))
        .unwrap_or("")
        .split(|c: char| !(c.is_ascii_digit() || c == '.'))
        .next()
        .unwrap_or("");
    let mut parts = version.split('.').map(str::parse::<u32>);
    if let (Some(Ok(major)), Some(Ok(minor))) = (parts.next(), parts.next()) {
        if (major, minor) >= minimum && parts.all(|part| part.is_ok()) {
            return Ok(version.into());
        }
    }
    Err(InfraError::Invalid(format!(
        "unrecognized or unsupported {} version",
        kind.name()
    )))
}
