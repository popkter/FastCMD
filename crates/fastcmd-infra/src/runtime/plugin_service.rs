use std::{
    collections::HashSet,
    ffi::OsStr,
    fs::{self, File},
    io,
    path::{Path, PathBuf},
    process::{Command, ExitStatus, Stdio},
    sync::atomic::{AtomicBool, Ordering},
    time::Duration,
};

use fastcmd_domain::{AppPaths, HashAlgorithm, PluginInstallRecord, PluginKind, PluginPackage};
use serde::Deserialize;
use tempfile::Builder;
use tokio::io::AsyncWriteExt;

use super::{
    archive_installer::{check_cancel, ArchiveInstaller},
    links::link_within_tree,
    python_doctor::run_lines_with_status,
};
use crate::{storage::atomic_json::AtomicJsonFile, InfraError};

const KINDS: [PluginKind; 4] = [
    PluginKind::Python,
    PluginKind::Android,
    PluginKind::Powershell,
    PluginKind::Ffmpeg,
];
const INSTALL_PREFIX: &str = ".install-";

fn name(kind: PluginKind) -> &'static str {
    match kind {
        PluginKind::Python => "python",
        PluginKind::Android => "android",
        PluginKind::Powershell => "powershell",
        PluginKind::Ffmpeg => "ffmpeg",
    }
}

fn executable_names(kind: PluginKind) -> &'static [&'static str] {
    match (kind, cfg!(windows)) {
        (PluginKind::Python, true) => &["python.exe"],
        (PluginKind::Python, false) => &["bin/python3", "bin/python", "python3"],
        (PluginKind::Powershell, true) => &["pwsh.exe"],
        (PluginKind::Powershell, false) => &["pwsh"],
        (PluginKind::Android, true) => &["scrcpy.exe"],
        (PluginKind::Android, false) => &["scrcpy"],
        (PluginKind::Ffmpeg, true) => &["bin/ffmpeg.exe"],
        (PluginKind::Ffmpeg, false) => &["bin/ffmpeg"],
    }
}

fn executable_in(runtime: &Path, kind: PluginKind) -> Result<PathBuf, InfraError> {
    let executable = executable_names(kind)
        .iter()
        .map(|n| runtime.join(n))
        .find(|p| p.is_file())
        .ok_or_else(|| InfraError::Invalid(format!("missing {} executable", name(kind))))?;
    let root = runtime.canonicalize()?;
    let mut required = vec![executable.clone()];
    if kind == PluginKind::Android {
        required.extend([
            runtime.join(if cfg!(windows) { "adb.exe" } else { "adb" }),
            runtime.join("scrcpy-server"),
        ]);
    } else if kind == PluginKind::Ffmpeg {
        required.extend([
            runtime.join(if cfg!(windows) {
                "bin/ffprobe.exe"
            } else {
                "bin/ffprobe"
            }),
            runtime.join("LICENSE"),
            runtime.join("README.txt"),
        ]);
    }
    for path in required {
        if !path.is_file() || !path.canonicalize()?.starts_with(&root) {
            return Err(InfraError::Invalid(format!(
                "missing or external plugin file {}",
                path.display()
            )));
        }
    }
    Ok(executable)
}

fn plain_directory(path: &Path) -> Result<(), InfraError> {
    let metadata = fs::symlink_metadata(path)?;
    #[cfg(windows)]
    let redirected = {
        use std::os::windows::fs::MetadataExt;
        const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x400;
        metadata.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0
    };
    #[cfg(not(windows))]
    let redirected = metadata.is_symlink();
    if !metadata.is_dir() || redirected {
        return Err(InfraError::Invalid(format!(
            "unexpected plugin directory {}",
            path.display()
        )));
    }
    Ok(())
}

pub struct PluginService {
    paths: AppPaths,
}

/// Shared cross-process lease. Plugin replacement, repair and removal cannot
/// acquire their exclusive operation lock while a consumer holds this value.
pub struct PluginUsageLease {
    _lock: File,
}

impl PluginService {
    pub fn new(paths: AppPaths) -> Self {
        Self { paths }
    }

    fn root(&self, kind: PluginKind) -> PathBuf {
        self.paths.plugins_dir().join(name(kind))
    }

    fn operation_lock(&self, kind: PluginKind) -> Result<(PathBuf, File), InfraError> {
        let plugins = self.paths.plugins_dir();
        fs::create_dir_all(&plugins)?;
        plain_directory(&plugins)?;
        let root = self.root(kind);
        fs::create_dir_all(&root)?;
        plain_directory(&root)?;
        let lock = File::options()
            .read(true)
            .write(true)
            .create(true)
            .truncate(false)
            .open(root.join(".operation.lock"))?;
        Ok((root, lock))
    }

    pub fn usage_lease(&self, kind: PluginKind) -> Result<PluginUsageLease, InfraError> {
        let (_, lock) = self.operation_lock(kind)?;
        if let Err(error) = fs2::FileExt::try_lock_shared(&lock) {
            return Err(lock_error(kind, error));
        }
        Ok(PluginUsageLease { _lock: lock })
    }

    fn lock(&self, kind: PluginKind) -> Result<LockedPlugin, InfraError> {
        let (root, lock) = self.operation_lock(kind)?;
        if let Err(e) = fs2::FileExt::try_lock_exclusive(&lock) {
            return Err(lock_error(kind, e));
        }
        Ok(LockedPlugin {
            root,
            kind,
            _lock: lock,
        })
    }

    pub fn record(&self, kind: PluginKind) -> Result<Option<PluginInstallRecord>, InfraError> {
        read_record(&self.root(kind))
    }

    pub fn executable(&self, kind: PluginKind) -> Result<PathBuf, InfraError> {
        let record = self
            .record(kind)?
            .ok_or_else(|| InfraError::Invalid(format!("{} is not installed", name(kind))))?;
        if kind == PluginKind::Ffmpeg && !record.removed && record.package.is_none() {
            return Err(InfraError::Invalid(
                "FFmpeg installation record is missing package metadata".into(),
            ));
        }
        let directory = record
            .directory
            .ok_or_else(|| InfraError::Invalid(format!("{} is not installed", name(kind))))?;
        let root = self.root(kind);
        plain_directory(&self.paths.plugins_dir())?;
        plain_directory(&root)?;
        let install = root.join(directory);
        plain_directory(&install)?;
        let runtime = install.join("runtime");
        plain_directory(&runtime)?;
        let base = executable_in(&runtime, kind)?;
        if kind == PluginKind::Python {
            let environment = install.join("env");
            if environment.try_exists()? {
                return python_environment_executable(&environment);
            }
        }
        Ok(base)
    }

