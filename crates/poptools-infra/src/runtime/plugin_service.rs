use std::{
    fs::{self, File},
    io,
    path::{Path, PathBuf},
    time::Duration,
};

use poptools_domain::{AppPaths, PluginInstallRecord, PluginKind, PluginPackage};
use serde::Deserialize;
use tempfile::Builder;
use tokio::io::AsyncWriteExt;

use super::{archive_installer::ArchiveInstaller, links::link_within_tree};
use crate::{storage::atomic_json::AtomicJsonFile, InfraError};

const KINDS: [PluginKind; 3] = [
    PluginKind::Python,
    PluginKind::Android,
    PluginKind::Powershell,
];
const INSTALL_PREFIX: &str = ".install-";

fn name(kind: PluginKind) -> &'static str {
    match kind {
        PluginKind::Python => "python",
        PluginKind::Android => "android",
        PluginKind::Powershell => "powershell",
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

impl PluginService {
    pub fn new(paths: AppPaths) -> Self {
        Self { paths }
    }

    fn root(&self, kind: PluginKind) -> PathBuf {
        self.paths.plugins_dir().join(name(kind))
    }

    fn lock(&self, kind: PluginKind) -> Result<LockedPlugin, InfraError> {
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
        if let Err(e) = fs2::FileExt::try_lock_exclusive(&lock) {
            if e.kind() == io::ErrorKind::WouldBlock
                || e.raw_os_error() == fs2::lock_contended_error().raw_os_error()
            {
                return Err(InfraError::Busy(format!("{} plugin", name(kind))));
            }
            return Err(e.into());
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
        let directory = self
            .record(kind)?
            .and_then(|r| r.directory)
            .ok_or_else(|| InfraError::Invalid(format!("{} is not installed", name(kind))))?;
        let root = self.root(kind);
        plain_directory(&self.paths.plugins_dir())?;
        plain_directory(&root)?;
        let install = root.join(directory);
        plain_directory(&install)?;
        let runtime = install.join("runtime");
        plain_directory(&runtime)?;
        executable_in(&runtime, kind)
    }

    /// Install a local package using the digest supplied by its manifest.
    pub fn install(
        &self,
        kind: PluginKind,
        package: &PluginPackage,
        archive: &Path,
    ) -> Result<PluginInstallRecord, InfraError> {
        self.lock(kind)?.install_archive(package, archive)
    }

    pub async fn install_from_url(
        &self,
        kind: PluginKind,
        package: &PluginPackage,
    ) -> Result<PluginInstallRecord, InfraError> {
        package.validate()?;
        let plugin = self.lock(kind)?;
        let client = reqwest::Client::builder()
            .https_only(true)
            .connect_timeout(Duration::from_secs(20))
            .timeout(Duration::from_secs(600))
            .user_agent("PopTools-Plugin-Manager")
            .build()?;
        let download = Builder::new()
            .prefix(INSTALL_PREFIX)
            .tempdir_in(&plugin.root)?;
        let archive = download.path().join("package");
        let mut output = tokio::fs::File::create(&archive).await?;
        let mut response = client.get(&package.url).send().await?.error_for_status()?;
        while let Some(chunk) = response.chunk().await? {
            output.write_all(&chunk).await?;
        }
        output.flush().await?;
        drop(output);
        let package = package.clone();
        tokio::task::spawn_blocking(move || {
            let result = plugin.install_archive(&package, &archive);
            drop(download);
            result
        })
        .await
        .map_err(io::Error::other)?
    }

    /// Import an unpacked v1 runtime, keeping the original installation intact.
    pub fn migrate(
        &self,
        kind: PluginKind,
        package: &PluginPackage,
        legacy_runtime: &Path,
    ) -> Result<bool, InfraError> {
        let plugin = self.lock(kind)?;
        if read_record(&plugin.root)?.is_some() {
            return Ok(false);
        }
        plugin.publish(package, |runtime| copy_runtime(legacy_runtime, runtime))?;
        Ok(true)
    }

    /// Consume a staged v1 seed (seed/package.json and seed/runtime). A failed
    /// preparation leaves the seed available for the next startup.
    pub fn seed(&self, kind: PluginKind) -> Result<bool, InfraError> {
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
        let same_version = installed.is_some_and(|p| p.version == seed_data.package.version)
            && self.executable(kind).is_ok();
        let replace = previous.is_none() || (seed_data.replace_managed && !same_version);
        if replace {
            plugin.publish(&seed_data.package, |runtime| {
                copy_runtime(&seed.join("runtime"), runtime)
            })?;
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
                plugin.cleanup(
                    read_record(&plugin.root)?
                        .and_then(|r| r.directory)
                        .as_deref(),
                )?;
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
    ) -> Result<PluginInstallRecord, InfraError> {
        self.publish(package, |runtime| {
            let unpacked = runtime.with_file_name("unpacked");
            let target = if package.inner.is_empty() {
                runtime
            } else {
                &unpacked
            };
            ArchiveInstaller::unpack_plugin(archive, target, package.algorithm, &package.digest)?;
            if !package.inner.is_empty() {
                copy_runtime(&unpacked.join(&package.inner), runtime)?;
                fs::remove_dir_all(unpacked)?;
            }
            Ok(())
        })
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

fn copy_runtime(source: &Path, destination: &Path) -> Result<(), InfraError> {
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
