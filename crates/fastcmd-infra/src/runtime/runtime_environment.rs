use std::{
    collections::HashMap,
    env, fs,
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};

use fastcmd_domain::{AppConfigSchema, AppPaths, PluginKind, RuntimeSourceKind};
use fastcmd_platform::ProcessTerminator;
use tokio::process::Command;

use super::{
    background_process::{BackgroundProcess, OutputStream},
    plugin_service::PluginService,
};
use crate::InfraError;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, serde::Deserialize)]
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

    fn candidates(self) -> &'static [&'static str] {
        match (self, cfg!(windows)) {
            (Self::Python, true) => &["python", "python3"],
            (Self::Python, false) => &["python3", "python"],
            (Self::Adb, _) => &["adb"],
            (Self::Scrcpy, _) => &["scrcpy"],
            (Self::Powershell, true) => &["pwsh", "powershell"],
            (Self::Powershell, false) => &["pwsh"],
            (Self::Bash, _) => &["bash"],
        }
    }

    fn missing_message(self) -> &'static str {
        match self {
            Self::Python => {
                "未找到 Python 解释器，请在设置中安装 Python 插件、指定本地路径或将其加入系统 PATH"
            }
            Self::Adb => {
                "未找到 ADB 可执行文件，请在设置中安装 Android 工具插件、指定本地 adb.exe 或将其加入系统 PATH"
            }
            Self::Scrcpy => {
                "未找到 scrcpy 可执行文件，请在设置中安装 Android 工具插件、指定本地 scrcpy.exe 或将其加入系统 PATH"
            }
            Self::Powershell => {
                "未找到 PowerShell（pwsh / powershell），请在设置中安装 PowerShell 插件或配置本地路径"
            }
            Self::Bash => {
                "未找到 Bash 可执行文件，请安装 Git for Windows 或在设置中指定本地 bash 路径"
            }
        }
    }
}

/// Remove the Windows extended-length (`\\?\`) prefix produced by `fs::canonicalize`.
/// FFmpeg and some CLI wrappers reject verbatim paths.
pub fn strip_verbatim_prefix(path: PathBuf) -> PathBuf {
    #[cfg(windows)]
    {
        if let Some(raw) = path.to_str() {
            if let Some(unc) = raw.strip_prefix(r"\\?\UNC\") {
                return PathBuf::from(format!(r"\\{unc}"));
            }
            if let Some(rest) = raw.strip_prefix(r"\\?\") {
                return PathBuf::from(rest);
            }
        }
    }
    path
}

/// Resolve Scoop `.shim` indirections so sibling resources (like `scrcpy-server`) can be found.
pub fn resolve_shim_target(path: &Path) -> PathBuf {
    resolve_usable_shim_target(path).unwrap_or_else(|| strip_verbatim_prefix(path.to_path_buf()))
}

/// Resolve a usable executable without falling back to a broken Scoop wrapper.
pub fn resolve_usable_shim_target(path: &Path) -> Option<PathBuf> {
    #[cfg(windows)]
    {
        let shim = path.with_extension("shim");
        if shim.is_file() {
            if let Ok(content) = fs::read_to_string(&shim) {
                for line in content.lines() {
                    if let Some((key, value)) = line.trim_start_matches('\u{feff}').split_once('=')
                    {
                        if key.trim().eq_ignore_ascii_case("path") {
                            let target = PathBuf::from(value.trim().trim_matches('"'));
                            return is_usable_executable(&target)
                                .then(|| strip_verbatim_prefix(target));
                        }
                    }
                }
            } else {
                return None;
            }
        }
    }
    is_usable_executable(path).then(|| strip_verbatim_prefix(path.to_path_buf()))
}

/// Locate `scrcpy-server` beside `scrcpy` or in standard package-manager layouts.
pub fn find_scrcpy_server(scrcpy_executable: &Path) -> Option<PathBuf> {
    let resolved = resolve_shim_target(scrcpy_executable);
    let bin_dir = resolved.parent()?;
    let bundled = bin_dir.join("scrcpy-server");
    if bundled.is_file() {
        return Some(strip_verbatim_prefix(bundled));
    }
    if let Some(prefix) = bin_dir.parent() {
        let installed = prefix.join("share/scrcpy/scrcpy-server");
        if installed.is_file() {
            return Some(strip_verbatim_prefix(installed));
        }
    }
    None
}