    /// Install a local package using the digest supplied by its manifest.
    pub fn install(
        &self,
        kind: PluginKind,
        package: &PluginPackage,
        archive: &Path,
    ) -> Result<PluginInstallRecord, InfraError> {
        self.install_cancelable(kind, package, archive, &AtomicBool::new(false))
    }

    pub fn install_cancelable(
        &self,
        kind: PluginKind,
        package: &PluginPackage,
        archive: &Path,
        cancel: &AtomicBool,
    ) -> Result<PluginInstallRecord, InfraError> {
        self.lock(kind)?.install_archive(package, archive, cancel)
    }

    pub fn discover_latest_package(&self, kind: PluginKind) -> Result<PluginPackage, InfraError> {
        if kind == PluginKind::Ffmpeg {
            return supported_ffmpeg_package();
        }
        sync_http(async move {
            let client = reqwest::Client::builder()
                .https_only(true)
                .connect_timeout(Duration::from_secs(15))
                .timeout(Duration::from_secs(30))
                .user_agent(concat!("FastCmd/", env!("CARGO_PKG_VERSION")))
                .build()?;
            if kind == PluginKind::Python {
                let base = "https://api.nuget.org/v3-flatcontainer/python";
                let index: serde_json::Value = client
                    .get(format!("{base}/index.json"))
                    .send()
                    .await?
                    .error_for_status()?
                    .json()
                    .await?;
                let version = python_version(&index)?;
                let registration: serde_json::Value = client
                    .get(format!(
                        "https://api.nuget.org/v3/registration5-semver1/python/{version}.json"
                    ))
                    .send()
                    .await?
                    .error_for_status()?
                    .json()
                    .await?;
                let catalog_url = registration["catalogEntry"]
                    .as_str()
                    .ok_or_else(|| InfraError::Invalid("missing Python package catalog".into()))?;
                let catalog: serde_json::Value = client
                    .get(catalog_url)
                    .send()
                    .await?
                    .error_for_status()?
                    .json()
                    .await?;
                if !catalog["packageHashAlgorithm"]
                    .as_str()
                    .is_some_and(|s| s.eq_ignore_ascii_case("SHA512"))
                {
                    return Err(InfraError::Invalid(
                        "Python 官方包缺少 SHA512 校验信息".into(),
                    ));
                }
                let digest = decode_sha512(catalog["packageHash"].as_str().unwrap_or_default())?;
                return Ok(PluginPackage {
                    url: format!("{base}/{version}/python.{version}.nupkg"),
                    version,
                    digest,
                    algorithm: HashAlgorithm::Sha512,
                    inner: "tools".into(),
                });
            }
            let repo = if kind == PluginKind::Android {
                "Genymobile/scrcpy"
            } else {
                "PowerShell/PowerShell"
            };
            let release: serde_json::Value = client
                .get(format!(
                    "https://api.github.com/repos/{repo}/releases/latest"
                ))
                .send()
                .await?
                .error_for_status()?
                .json()
                .await?;
            let (mut package, filename, checksum_url) = github_package(kind, &release)?;
            if package.digest.is_empty() {
                let url = checksum_url
                    .ok_or_else(|| InfraError::Invalid("官方发行包缺少校验信息".into()))?;
                let contents = client
                    .get(url)
                    .send()
                    .await?
                    .error_for_status()?
                    .text()
                    .await?;
                package.digest = checksum_for(&contents, &filename)?;
            }
            package.validate()?;
            Ok(package)
        })
    }

    pub fn download_and_install(
        &self,
        kind: PluginKind,
        package: &PluginPackage,
        cancel: &AtomicBool,
        on_status: impl FnMut(&str) + Send,
    ) -> Result<PluginInstallRecord, InfraError> {
        sync_http(self.install_from_url_cancelable(kind, package, cancel, on_status))
    }

    pub async fn install_from_url(
        &self,
        kind: PluginKind,
        package: &PluginPackage,
    ) -> Result<PluginInstallRecord, InfraError> {
        self.install_from_url_cancelable(kind, package, &AtomicBool::new(false), |_| {})
            .await
    }

    pub async fn install_from_url_cancelable(
        &self,
        kind: PluginKind,
        package: &PluginPackage,
        cancel: &AtomicBool,
        mut on_status: impl FnMut(&str),
    ) -> Result<PluginInstallRecord, InfraError> {
        package.validate()?;
        check_cancel(cancel)?;
        let plugin = self.lock(kind)?;
        let client = http_client()?;
        let download = Builder::new()
            .prefix(INSTALL_PREFIX)
            .tempdir_in(&plugin.root)?;
        let archive = download.path().join("package.part");
        let mut output = tokio::fs::File::create(&archive).await?;
        let mut response = tokio::select! {
            result = client.get(&package.url).send() => result?.error_for_status()?,
            () = wait_for_cancel(cancel) => return Err(InfraError::Invalid("已取消安装".into())),
        };
        let total = response.content_length().unwrap_or(0);
        let mut received = 0u64;
        let mut previous_percent = 0u64;
        loop {
            let chunk = tokio::select! {
                result = response.chunk() => result?,
                () = wait_for_cancel(cancel) => return Err(InfraError::Invalid("已取消安装".into())),
            };
            let Some(chunk) = chunk else { break };
            check_cancel(cancel)?;
            output.write_all(&chunk).await?;
            received = received.saturating_add(chunk.len() as u64);
            if let Some(progress) = received.saturating_mul(65).checked_div(total) {
                let progress = progress.min(65);
                if progress > previous_percent {
                    previous_percent = progress;
                    on_status(&format!("downloading:{progress}"));
                }
            }
        }
        output.flush().await?;
        drop(output);
        check_cancel(cancel)?;
        on_status("extracting");
        plugin.install_archive(package, &archive, cancel)
    }

    /// Import an unpacked v1 runtime, keeping the original installation intact.
    pub fn migrate(
        &self,
        kind: PluginKind,
        package: &PluginPackage,
        legacy_runtime: &Path,
    ) -> Result<bool, InfraError> {
        if kind == PluginKind::Ffmpeg {
            return Err(InfraError::Invalid(
                "FFmpeg requires a verified plugin archive".into(),
            ));
        }
        let plugin = self.lock(kind)?;
        if read_record(&plugin.root)?.is_some() {
            return Ok(false);
        }
        plugin.publish(package, |runtime| copy_runtime(legacy_runtime, runtime))?;
        Ok(true)
    }

