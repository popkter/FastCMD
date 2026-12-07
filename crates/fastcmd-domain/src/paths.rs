use crate::DomainError;
use directories::BaseDirs;
use std::env;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

/// A snapshot of the workspace location. Accessors only construct paths.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AppPaths {
    data_dir: PathBuf,
}

impl AppPaths {
    pub fn new(data_dir: impl Into<PathBuf>) -> Self {
        Self {
            data_dir: data_dir.into(),
        }
    }

    /// Use the FastCmd or legacy workspace override, or the platform's per-user local data directory.
    pub fn from_environment() -> Result<Self, DomainError> {
        if let Some(path) = ["FASTCMD_DATA_DIR", "POPTOOLS_DATA_DIR"]
            .into_iter()
            .find_map(|name| env::var_os(name).filter(|value| !value.is_empty()))
        {
            return Ok(Self::new(path));
        }
        let dirs = BaseDirs::new().ok_or_else(|| {
            DomainError::Path("could not locate the user's application data directory".into())
        })?;
        Ok(Self::new(dirs.data_local_dir().join("FastCmd")))
    }

    pub fn data_dir(&self) -> &Path {
        &self.data_dir
    }

    pub fn config_file(&self) -> PathBuf {
        self.data_dir.join("config.json")
    }

    pub fn parameter_state_file(&self) -> PathBuf {
        self.data_dir.join("parameter-state.json")
    }

    pub fn tools_dir(&self) -> PathBuf {
        self.data_dir.join("tools")
    }

    pub fn custom_tools_dir(&self) -> PathBuf {
        self.tools_dir().join("custom")
    }

    pub fn override_tools_dir(&self) -> PathBuf {
        self.tools_dir().join("overrides")
    }

    pub fn scripts_dir(&self) -> PathBuf {
        self.data_dir.join("scripts")
    }

    pub fn outputs_dir(&self) -> PathBuf {
        self.data_dir.join("outputs")
    }

    pub fn backups_dir(&self) -> PathBuf {
        self.data_dir.join("backups")
    }

    pub fn logs_dir(&self) -> PathBuf {
        self.data_dir.join("logs")
    }

    pub fn runtime_dir(&self) -> PathBuf {
        self.data_dir.join("runtime")
    }

    pub fn python_dir(&self) -> PathBuf {
        self.data_dir.join("python")
    }

    pub fn python_runtime_dir(&self) -> PathBuf {
        self.python_dir().join("runtime")
    }

    pub fn python_venv_dir(&self) -> PathBuf {
        self.python_dir().join("venv")
    }

    pub fn plugins_dir(&self) -> PathBuf {
        self.data_dir.join("plugins")
    }

    pub fn updates_dir(&self) -> PathBuf {
        self.data_dir.join("updates")
    }

    pub fn themes_dir(&self) -> PathBuf {
        self.data_dir.join("themes")
    }

    pub fn video_cache_dir(&self) -> PathBuf {
        self.data_dir.join("video-preview-cache")
    }

    pub fn video_session_file(&self) -> PathBuf {
        self.data_dir.join("video-preview.json")
    }

    /// Idempotently create workspace directories, including any missing parents.
    pub fn ensure(&self) -> io::Result<()> {
        for dir in [
            self.custom_tools_dir(),
            self.override_tools_dir(),
            self.scripts_dir(),
            self.outputs_dir(),
            self.backups_dir(),
            self.logs_dir(),
            self.runtime_dir(),
            self.python_runtime_dir(),
            self.python_venv_dir(),
            self.plugins_dir(),
            self.updates_dir(),
            self.themes_dir(),
            self.video_cache_dir(),
        ] {
            fs::create_dir_all(dir)?;
        }
        Ok(())
    }
}

/// The platform identifier used by the bundled runtime manifests.
pub fn platform_key() -> Result<&'static str, DomainError> {
    match (env::consts::OS, env::consts::ARCH) {
        ("windows", "x86_64") => Ok("windows-x64"),
        ("windows", "aarch64") => Ok("windows-arm64"),
        ("macos", "x86_64") => Ok("macos-x64"),
        ("macos", "aarch64") => Ok("macos-arm64"),
        (os, arch) => Err(DomainError::Path(format!(
            "unsupported platform {os}/{arch}"
        ))),
    }
}

/// Whether a filename component is portable across supported workspace platforms.
/// Windows treats trailing dots/spaces and DOS device names specially.
pub fn single_path_segment(name: &str) -> bool {
    if name.is_empty()
        || name.ends_with([' ', '.'])
        || name.contains(['/', '\\', ':', '*', '?', '"', '<', '>', '|'])
        || name.chars().any(char::is_control)
    {
        return false;
    }
    let stem = name
        .split('.')
        .next()
        .unwrap_or("")
        .trim_end()
        .to_ascii_uppercase();
    if matches!(
        stem.as_str(),
        "CON" | "PRN" | "AUX" | "NUL" | "CONIN$" | "CONOUT$"
    ) {
        return false;
    }
    !stem
        .strip_prefix("COM")
        .or_else(|| stem.strip_prefix("LPT"))
        .is_some_and(|n| {
            matches!(
                n,
                "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9" | "¹" | "²" | "³"
            )
        })
}