pub struct RuntimeEnvironment {
    paths: AppPaths,
    plugins: PluginService,
    runner: BackgroundProcess,
    search_path: Vec<PathBuf>,
    system_cache: Mutex<HashMap<Executable, (Instant, Option<PathBuf>)>>,
    #[cfg(windows)]
    launchers: Mutex<Option<tempfile::TempDir>>,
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
            system_cache: Mutex::new(HashMap::new()),
            #[cfg(windows)]
            launchers: Mutex::new(None),
        }
    }

    pub fn outputs_dir(&self) -> PathBuf {
        self.paths.outputs_dir()
    }

    // The directory belongs to this runtime. Commands get their targets from
    // their own environment, so changing settings never retargets another tab.
    #[cfg(windows)]
    pub fn launcher_dir(&self, kind: Executable) -> Result<PathBuf, InfraError> {
        let folder = match kind {
            Executable::Python => "python",
            Executable::Scrcpy => "android",
            _ => return Err(InfraError::Invalid("unsupported runtime launcher".into())),
        };
        let mut cache = self.launchers.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(root) = cache.as_ref() {
            return Ok(root.path().join(folder));
        }
        let root = tempfile::Builder::new()
            .prefix("fastcmd-commands-")
            .tempdir()?;
        let program = include_bytes!(concat!(env!("OUT_DIR"), "/runtime-launcher.exe"));
        for (dir, names) in [
            ("python", &["python3.exe", "pip.exe", "pip3.exe"][..]),
            ("android", &["scrcpy.exe"][..]),
        ] {
            let path = root.path().join(dir);
            fs::create_dir(&path)?;
            for name in names {
                fs::write(path.join(name), program)?;
            }
        }
        let path = root.path().join(folder);
        *cache = Some(root);
        Ok(path)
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
                let selected = fs::canonicalize(path)?;
                let resolved = resolve_usable_shim_target(path).ok_or_else(|| {
                    InfraError::Invalid(format!(
                        "unusable executable or unreachable shim target: {}",
                        path.display()
                    ))
                })?;
                let path = fs::canonicalize(resolved)?;
                match fs::canonicalize(self.paths.plugins_dir()) {
                    Ok(managed) if selected.starts_with(&managed) || path.starts_with(&managed) => {
                        return Err(InfraError::Invalid(
                            "custom executable is inside managed plugins".into(),
                        ))
                    }
                    Err(err) if err.kind() != std::io::ErrorKind::NotFound => {
                        return Err(err.into())
                    }
                    _ => {}
                }
                strip_verbatim_prefix(path)
            }
            RuntimeSourceKind::Managed => {
                if let Some(managed) = self.resolve_managed(kind) {
                    managed
                } else if let Some(fallback) = self.resolve_system(kind) {
                    fallback
                } else {
                    return Err(InfraError::Invalid(kind.missing_message().into()));
                }
            }
            RuntimeSourceKind::Auto => {
                if let Some(found) = self.resolve_system(kind) {
                    found
                } else if let Some(managed) = self.resolve_managed(kind) {
                    managed
                } else {
                    return Err(InfraError::Invalid(kind.missing_message().into()));
                }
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

    fn resolve_managed(&self, kind: Executable) -> Option<PathBuf> {
        let path = match kind {
            Executable::Python => self.plugins.executable(PluginKind::Python).ok(),
            Executable::Powershell => self.plugins.executable(PluginKind::Powershell).ok(),
            Executable::Scrcpy => self.plugins.executable(PluginKind::Android).ok(),
            Executable::Adb => self
                .plugins
                .executable(PluginKind::Android)
                .ok()
                .map(|p| p.with_file_name(native_name("adb"))),
            Executable::Bash => None,
        }?;
        path.is_file().then(|| strip_verbatim_prefix(path))
    }

    fn resolve_system(&self, kind: Executable) -> Option<PathBuf> {
        let mut cache = self.system_cache.lock().unwrap_or_else(|e| e.into_inner());
        if let Some((time, path)) = cache.get(&kind) {
            if time.elapsed() < Duration::from_secs(3)
                && path.as_deref().map_or(true, is_usable_executable)
            {
                return path.clone();
            }
        }
        let path = self.scan_system(kind);
        cache.insert(kind, (Instant::now(), path.clone()));
        path
    }

    pub fn clear_cache(&self) {
        self.system_cache
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clear();
    }

    fn scan_system(&self, kind: Executable) -> Option<PathBuf> {
        let mut dirs = self.bundled_dirs(kind);
        dirs.extend(self.search_path.iter().cloned());
        dirs.extend(standard_install_dirs(kind, &self.paths));

        let mut fallback = None;
        for candidate_name in kind.candidates() {
            let file_name = native_name(candidate_name);
            for dir in &dirs {
                let candidate = dir.join(&file_name);
                let Some(resolved) = resolve_usable_shim_target(&candidate) else {
                    continue;
                };
                if kind == Executable::Scrcpy && find_scrcpy_server(&resolved).is_none() {
                    fallback.get_or_insert(resolved);
                    continue;
                }
                return Some(resolved);
            }
        }
        fallback
    }

    fn bundled_dirs(&self, kind: Executable) -> Vec<PathBuf> {
        let mut dirs = Vec::new();
        if matches!(kind, Executable::Adb | Executable::Scrcpy) {
            if let Some(override_dir) = ["FASTCMD_ANDROID_TOOLS_DIR", "POPTOOLS_ANDROID_TOOLS_DIR"]
                .into_iter()
                .find_map(|name| env::var(name).ok().filter(|v| !v.trim().is_empty()))
            {
                if !override_dir.trim().is_empty() {
                    dirs.push(PathBuf::from(override_dir));
                }
            }
            if let Ok(exe) = env::current_exe() {
                if let Some(exe_dir) = exe.parent() {
                    dirs.push(exe_dir.join("runtime").join("scrcpy"));
                    dirs.push(exe_dir.join("resources").join("scrcpy"));
                }
            }
            let runtime_dir = self.paths.runtime_dir();
            if let Ok(entries) = fs::read_dir(&runtime_dir) {
                for entry in entries.flatten() {
                    let path = entry.path();
                    if path.is_dir() {
                        dirs.push(path);
                    }
                }
            }
        } else if kind == Executable::Python {
            dirs.push(self.paths.python_venv_dir().join(if cfg!(windows) {
                "Scripts"
            } else {
                "bin"
            }));
            dirs.push(self.paths.python_runtime_dir());
        }
        dirs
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
            Executable::Python => &[
                "-I",
                "-S",
                "-c",
                "import platform; print(platform.python_implementation(), platform.python_version())",
            ],
            Executable::Powershell => &[
                "-NoLogo",
                "-NoProfile",
                "-NonInteractive",
                "-Command",
                "'PowerShell ' + $PSVersionTable.PSVersion.ToString()",
            ],
            Executable::Adb => &["version"],
            Executable::Scrcpy | Executable::Bash => &["--version"],
        };
        if kind == Executable::Scrcpy && find_scrcpy_server(&path).is_none() {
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
        let allow_windows_powershell = kind == Executable::Powershell
            && config.powershell.provider != RuntimeSourceKind::Custom
            && is_windows_powershell(&path);
        parse_version(
            kind,
            &String::from_utf8_lossy(&output),
            allow_windows_powershell,
        )
    }
}