    /// Consume an installer-staged seed (seed/package.json and seed/runtime). A failed
    /// preparation leaves the seed available for the next startup.
    pub fn seed(&self, kind: PluginKind) -> Result<bool, InfraError> {
        self.seed_with_probe(kind, |python, bare| {
            let mut populated = false;
            let status = pip_freeze(
                python,
                &AtomicBool::new(false),
                Duration::from_secs(30),
                |line| populated |= !line.trim().is_empty(),
            )?;
            // A bare NuGet runtime may have no pip module at all.
            if !status.success() && !bare {
                return Err(InfraError::Invalid(format!(
                    "pip freeze exited with {status}"
                )));
            }
            Ok(status.success() && populated)
        })
    }

    fn seed_with_probe(
        &self,
        kind: PluginKind,
        has_dependencies: impl FnOnce(&Path, bool) -> Result<bool, InfraError>,
    ) -> Result<bool, InfraError> {
        #[derive(Deserialize)]
        struct Seed {
            #[serde(flatten)]
            package: PluginPackage,
            #[serde(default)]
            replace_managed: bool,
        }
        let plugin = self.lock(kind)?;
        let seed = plugin.root.join("seed");
        if !seed.try_exists()? {
            return Ok(false);
        }
        plain_directory(&seed)?;
        let previous = read_record(&plugin.root)?;
        if previous.as_ref().is_some_and(|r| r.removed) {
            fs::remove_dir_all(seed)?;
            return Ok(false);
        }
        let seed_data: Seed = serde_json::from_reader(File::open(seed.join("package.json"))?)?;
        let installed = previous.as_ref().and_then(|r| r.package.as_ref());
        let nuget = is_nuget_python_package(kind, &seed_data.package);
        let old_install = previous
            .as_ref()
            .and_then(|r| r.directory.as_deref())
            .filter(|_| nuget)
            .map(|dir| plugin.root.join(dir));
        let old_env_dir = old_install.as_ref().map(|dir| dir.join("env"));
        let old_env_python = old_env_dir
            .as_deref()
            .and_then(|env| python_environment_executable(env).ok());
        let same_version = installed.is_some_and(|p| p.version == seed_data.package.version)
            && self.executable(kind).is_ok()
            && (!nuget || old_env_python.is_some());
        let mut replace = previous.is_none() || (seed_data.replace_managed && !same_version);
        if let Some(install) = old_install.as_deref().filter(|_| replace) {
            // A local module may have no distribution metadata for pip freeze.
            // Inspect both locations even when a damaged launcher cannot be run.
            let populated = if has_unmigrated_packages(install, None)? {
                true
            } else if let Some(python) = &old_env_python {
                has_dependencies(python, false)?
            } else if let Ok(python) = executable_in(&install.join("runtime"), PluginKind::Python) {
                has_dependencies(&python, true)?
            } else {
                false
            };
            if populated {
                // Leave a failed installation and its seed intact for recovery.
                self.executable(kind)?;
                tracing::info!("Keeping managed Python with third-party dependencies, skipping offline seed replacement");
                replace = false;
            }
        }
        if replace {
            plugin.publish(&seed_data.package, |runtime| {
                copy_runtime(&seed.join("runtime"), runtime)?;
                if nuget {
                    plugin.prepare_python_environment(runtime, &AtomicBool::new(false), None)?;
                }
                Ok(())
            })?;
        }
        #[cfg(windows)]
        if let Some(env) = old_env_dir.filter(|_| !replace && old_env_python.is_some()) {
            ensure_python3_launcher(&env)?;
        }
        fs::remove_dir_all(seed)?;
        Ok(replace)
    }

    pub fn recover(&self) -> Result<(), InfraError> {
        for kind in KINDS {
            if self.root(kind).try_exists()? {
                let plugin = match self.lock(kind) {
                    Err(InfraError::Busy(_)) => continue,
                    result => result?,
                };
                let record = match read_record(&plugin.root) {
                    Ok(record) => record,
                    Err(error) => {
                        tracing::warn!(?kind, %error, "quarantining corrupt plugin installation record");
                        let record_path = plugin.root.join("installed.json");
                        match AtomicJsonFile::new(self.paths.backups_dir())
                            .backup(&record_path, "corrupt")
                        {
                            Ok(_) => {
                                if let Err(error) = fs::remove_file(&record_path) {
                                    tracing::warn!(?kind, %error, "could not remove corrupt plugin installation record");
                                }
                            }
                            Err(error) => {
                                tracing::warn!(?kind, %error, "could not back up corrupt plugin installation record");
                            }
                        }
                        // Without a valid record we cannot identify the active
                        // directory. Preserve every runtime during this recovery.
                        continue;
                    }
                };
                let active = record.and_then(|r| r.directory);
                plugin.cleanup(active.as_deref())?;
                #[cfg(windows)]
                if let Some(dir) = active.filter(|_| kind == PluginKind::Python) {
                    let env = plugin.root.join(dir).join("env");
                    if python_environment_executable(&env).is_ok() {
                        if let Err(error) = ensure_python3_launcher(&env) {
                            tracing::warn!(%error, "could not repair the managed python3 launcher");
                        }
                    }
                }
            }
        }
        Ok(())
    }

    pub fn uninstall(&self, kind: PluginKind) -> Result<(), InfraError> {
        let plugin = self.lock(kind)?;
        plugin.mark_previous()?;
        AtomicJsonFile::write_at(
            &plugin.root.join("installed.json"),
            &PluginInstallRecord {
                removed: true,
                ..Default::default()
            },
        )?;
        plugin.cleanup(None)
    }
}

fn lock_error(kind: PluginKind, error: io::Error) -> InfraError {
    if error.kind() == io::ErrorKind::WouldBlock
        || error.raw_os_error() == fs2::lock_contended_error().raw_os_error()
    {
        InfraError::Busy(format!("{} plugin", name(kind)))
    } else {
        error.into()
    }
}

fn supported_ffmpeg_package() -> Result<PluginPackage, InfraError> {
    #[derive(Deserialize)]
    struct Manifest {
        version: String,
        url: String,
        sha256: String,
        inner: String,
    }
    let manifest: Manifest = serde_json::from_str(include_str!(
        "../../../../resources/vendor/ffmpeg-runtime.json"
    ))?;
    let package = PluginPackage {
        version: manifest.version,
        url: manifest.url,
        digest: manifest.sha256,
        algorithm: HashAlgorithm::Sha256,
        inner: manifest.inner,
    };
    package.validate()?;
    Ok(package)
}

fn read_record(root: &Path) -> Result<Option<PluginInstallRecord>, InfraError> {
    let file = match File::open(root.join("installed.json")) {
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
        other => other?,
    };
    Ok(Some(serde_json::from_reader(file)?))
}

struct LockedPlugin {
    root: PathBuf,
    kind: PluginKind,
    _lock: File,
}

impl LockedPlugin {
    fn mark_previous(&self) -> Result<(), InfraError> {
        if let Some(dir) = read_record(&self.root)?.and_then(|r| r.directory) {
            // New installations already have a recoverable directory name.
            if dir.starts_with(INSTALL_PREFIX) {
                return Ok(());
            }
            let previous = self.root.join(dir);
            if previous.try_exists()? {
                plain_directory(&previous)?;
                File::options()
                    .create(true)
                    .truncate(false)
                    .write(true)
                    .open(previous.join(".pending"))?;
            }
        }
        Ok(())
    }

    fn install_archive(
        &self,
        package: &PluginPackage,
        archive: &Path,
        cancel: &AtomicBool,
    ) -> Result<PluginInstallRecord, InfraError> {
        self.publish(package, |runtime| {
            let unpacked = runtime.with_file_name("unpacked");
            let target = if package.inner.is_empty() {
                runtime
            } else {
                &unpacked
            };
            ArchiveInstaller::unpack_plugin(
                archive,
                target,
                package.algorithm,
                &package.digest,
                cancel,
            )?;
            if !package.inner.is_empty() {
                copy_runtime_cancelable(&unpacked.join(&package.inner), runtime, cancel)?;
                fs::remove_dir_all(unpacked)?;
            }
            check_cancel(cancel)?;
            if is_nuget_python_package(self.kind, package) {
                let previous = read_record(&self.root)?
                    .and_then(|r| r.directory)
                    .map(|dir| self.root.join(dir));
                self.prepare_python_environment(runtime, cancel, previous.as_deref())?;
            }
            check_cancel(cancel)
        })
    }

    // NuGet Python is a base interpreter. Keep a venv at its final installation
    // path (Windows launchers embed absolute paths), and migrate the old installation's
    // dependencies before publishing the new record.
    fn prepare_python_environment(
        &self,
        runtime: &Path,
        cancel: &AtomicBool,
        previous_install: Option<&Path>,
    ) -> Result<(), InfraError> {
        use super::python_doctor::run_lines;
        let environment = runtime.with_file_name("env");
        let dependencies = match previous_install {
            Some(install) => migration_requirements(install, cancel)?,
            None => String::new(),
        };
        let base = executable_in(runtime, PluginKind::Python)?;
        run_lines(
            clean_python_command(super::runtime_environment::strip_verbatim_prefix(base))
                .args(["-m", "venv"])
                .arg(super::runtime_environment::strip_verbatim_prefix(
                    environment.clone(),
                )),
            cancel,
            Some(Duration::from_secs(120)),
            |_| {},
        )?;
        let python = python_environment_executable(&environment)?;
        #[cfg(windows)]
        ensure_python3_launcher(&environment)?;
        if !dependencies.trim().is_empty() {
            let requirements = runtime.with_file_name("migrated-requirements.txt");
            fs::write(&requirements, dependencies)?;
            run_lines(
                &mut migration_install_command(&python, &requirements),
                cancel,
                Some(Duration::from_secs(600)),
                |_| {},
            )?;
            fs::remove_file(requirements)?;
        }
        if let Some(install) = previous_install {
            let destination = environment.join("Lib/site-packages");
            if has_unmigrated_packages(install, Some(&destination))? {
                return Err(InfraError::Invalid(
                    "Python 依赖未完整迁移，已保留原安装。请备份本地模块并检查 pip。".into(),
                ));
            }
        }
        run_lines(
            clean_python_command(&python).args(["-m", "pip", "check"]),
            cancel,
            Some(Duration::from_secs(60)),
            |_| {},
        )?;
        run_lines(
            clean_python_command(&python).args(["-c", "import sys, ssl; print(sys.version)"]),
            cancel,
            Some(Duration::from_secs(20)),
            |_| {},
        )
    }

    fn publish(
        &self,
        package: &PluginPackage,
        prepare: impl FnOnce(&Path) -> Result<(), InfraError>,
    ) -> Result<PluginInstallRecord, InfraError> {
        package.validate()?;
        let staging = Builder::new()
            .prefix(INSTALL_PREFIX)
            .tempdir_in(&self.root)?;
        let runtime = staging.path().join("runtime");
        prepare(&runtime)?;
        executable_in(&runtime, self.kind)?;
        let directory = staging
            .path()
            .file_name()
            .and_then(|s| s.to_str())
            .ok_or_else(|| InfraError::Invalid("invalid plugin installation name".into()))?
            .to_owned();
        let record = PluginInstallRecord {
            directory: Some(directory.clone()),
            package: Some(package.clone()),
            removed: false,
        };
        self.mark_previous()?;
        // After this point recovery owns the directory. Even if syncing the
        // record fails after its rename, recovery can inspect the commit point.
        let _ = staging.keep();
        AtomicJsonFile::write_at(&self.root.join("installed.json"), &record)?;
        // The record is now committed. Recovery can retry cleanup of an old
        // runtime that Windows still has open.
        if let Err(error) = self.cleanup(Some(&directory)) {
            tracing::warn!(%error, plugin = name(self.kind), "deferring cleanup of previous plugin installation");
        }
        Ok(record)
    }

    fn cleanup(&self, active: Option<&str>) -> Result<(), InfraError> {
        for entry in fs::read_dir(&self.root)? {
            let entry = entry?;
            if !entry.file_type()?.is_dir() {
                continue;
            }
            let file_name = entry.file_name();
            let Some(name) = file_name.to_str() else {
                continue;
            };
            if name == "seed" {
                continue;
            }
            let path = entry.path();
            plain_directory(&path)?;
            let pending = path.join(".pending");
            if Some(name) == active {
                if pending.is_file() {
                    fs::remove_file(pending)?;
                }
            } else if name.starts_with(INSTALL_PREFIX) || pending.is_file() {
                fs::remove_dir_all(path)?;
            }
        }
        Ok(())
    }
}

fn is_nuget_python_package(kind: PluginKind, package: &PluginPackage) -> bool {
    cfg!(windows)
        && kind == PluginKind::Python
        && (package
            .url
            .starts_with("https://api.nuget.org/v3-flatcontainer/python/")
            || package
                .url
                .starts_with("https://www.nuget.org/api/v2/package/python/"))
}