fn is_windows_powershell(path: &Path) -> bool {
    path.file_stem()
        .and_then(|stem| stem.to_str())
        .is_some_and(|stem| stem.eq_ignore_ascii_case("powershell"))
}

fn is_usable_executable(path: &Path) -> bool {
    if !path.is_file() {
        return false;
    }
    #[cfg(windows)]
    {
        // Windows Store App Execution Aliases in WindowsApps are 0-byte reparse stubs
        // that open Microsoft Store instead of running Python.
        let lower = path.to_string_lossy().to_ascii_lowercase();
        if lower.contains(r"\microsoft\windowsapps\")
            && fs::metadata(path).is_ok_and(|meta| meta.len() == 0)
        {
            return false;
        }
    }
    true
}

fn standard_install_dirs(kind: Executable, _paths: &AppPaths) -> Vec<PathBuf> {
    let mut dirs = Vec::new();
    #[cfg(windows)]
    {
        let user_profile = env::var_os("USERPROFILE").map(PathBuf::from);
        let local_app_data = env::var_os("LOCALAPPDATA").map(PathBuf::from);
        let program_files = env::var_os("ProgramFiles").map(PathBuf::from);
        let program_files_x86 = env::var_os("ProgramFiles(x86)").map(PathBuf::from);
        let system_root = env::var_os("SystemRoot")
            .map(PathBuf::from)
            .unwrap_or_else(|| PathBuf::from(r"C:\Windows"));

        match kind {
            Executable::Powershell => {
                if let Some(pf) = &program_files {
                    dirs.push(pf.join("PowerShell").join("7"));
                    dirs.push(pf.join("PowerShell").join("7-preview"));
                }
                if let Some(pf86) = &program_files_x86 {
                    dirs.push(pf86.join("PowerShell").join("7"));
                }
                if let Some(local) = &local_app_data {
                    dirs.push(local.join("Microsoft").join("PowerShell"));
                }
                if let Some(home) = &user_profile {
                    dirs.push(home.join("scoop").join("apps").join("pwsh").join("current"));
                    dirs.push(home.join("scoop").join("shims"));
                }
                dirs.push(
                    system_root
                        .join("System32")
                        .join("WindowsPowerShell")
                        .join("v1.0"),
                );
            }
            Executable::Adb => {
                for env_key in ["ANDROID_HOME", "ANDROID_SDK_ROOT"] {
                    if let Some(sdk) = env::var_os(env_key) {
                        dirs.push(PathBuf::from(sdk).join("platform-tools"));
                    }
                }
                if let Some(local) = &local_app_data {
                    dirs.push(local.join("Android").join("Sdk").join("platform-tools"));
                }
                if let Some(home) = &user_profile {
                    let scoop = home.join("scoop");
                    dirs.push(
                        scoop
                            .join("apps")
                            .join("adb")
                            .join("current")
                            .join("platform-tools"),
                    );
                    dirs.push(scoop.join("apps").join("scrcpy").join("current"));
                    dirs.push(scoop.join("shims"));
                }
                if let Some(pf) = &program_files {
                    dirs.push(pf.join("Android").join("platform-tools"));
                }
                dirs.push(PathBuf::from(r"C:\platform-tools"));
            }
            Executable::Scrcpy => {
                if let Some(home) = &user_profile {
                    let scoop = home.join("scoop");
                    dirs.push(scoop.join("apps").join("scrcpy").join("current"));
                    dirs.push(scoop.join("shims"));
                }
                if let Some(pf) = &program_files {
                    dirs.push(pf.join("scrcpy"));
                }
                if let Some(local) = &local_app_data {
                    dirs.push(local.join("Programs").join("scrcpy"));
                }
            }
            Executable::Python => {
                if let Some(home) = &user_profile {
                    let scoop = home.join("scoop");
                    dirs.push(scoop.join("apps").join("python").join("current"));
                    dirs.push(scoop.join("shims"));
                }
                for ver in ["Python314", "Python313", "Python312", "Python311"] {
                    if let Some(local) = &local_app_data {
                        dirs.push(local.join("Programs").join("Python").join(ver));
                    }
                    if let Some(pf) = &program_files {
                        dirs.push(pf.join(ver));
                    }
                }
            }
            Executable::Bash => {
                if let Some(pf) = &program_files {
                    dirs.push(pf.join("Git").join("bin"));
                    dirs.push(pf.join("Git").join("usr").join("bin"));
                }
                if let Some(pf86) = &program_files_x86 {
                    dirs.push(pf86.join("Git").join("bin"));
                    dirs.push(pf86.join("Git").join("usr").join("bin"));
                }
                if let Some(local) = &local_app_data {
                    dirs.push(local.join("Programs").join("Git").join("bin"));
                    dirs.push(local.join("Programs").join("Git").join("usr").join("bin"));
                }
                if let Some(home) = &user_profile {
                    let git = home.join("scoop").join("apps").join("git").join("current");
                    dirs.push(git.join("bin"));
                    dirs.push(git.join("usr").join("bin"));
                }
            }
        }
    }
    #[cfg(not(windows))]
    {
        let _ = kind;
    }
    dirs
}

fn native_name(name: &str) -> String {
    format!("{name}{}", env::consts::EXE_SUFFIX)
}

fn parse_version(
    kind: Executable,
    output: &str,
    allow_windows_powershell: bool,
) -> Result<String, InfraError> {
    let (marker, minimum) = match kind {
        Executable::Python => ("CPython ", (3, 11)),
        Executable::Powershell => (
            "PowerShell ",
            if allow_windows_powershell {
                (5, 1)
            } else {
                (7, 0)
            },
        ),
        Executable::Adb => ("Android Debug Bridge version ", (1, 0)),
        Executable::Scrcpy => ("scrcpy ", (1, 0)),
        Executable::Bash => ("GNU bash, version ", (1, 0)),
    };
    let version = output
        .lines()
        .find_map(|line| {
            line.trim_start_matches('\u{feff}')
                .trim()
                .strip_prefix(marker)
        })
        .unwrap_or("")
        .split(|c: char| !(c.is_ascii_digit() || c == '.'))
        .next()
        .unwrap_or("")
        .trim_end_matches('.');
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

#[cfg(test)]
mod tests {
    use super::*;

    #[cfg(windows)]
    #[test]
    fn system_cache_rechecks_deleted_executables() -> Result<(), InfraError> {
        let temp = tempfile::tempdir()?;
        let mut runtime = RuntimeEnvironment::new(
            AppPaths::new(temp.path()),
            fastcmd_platform::create_platform_integration().process_terminator(),
        );
        let first = temp.path().join("first");
        fs::create_dir(&first)?;
        runtime.search_path = vec![first.clone(), temp.path().to_owned()];
        let preferred = first.join(native_name("pwsh"));
        let fallback = temp.path().join(native_name("pwsh"));
        fs::write(&fallback, "fixture")?;
        let resolve = || runtime.resolve_system(Executable::Powershell);
        assert_eq!(resolve(), Some(fallback.clone()));
        fs::write(&preferred, "fixture")?;
        assert_eq!(resolve(), Some(fallback.clone()));
        runtime.clear_cache();
        assert_eq!(resolve(), Some(preferred.clone()));
        fs::remove_file(preferred)?;
        assert_eq!(resolve(), Some(fallback));
        Ok(())
    }

    #[test]
    fn resolves_valid_shim_target() -> Result<(), InfraError> {
        let temp = tempfile::tempdir()?;
        let wrapper = temp.path().join("pwsh.exe");
        let target = temp.path().join("PowerShell 7.exe");
        fs::write(&wrapper, [])?;
        fs::write(&target, [])?;
        fs::write(
            wrapper.with_extension("shim"),
            format!("\u{feff}Path = \"{}\"\n", target.display()),
        )?;
        assert_eq!(resolve_usable_shim_target(&wrapper), Some(target.clone()));
        assert_eq!(resolve_shim_target(&wrapper), target);
        Ok(())
    }

    #[cfg(windows)]
    #[test]
    fn skips_broken_shim_and_uses_later_system_candidate() -> Result<(), InfraError> {
        let temp = tempfile::tempdir()?;
        let shims = temp.path().join("shims");
        let later = temp.path().join("later");
        fs::create_dir_all(&shims)?;
        fs::create_dir_all(&later)?;
        let wrapper = shims.join("pwsh.exe");
        let target = later.join("pwsh.exe");
        fs::write(&wrapper, [])?;
        fs::write(&target, [])?;
        fs::write(
            wrapper.with_extension("shim"),
            format!("path = \"{}\"\n", temp.path().join("missing.exe").display()),
        )?;
        assert_eq!(resolve_usable_shim_target(&wrapper), None);
        assert_eq!(resolve_shim_target(&wrapper), wrapper);

        let paths = AppPaths::new(temp.path().join("data"));
        let terminator = fastcmd_platform::create_platform_integration().process_terminator();
        let mut runtime = RuntimeEnvironment::new(paths, terminator);
        runtime.search_path = vec![shims, later];
        assert_eq!(runtime.resolve_system(Executable::Powershell), Some(target));

        let mut config = AppConfigSchema::default();
        config.powershell.provider = RuntimeSourceKind::Custom;
        config.powershell.custom_executable = Some(wrapper.to_string_lossy().into_owned());
        assert!(matches!(
            runtime.resolve(Executable::Powershell, &config),
            Err(InfraError::Invalid(message)) if message.contains("unreachable shim target")
        ));
        Ok(())
    }

    #[test]
    fn parses_version_with_bom_and_leading_output() -> Result<(), InfraError> {
        for output in [
            "\u{feff}PowerShell 7.4.6",
            "startup warning\n\u{feff}PowerShell 7.4.6\n",
            "\u{feff}startup warning\n PowerShell 7.4.6\n",
        ] {
            assert_eq!(
                parse_version(Executable::Powershell, output, false)?,
                "7.4.6"
            );
        }
        Ok(())
    }

    #[test]
    fn parses_powershell_versions_with_windows_fallback() -> Result<(), InfraError> {
        assert_eq!(
            parse_version(Executable::Powershell, "PowerShell 7.4.6", false)?,
            "7.4.6"
        );
        assert!(parse_version(Executable::Powershell, "PowerShell 5.1.22621.4391", false).is_err());
        assert_eq!(
            parse_version(Executable::Powershell, "PowerShell 5.1.22621.4391", true)?,
            "5.1.22621.4391"
        );
        Ok(())
    }

    #[test]
    fn strips_windows_verbatim_prefix() {
        #[cfg(windows)]
        {
            assert_eq!(
                strip_verbatim_prefix(PathBuf::from(r"\\?\C:\Users\demo\video.mp4")),
                PathBuf::from(r"C:\Users\demo\video.mp4")
            );
            assert_eq!(
                strip_verbatim_prefix(PathBuf::from(r"\\?\UNC\server\share\video.mp4")),
                PathBuf::from(r"\\server\share\video.mp4")
            );
        }
        assert_eq!(
            strip_verbatim_prefix(PathBuf::from("plain/path.mp4")),
            PathBuf::from("plain/path.mp4")
        );
    }
}