fn isolated_python_command(program: impl AsRef<OsStr>) -> Command {
    let mut command = Command::new(program);
    // Exclude the working directory and the per-user site, including packages
    // shared with an unrelated system Python of the same version.
    command.arg("-I");
    for key in ["PYTHONHOME", "PYTHONPATH", "VIRTUAL_ENV"] {
        command.env_remove(key);
    }
    command
}

fn clean_python_command(program: impl AsRef<OsStr>) -> Command {
    let mut command = isolated_python_command(program);
    command
        .env_remove("PIP_REQUIRE_HASHES")
        .env_remove("PIP_NO_BINARY");
    command
}

fn migration_install_command(python: &Path, requirements: &Path) -> Command {
    // Unlike the offline bootstrap, this may fetch packages. Inherit the
    // user's pip policies so a rejected install cannot replace the old one.
    let mut command = isolated_python_command(python);
    command
        .args(["-m", "pip", "install", "--no-input", "-r"])
        .arg(requirements);
    command
}

fn is_bootstrap_entry(name: &str) -> bool {
    let bootstrap = |name: &str| matches!(name, "pip" | "setuptools" | "wheel");
    bootstrap(name)
        || matches!(
            name,
            "readme.txt" | "__pycache__" | "_distutils_hack" | "distutils-precedence.pth"
        )
        || name
            .strip_suffix(".dist-info")
            .or_else(|| name.strip_suffix(".egg-info"))
            .and_then(|stem| stem.split_once('-'))
            .is_some_and(|(package, version)| {
                bootstrap(package) && version.as_bytes().first().is_some_and(u8::is_ascii_digit)
            })
}

fn site_entry_name(entry: fs::DirEntry) -> String {
    let name = entry.file_name().to_string_lossy().to_ascii_lowercase();
    // Native wheels can change ABI tags between Python versions.
    if let Some((module, abi)) = name.split_once(".cp") {
        if abi.ends_with(".pyd") && abi.starts_with(|c: char| c.is_ascii_digit()) {
            return format!("{module}.pyd");
        }
    }
    name
}

// Offline replacement cannot migrate anything. For an online upgrade also
// check the resulting top-level modules, since a nonempty freeze can still
// omit a standalone .py file next to conventional installed distributions.
fn has_unmigrated_packages(install: &Path, destination: Option<&Path>) -> io::Result<bool> {
    let mut migrated = HashSet::new();
    if let Some(site) = destination {
        for entry in fs::read_dir(site)? {
            migrated.insert(site_entry_name(entry?));
        }
    }
    for location in ["env/Lib/site-packages", "runtime/Lib/site-packages"] {
        let entries = match fs::read_dir(install.join(location)) {
            Err(error) if error.kind() == io::ErrorKind::NotFound => continue,
            result => result?,
        };
        for entry in entries {
            let name = site_entry_name(entry?);
            if !is_bootstrap_entry(&name) && !migrated.contains(&name) {
                return Ok(true);
            }
        }
    }
    Ok(false)
}

fn migration_python(install: &Path, cancel: &AtomicBool) -> Result<Option<PathBuf>, InfraError> {
    let env = install.join("env");
    if env.try_exists()? {
        return python_environment_executable(&env).map(Some);
    }
    let Ok(python) = executable_in(&install.join("runtime"), PluginKind::Python) else {
        return Ok(None);
    };
    // Missing pip is expected only for a legacy bare runtime. Once pip is
    // available, a failed freeze must abort publication of the replacement.
    let status = run_lines_with_status(
        clean_python_command(&python).args(["-m", "pip", "--version"]),
        cancel,
        Some(Duration::from_secs(30)),
        Stdio::null(),
        |_| {},
    )?;
    Ok(status.success().then_some(python))
}

fn migration_requirements(install: &Path, cancel: &AtomicBool) -> Result<String, InfraError> {
    let mut dependencies = String::new();
    if let Some(old) = migration_python(install, cancel)? {
        let status = pip_freeze(&old, cancel, Duration::from_secs(60), |line| {
            if dependencies.len() <= 1024 * 1024 {
                dependencies.push_str(line);
                dependencies.push('\n');
            }
        })?;
        if !status.success() {
            return Err(InfraError::Invalid(format!(
                "pip freeze exited with {status}"
            )));
        }
        if dependencies.len() > 1024 * 1024 {
            return Err(InfraError::Invalid("Python requirements too large".into()));
        }
    }
    if dependencies.trim().is_empty() && has_unmigrated_packages(install, None)? {
        return Err(InfraError::Invalid(
            "无法导出已有的 Python 依赖，已保留原安装。请先备份本地模块并检查 pip。".into(),
        ));
    }
    Ok(dependencies)
}

fn pip_freeze(
    python: &Path,
    cancel: &AtomicBool,
    timeout: Duration,
    on_line: impl FnMut(&str),
) -> Result<ExitStatus, InfraError> {
    run_lines_with_status(
        clean_python_command(python).args(["-m", "pip", "freeze", "--disable-pip-version-check"]),
        cancel,
        Some(timeout),
        Stdio::null(),
        on_line,
    )
}

#[cfg(windows)]
fn ensure_python3_launcher(environment: &Path) -> io::Result<()> {
    let python = environment.join("Scripts/python.exe");
    let python3 = environment.join("Scripts/python3.exe");
    if python.is_file() && !python3.try_exists()? {
        fs::copy(&python, &python3)?;
    }
    let legacy_cmd = environment.join("Scripts/python3.cmd");
    if legacy_cmd.is_file() && fs::read(&legacy_cmd)? == b"@echo off\r\n\"%~dp0python.exe\" %*\r\n"
    {
        fs::remove_file(legacy_cmd)?;
    }
    Ok(())
}

fn python_environment_executable(environment: &Path) -> Result<PathBuf, InfraError> {
    plain_directory(environment)?;
    let executable = environment.join(if cfg!(windows) {
        "Scripts/python.exe"
    } else {
        "bin/python"
    });
    if executable.is_file()
        && executable
            .canonicalize()?
            .starts_with(environment.canonicalize()?)
    {
        Ok(executable)
    } else {
        Err(InfraError::Invalid(
            "missing Python environment executable".into(),
        ))
    }
}

fn copy_runtime(source: &Path, destination: &Path) -> Result<(), InfraError> {
    copy_runtime_cancelable(source, destination, &AtomicBool::new(false))
}

fn copy_runtime_cancelable(
    source: &Path,
    destination: &Path,
    cancel: &AtomicBool,
) -> Result<(), InfraError> {
    check_cancel(cancel)?;
    plain_directory(source)?;
    let source = source.canonicalize()?;
    fs::create_dir(destination)?;
    let destination = destination.canonicalize()?;
    if destination.starts_with(&source) {
        return Err(InfraError::Invalid(
            "plugin destination is inside its source".into(),
        ));
    }
    let mut directories = vec![(source.clone(), destination)];
    while let Some((from_dir, to_dir)) = directories.pop() {
        for entry in fs::read_dir(&from_dir)? {
            check_cancel(cancel)?;
            let entry = entry?;
            let from = entry.path();
            let to = to_dir.join(entry.file_name());
            let kind = entry.file_type()?;
            if kind.is_symlink() {
                link_within_tree(&source, &from_dir, &from.canonicalize()?, &to)?;
            } else if kind.is_dir() {
                plain_directory(&from)?;
                fs::create_dir(&to)?;
                directories.push((from, to));
            } else if kind.is_file() {
                fs::copy(from, to)?;
            } else {
                return Err(InfraError::Invalid(
                    "unsupported file in plugin runtime".into(),
                ));
            }
        }
    }
    Ok(())
}

pub(crate) async fn wait_for_cancel(cancel: &AtomicBool) {
    while !cancel.load(Ordering::Acquire) {
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
}

fn http_client() -> Result<reqwest::Client, InfraError> {
    Ok(reqwest::Client::builder()
        .https_only(true)
        .connect_timeout(Duration::from_secs(20))
        .read_timeout(Duration::from_secs(60))
        .user_agent(concat!("FastCmd/", env!("CARGO_PKG_VERSION")))
        .build()?)
}

// reqwest's blocking feature is not enabled in the frozen workspace. Run its
// async client on a private runtime without nesting the application's runtime.
pub(crate) fn sync_http<T: Send>(
    future: impl std::future::Future<Output = Result<T, InfraError>> + Send,
) -> Result<T, InfraError> {
    std::thread::scope(|scope| {
        scope
            .spawn(|| {
                tokio::runtime::Builder::new_current_thread()
                    .enable_all()
                    .build()?
                    .block_on(future)
            })
            .join()
            .map_err(|_| io::Error::other("HTTP worker panicked"))?
    })
}

fn python_version(index: &serde_json::Value) -> Result<String, InfraError> {
    index["versions"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|v| semver::Version::parse(v.as_str()?).ok())
        .filter(|v| v.major == 3 && v.pre.is_empty() && v.build.is_empty())
        .max()
        .map(|v| v.to_string())
        .ok_or_else(|| InfraError::Invalid("missing stable Python release".into()))
}

fn decode_sha512(value: &str) -> Result<String, InfraError> {
    const ALPHABET: &str = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let invalid = || InfraError::Invalid("Python 官方包校验信息无效".into());
    if value.len() != 88 || !value.ends_with("==") {
        return Err(invalid());
    }
    let mut bytes = Vec::new();
    let (mut bits, mut accumulator) = (0, 0u32);
    for c in value.trim_end_matches('=').chars() {
        accumulator = (accumulator << 6) | ALPHABET.find(c).ok_or_else(invalid)? as u32;
        bits += 6;
        if bits >= 8 {
            bits -= 8;
            bytes.push((accumulator >> bits) as u8);
        }
    }
    if bytes.len() != 64 || accumulator & ((1 << bits) - 1) != 0 {
        return Err(invalid());
    }
    Ok(hex::encode(bytes))
}

fn github_package(
    kind: PluginKind,
    release: &serde_json::Value,
) -> Result<(PluginPackage, String, Option<String>), InfraError> {
    let invalid = || InfraError::Invalid("官方未提供稳定 Windows x64 发行包".into());
    if release["draft"].as_bool() == Some(true) || release["prerelease"].as_bool() == Some(true) {
        return Err(invalid());
    }
    let version = release["tag_name"]
        .as_str()
        .ok_or_else(invalid)?
        .trim_start_matches('v');
    let inner = if kind == PluginKind::Android {
        format!("scrcpy-win64-v{version}")
    } else {
        String::new()
    };
    let filename = if kind == PluginKind::Android {
        format!("{inner}.zip")
    } else {
        format!("PowerShell-{version}-win-x64.zip")
    };
    let assets = release["assets"].as_array().ok_or_else(invalid)?;
    let asset = assets
        .iter()
        .find(|a| a["name"].as_str() == Some(&filename))
        .ok_or_else(invalid)?;
    let url = asset["browser_download_url"]
        .as_str()
        .filter(|s| s.starts_with("https://"))
        .ok_or_else(invalid)?
        .to_owned();
    let digest = asset["digest"]
        .as_str()
        .unwrap_or_default()
        .trim_start_matches("sha256:");
    let digest = if valid_sha256(digest) {
        digest.to_ascii_lowercase()
    } else {
        String::new()
    };
    let checksum = assets
        .iter()
        .find(|a| matches!(a["name"].as_str(), Some("SHA256SUMS.txt" | "hashes.sha256")))
        .and_then(|a| a["browser_download_url"].as_str())
        .map(str::to_owned);
    Ok((
        PluginPackage {
            version: version.into(),
            url,
            digest,
            algorithm: HashAlgorithm::Sha256,
            inner,
        },
        filename,
        checksum,
    ))
}
fn valid_sha256(s: &str) -> bool {
    s.len() == 64 && s.bytes().all(|b| b.is_ascii_hexdigit())
}
fn checksum_for(contents: &str, filename: &str) -> Result<String, InfraError> {
    contents
        .trim_start_matches('\u{feff}')
        .lines()
        .find_map(|line| {
            let (digest, name) = line.split_once(char::is_whitespace)?;
            (valid_sha256(digest) && name.trim().trim_start_matches('*') == filename)
                .then(|| digest.to_ascii_lowercase())
        })
        .ok_or_else(|| InfraError::Invalid("官方校验清单中找不到发行包".into()))
}

#[cfg(test)]
#[allow(clippy::unwrap_used)]
mod tests {
    use super::*;
    use serde_json::json;
    use sha2::{Digest, Sha256};

    #[cfg(windows)]
    fn python_seed_fixture(
        path: &Path,
        seed_version: &str,
    ) -> Result<(PluginService, PathBuf, PathBuf), InfraError> {
        let service = PluginService::new(AppPaths::new(path));
        let root = service.root(PluginKind::Python);
        let seed = root.join("seed");
        let old = root.join("install-old");
        fs::create_dir_all(old.join("runtime"))?;
        fs::write(old.join("runtime/python.exe"), "fixture")?;
        let mut package = json!({
            "version":"3.13.14", "url":"https://www.nuget.org/api/v2/package/python/3.13.14",
            "digest":"a".repeat(64), "replace_managed":true
        });
        fs::write(
            root.join("installed.json"),
            json!({"directory":"install-old","package":package,"removed":false}).to_string(),
        )?;
        package["version"] = json!(seed_version);
        fs::create_dir_all(seed.join("runtime"))?;
        fs::write(seed.join("package.json"), package.to_string())?;
        Ok((service, old, seed))
    }

    #[cfg(windows)]
    #[test]
    fn same_version_seed_preserves_bare_python_with_user_packages() -> Result<(), InfraError> {
        let temp = tempfile::tempdir()?;
        let (service, old, seed) = python_seed_fixture(temp.path(), "3.13.14")?;
        let requests = old.join("runtime/Lib/site-packages/requests");
        fs::create_dir_all(&requests)?;
        fs::write(requests.join("__init__.py"), "user package")?;
        // The fixture executable cannot run. Static detection must short-circuit the probe.
        assert!(!service.seed(PluginKind::Python)?);
        assert!(!seed.exists());
        assert_eq!(
            service.executable(PluginKind::Python)?,
            old.join("runtime/python.exe")
        );
        assert_eq!(
            fs::read_to_string(requests.join("__init__.py"))?,
            "user package"
        );
        Ok(())
    }

    #[cfg(windows)]
    #[test]
    fn python_seed_keeps_local_modules_even_without_package_metadata() -> Result<(), InfraError> {
        for name in [
            "pipeline.py",
            "wheelhouse",
            "setuptools_scm",
            "pip-tools-1.0.dist-info",
        ] {
            let temp = tempfile::tempdir()?;
            let (service, old, seed) = python_seed_fixture(temp.path(), "3.13.14")?;
            let site = old.join("runtime/Lib/site-packages");
            fs::create_dir_all(&site)?;
            let module = site.join(name);
            if name.ends_with(".py") {
                fs::write(&module, "value = 123")?;
            } else {
                fs::create_dir(&module)?;
            }
            assert!(!service.seed(PluginKind::Python)?);
            assert!(module.exists());
            assert!(!seed.exists());
        }
        Ok(())
    }

    #[cfg(windows)]
    #[test]
    fn damaged_python_cannot_discard_existing_packages() -> Result<(), InfraError> {
        for prefix in ["env", "runtime"] {
            let temp = tempfile::tempdir()?;
            let (service, old, seed) = python_seed_fixture(temp.path(), "3.13.14")?;
            let site = old.join(prefix).join("Lib/site-packages");
            fs::create_dir_all(&site)?;
            let module = site.join("pipeline.py");
            fs::write(&module, "value = 123")?;
            if prefix == "runtime" {
                fs::remove_file(old.join("runtime/python.exe"))?;
            }
            // An attempted publication would fail with an I/O error instead.
            fs::remove_dir(seed.join("runtime"))?;
            assert!(matches!(
                service.seed_with_probe(PluginKind::Python, |_, _| Ok(false)),
                Err(InfraError::Invalid(_))
            ));
            assert!(migration_requirements(&old, &AtomicBool::new(false)).is_err());
            assert_eq!(fs::read_to_string(module)?, "value = 123");
            assert!(seed.exists());
        }
        Ok(())
    }

    #[test]
    fn migrating_a_distribution_is_not_enough_to_replace_local_modules() -> io::Result<()> {
        let temp = tempfile::tempdir()?;
        let old = temp.path().join("runtime/Lib/site-packages");
        let new = temp.path().join("replacement");
        for site in [&old, &new] {
            fs::create_dir_all(site.join("requests"))?;
            fs::create_dir(site.join("requests-2.30.dist-info"))?;
        }
        fs::write(old.join("pipeline.py"), "value = 123")?;
        assert!(has_unmigrated_packages(temp.path(), Some(&new))?);
        fs::copy(old.join("pipeline.py"), new.join("pipeline.py"))?;
        fs::write(old.join("sample.cp313-win_amd64.pyd"), "old")?;
        assert!(has_unmigrated_packages(temp.path(), Some(&new))?);
        fs::write(new.join("sample.cp314-win_amd64.pyd"), "new")?;
        assert!(!has_unmigrated_packages(temp.path(), Some(&new))?);
        Ok(())
    }

    #[test]
    fn only_bootstrap_and_probes_clear_pip_policies() {
        let python = Path::new("python.exe");
        let probe = clean_python_command(python);
        let install = migration_install_command(python, Path::new("requirements.txt"));
        for cmd in [&probe, &install] {
            assert_eq!(cmd.get_args().next(), Some(OsStr::new("-I")));
        }
        for key in ["PIP_REQUIRE_HASHES", "PIP_NO_BINARY"] {
            assert!(probe.get_envs().any(|(k, v)| k == key && v.is_none()));
            assert!(!install.get_envs().any(|(k, _)| k == key));
        }
    }

    #[cfg(windows)]
    #[test]
    fn same_version_seed_repairs_clean_bare_python_without_pip() -> Result<(), InfraError> {
        let temp = tempfile::tempdir()?;
        let (service, old, seed) = python_seed_fixture(temp.path(), "3.13.14")?;
        let site = old.join("runtime/Lib/site-packages");
        fs::create_dir_all(&site)?;
        // whoami rejects "-m" with a nonzero status, as Python does without pip.
        let system = PathBuf::from(
            std::env::var_os("SystemRoot").ok_or_else(|| io::Error::other("missing SystemRoot"))?,
        );
        fs::copy(
            system.join("System32/whoami.exe"),
            old.join("runtime/python.exe"),
        )?;
        assert!(migration_python(&old, &AtomicBool::new(false))?.is_none());
        for populated in [false, true] {
            if populated {
                for name in [
                    "PiP",
                    "pip-26.1.dist-info",
                    "SETUPTOOLS",
                    "setuptools-74.0.0.dist-info",
                    "wheel",
                    "wheel-0.44.0.egg-info",
                    "__pycache__",
                    "_distutils_hack",
                ] {
                    fs::create_dir(site.join(name))?;
                }
                fs::write(site.join("README.txt"), "")?;
                fs::write(site.join("distutils-precedence.pth"), "")?;
            }
            // The empty seed reaches venv preparation but has no base interpreter.
            assert!(matches!(service.seed(PluginKind::Python),
                Err(InfraError::Invalid(message)) if message == "missing python executable"));
            assert!(seed.is_dir());
        }
        assert!(
            !service.seed_with_probe(PluginKind::Python, |python, bare| {
                assert!(bare);
                assert_eq!(python, old.join("runtime/python.exe"));
                Ok(true)
            })?
        );
        assert!(!seed.exists());
        Ok(())
    }

    #[cfg(windows)]
    fn old_venv(old: &Path) -> io::Result<PathBuf> {
        let env = old.join("env");
        fs::create_dir_all(env.join("Scripts"))?;
        fs::write(env.join("Scripts/python.exe"), "fixture")?;
        fs::write(
            env.join("Scripts/python3.cmd"),
            "@echo off\r\n\"%~dp0python.exe\" %*\r\n",
        )?;
        Ok(env)
    }

    #[cfg(windows)]
    #[test]
    fn python_seed_repairs_retained_venv_launchers() -> Result<(), InfraError> {
        for version in ["3.13.14", "3.14.0"] {
            let temp = tempfile::tempdir()?;
            let (service, old, seed) = python_seed_fixture(temp.path(), version)?;
            let env = old_venv(&old)?;
            let mut probed = false;
            assert!(
                !service.seed_with_probe(PluginKind::Python, |python, bare| {
                    assert!(!bare);
                    assert_eq!(python, env.join("Scripts/python.exe"));
                    probed = true;
                    Ok(true)
                })?
            );
            assert_eq!(probed, version == "3.14.0");
            assert!(!seed.exists());
            assert_eq!(
                service.executable(PluginKind::Python)?,
                env.join("Scripts/python.exe")
            );
            assert!(env.join("Scripts/python3.exe").is_file());
            assert!(!env.join("Scripts/python3.cmd").exists());
        }
        Ok(())
    }

    #[cfg(windows)]
    #[test]
    fn recover_repairs_active_python_launcher_without_seed() -> Result<(), InfraError> {
        let temp = tempfile::tempdir()?;
        let (service, old, seed) = python_seed_fixture(temp.path(), "3.13.14")?;
        fs::remove_dir_all(seed)?;
        let env = old_venv(&old)?;
        service.recover()?;
        assert_eq!(fs::read(env.join("Scripts/python3.exe"))?, b"fixture");
        assert!(!env.join("Scripts/python3.cmd").exists());
        Ok(())
    }

    #[cfg(windows)]
    #[test]
    fn python3_launcher_preserves_existing_files_and_removes_only_legacy_shim() -> io::Result<()> {
        let temp = tempfile::tempdir()?;
        let env = old_venv(temp.path())?;
        let launcher = env.join("Scripts/python3.exe");
        let shim = env.join("Scripts/python3.cmd");
        ensure_python3_launcher(&env)?;
        assert_eq!(fs::read(&launcher)?, b"fixture");
        assert!(!shim.exists());
        fs::write(&launcher, "custom launcher")?;
        fs::write(&shim, "custom command")?;
        ensure_python3_launcher(&env)?;
        assert_eq!(fs::read(launcher)?, b"custom launcher");
        assert_eq!(fs::read(shim)?, b"custom command");
        Ok(())
    }

    #[test]
    fn recognizes_nuget_python_packages() {
        for (url, nuget) in [
            ("https://www.nuget.org/api/v2/package/python/3.13.14", true),
            (
                "https://api.nuget.org/v3-flatcontainer/python/3.13.14/python.3.13.14.nupkg",
                true,
            ),
            ("https://example.com/python/", false),
        ] {
            let package: PluginPackage = serde_json::from_value(
                json!({"version":"3.13.14","url":url,"digest":"a".repeat(64)}),
            )
            .unwrap();
            assert_eq!(
                is_nuget_python_package(PluginKind::Python, &package),
                cfg!(windows) && nuget
            );
            assert!(!is_nuget_python_package(PluginKind::Android, &package));
        }
    }

    #[test]
    fn selects_exact_windows_assets() {
        for (kind, filename, inner) in [
            (
                PluginKind::Android,
                "scrcpy-win64-v3.3.4.zip",
                "scrcpy-win64-v3.3.4",
            ),
            (PluginKind::Powershell, "PowerShell-3.3.4-win-x64.zip", ""),
        ] {
            let digest = "a".repeat(64);
            let mut release = json!({"tag_name":"v3.3.4","assets":[{"name":"other.zip","browser_download_url":"https://example.com/wrong"}, {"name":filename,"browser_download_url":"https://example.com/right","digest":format!("sha256:{digest}")}]});
            let (package, _, _) = github_package(kind, &release).unwrap();
            assert_eq!(package.inner, inner);
            assert_eq!(package.digest, digest);
            assert_eq!(package.url, "https://example.com/right");
            release["prerelease"] = json!(true);
            assert!(github_package(kind, &release).is_err());
        }
    }

    #[test]
    fn selects_stable_python_and_checksums() {
        assert_eq!(
            python_version(&json!({"versions":["3.9.10","3.14.1","3.15.0-preview","3.14.2"]}))
                .unwrap(),
            "3.14.2"
        );
        assert_eq!(
            decode_sha512(&format!("{}==", "A".repeat(86))).unwrap(),
            "00".repeat(64)
        );
        assert_eq!(
            checksum_for(&format!("{} *file.zip", "A".repeat(64)), "file.zip").unwrap(),
            "a".repeat(64)
        );
    }

    #[test]
    fn cancelled_install_removes_staging() {
        let temp = tempfile::tempdir().unwrap();
        let paths = AppPaths::new(temp.path());
        let service = PluginService::new(paths);
        let archive = temp.path().join("plugin.zip");
        fs::write(&archive, b"unused").unwrap();
        let package = PluginPackage {
            version: "1.0.0".into(),
            url: "https://example.com/plugin.zip".into(),
            digest: hex::encode(Sha256::digest(b"unused")),
            algorithm: HashAlgorithm::Sha256,
            inner: String::new(),
        };
        let result = service.install_cancelable(
            PluginKind::Python,
            &package,
            &archive,
            &AtomicBool::new(true),
        );
        assert!(result.unwrap_err().to_string().contains("已取消安装"));
        assert!(service.record(PluginKind::Python).unwrap().is_none());
        assert!(fs::read_dir(service.root(PluginKind::Python))
            .unwrap()
            .all(|e| !e
                .unwrap()
                .file_name()
                .to_string_lossy()
                .starts_with(INSTALL_PREFIX)));
    }
}
