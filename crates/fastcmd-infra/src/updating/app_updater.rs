use std::{
    fs,
    io::{Read, Write},
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc,
    },
    time::Duration,
};

use fastcmd_domain::{
    platform_key, AppPaths, ConfigRepository, HashAlgorithm, PendingUpdateRecord,
};
use semver::Version;
use serde::Deserialize;
use tempfile::NamedTempFile;
use tokio::io::AsyncWriteExt;

use crate::{
    runtime::archive_installer::ArchiveInstaller, storage::config_repository::JsonConfigRepository,
    InfraError,
};

const RELEASES_URL: &str =
    "https://api.github.com/repos/popkter/PopToolProject/releases?per_page=100";

#[derive(Debug, Deserialize)]
pub struct GithubRelease {
    pub tag_name: String,
    #[serde(default)]
    pub draft: bool,
    #[serde(default)]
    pub prerelease: bool,
    pub assets: Vec<ReleaseAsset>,
}

#[derive(Debug, Deserialize)]
pub struct ReleaseAsset {
    pub name: String,
    pub browser_download_url: String,
    pub size: u64,
    pub digest: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, Deserialize)]
pub struct UpdateRelease {
    pub version: String,
    pub name: String,
    pub url: String,
    pub size: u64,
    pub sha256: Option<String>,
    pub checksum_url: Option<String>,
}

pub struct AppUpdater {
    client: reqwest::Client,
}

impl AppUpdater {
    pub fn new() -> Result<Self, InfraError> {
        let client = reqwest::Client::builder()
            .https_only(true)
            .user_agent(concat!("FastCmd/", env!("CARGO_PKG_VERSION")))
            .connect_timeout(Duration::from_secs(15))
            .timeout(Duration::from_secs(180))
            .build()?;
        Ok(Self { client })
    }

    pub async fn check(
        &self,
        current: &str,
        include_prereleases: bool,
    ) -> Result<Option<UpdateRelease>, InfraError> {
        let platform = platform_key()?;
        let releases: Vec<GithubRelease> = self
            .client
            .get(RELEASES_URL)
            .send()
            .await?
            .error_for_status()?
            .json()
            .await?;
        let mut selected = Self::select_release(&releases, current, include_prereleases, platform)?;
        if let Some(release) = selected.as_mut() {
            if release.sha256.is_none() {
                if let Some(url) = &release.checksum_url {
                    let mut response = self.client.get(url).send().await?.error_for_status()?;
                    let mut checksum = Vec::new();
                    while let Some(chunk) = response.chunk().await? {
                        if checksum.len() + chunk.len() > 4096 {
                            return Err(InfraError::Invalid("oversized checksum file".into()));
                        }
                        checksum.extend_from_slice(&chunk);
                    }
                    release.sha256 = String::from_utf8_lossy(&checksum)
                        .split_whitespace()
                        .next()
                        .filter(|s| valid_digest(s))
                        .map(str::to_ascii_lowercase);
                }
            }
        }
        Ok(selected)
    }

    pub fn select_release(
        releases: &[GithubRelease],
        current: &str,
        include_prereleases: bool,
        platform: &str,
    ) -> Result<Option<UpdateRelease>, InfraError> {
        let current = parse_version(current)
            .ok_or_else(|| InfraError::Invalid("invalid installed version".into()))?;
        let expected: &[&str] = match platform {
            "windows-x64" => &["FastCmd-windows-x64-Setup.exe", "FastCmd-Setup.exe"],
            "windows-arm64" => &["FastCmd-windows-arm64-Setup.exe"],
            "macos-arm64" => &["FastCmd-macos-arm64.zip"],
            "macos-x64" => &["FastCmd-macos-x64.zip"],
            _ => {
                return Err(InfraError::Invalid(format!(
                    "unsupported update platform {platform}"
                )))
            }
        };
        Ok(releases
            .iter()
            .filter_map(|r| {
                let version = parse_version(&r.tag_name)?;
                if r.draft
                    || (!include_prereleases && (r.prerelease || !version.pre.is_empty()))
                    || version.cmp_precedence(&current).is_le()
                {
                    return None;
                }
                let asset = expected.iter().find_map(|name| {
                    r.assets.iter().find(|a| {
                        a.name.eq_ignore_ascii_case(name)
                            && a.size > 0
                            && a.browser_download_url.starts_with("https://")
                    })
                })?;
                let sidecar = format!("{}.sha256", asset.name);
                let checksum_url = r
                    .assets
                    .iter()
                    .find(|a| {
                        a.name.eq_ignore_ascii_case(&sidecar)
                            && a.browser_download_url.starts_with("https://")
                    })
                    .map(|a| a.browser_download_url.clone());
                Some((
                    version,
                    UpdateRelease {
                        version: r.tag_name.trim().trim_start_matches('v').into(),
                        name: asset.name.clone(),
                        url: asset.browser_download_url.clone(),
                        size: asset.size,
                        sha256: asset
                            .digest
                            .as_deref()
                            .and_then(|s| s.strip_prefix("sha256:"))
                            .filter(|s| valid_digest(s))
                            .map(str::to_ascii_lowercase),
                        checksum_url,
                    },
                ))
            })
            .max_by(|(a, _), (b, _)| a.cmp_precedence(b))
            .map(|(_, r)| r))
    }

    /// Publish a verified download in the updates directory, then atomically record it in config.
    pub async fn stage(
        &self,
        release: &UpdateRelease,
        store: &PendingUpdateStore,
    ) -> Result<PathBuf, InfraError> {
        self.stage_with_progress(release, store, |_, _| {}).await
    }

    pub async fn stage_with_progress(
        &self,
        release: &UpdateRelease,
        store: &PendingUpdateStore,
        progress: impl Fn(u64, u64) + Send + Sync,
    ) -> Result<PathBuf, InfraError> {
        let sha256 = release
            .sha256
            .as_deref()
            .filter(|s| valid_digest(s))
            .ok_or_else(|| InfraError::Invalid("missing update SHA-256".into()))?;
        let record = PendingUpdateRecord {
            version: release.version.clone(),
            file_name: format!("{}-{}", sha256, release.name),
            size: release.size,
            sha256: sha256.into(),
        };
        record.validate()?;
        let dir = store.paths.updates_dir();
        fs::create_dir_all(&dir)?;
        let (file, temporary) = NamedTempFile::new_in(&dir)?.into_parts();
        let mut output = tokio::fs::File::from_std(file);
        let mut response = self
            .client
            .get(&release.url)
            .send()
            .await?
            .error_for_status()?;
        let mut received = 0u64;
        while let Some(chunk) = response.chunk().await? {
            received += chunk.len() as u64;
            if received > record.size {
                return Err(InfraError::Invalid("update exceeds expected size".into()));
            }
            output.write_all(&chunk).await?;
            progress(received, record.size);
        }
        output.flush().await?;
        output.sync_all().await?;
        drop(output);
        if received != record.size {
            return Err(InfraError::Invalid("incomplete update".into()));
        }
        let digest = record.sha256.clone();
        let destination = dir.join(&record.file_name);
        let target = destination.clone();
        tokio::task::spawn_blocking(move || -> Result<(), InfraError> {
            Self::verify(&temporary, &digest)?;
            temporary.persist(target).map_err(|e| e.error)?;
            Ok(())
        })
        .await
        .map_err(std::io::Error::other)??;
        store
            .config
            .update(|c| c.update.pending_update = Some(record))?;
        Ok(destination)
    }

    pub fn download_release(
        &self,
        release: &UpdateRelease,
        dest_dir: &Path,
        cancel_flag: &AtomicBool,
        on_progress: impl FnMut(f64) + Send,
    ) -> Result<PathBuf, InfraError> {
        download_release(release, dest_dir, cancel_flag, on_progress)
    }

    pub fn launch_downloaded_update(
        &self,
        downloaded_path: &Path,
        current_exe: Option<&Path>,
    ) -> Result<(), InfraError> {
        launch_downloaded_update(downloaded_path, current_exe)
    }

    pub fn verify(path: &Path, sha256: &str) -> Result<(), InfraError> {
        ArchiveInstaller::verify(path, HashAlgorithm::Sha256, sha256)
    }
}

fn parse_version(tag: &str) -> Option<Version> {
    Version::parse(tag.trim().trim_start_matches('v')).ok()
}

fn valid_digest(value: &str) -> bool {
    value.len() == 64 && value.bytes().all(|b| b.is_ascii_hexdigit())
}

pub struct PendingUpdateStore {
    paths: AppPaths,
    config: Arc<JsonConfigRepository>,
}

impl PendingUpdateStore {
    pub fn new(paths: AppPaths, config: Arc<JsonConfigRepository>) -> Self {
        Self { paths, config }
    }

    pub fn directory(&self) -> PathBuf {
        self.paths.updates_dir()
    }

    pub fn remember(&self, release: &UpdateRelease, path: &Path) -> Result<(), InfraError> {
        use sha2::{Digest, Sha256};
        let sha256 = match &release.sha256 {
            Some(digest) => digest.to_ascii_lowercase(),
            None => {
                // Persist a local integrity hash even when the publisher supplied
                // no digest, so a deferred install can detect any later changes.
                let mut file = fs::File::open(path)?;
                let mut hash = Sha256::new();
                std::io::copy(&mut file, &mut hash)?;
                hex::encode(hash.finalize())
            }
        };
        let record = PendingUpdateRecord {
            version: release.version.clone(),
            file_name: path
                .file_name()
                .and_then(|s| s.to_str())
                .ok_or_else(|| InfraError::Invalid("invalid update filename".into()))?
                .into(),
            size: fs::metadata(path)?.len(),
            sha256,
        };
        record.validate()?;
        self.config
            .update(|c| c.update.pending_update = Some(record))?;
        Ok(())
    }

    /// Recheck the size, digest, version and location when resuming a previously staged update.
    pub fn ready(&self, current: &str) -> Result<Option<PathBuf>, InfraError> {
        let Some(record) = self.config.load()?.update.pending_update else {
            return Ok(None);
        };
        let current = parse_version(current)
            .ok_or_else(|| InfraError::Invalid("invalid installed version".into()))?;
        let path = self.paths.updates_dir().join(&record.file_name);
        if record.validate().is_ok()
            && parse_version(&record.version).is_some_and(|v| v.cmp_precedence(&current).is_gt())
            && matches!(fs::symlink_metadata(&path), Ok(m) if m.is_file() && m.len() == record.size)
            && AppUpdater::verify(&path, &record.sha256).is_ok()
        {
            return Ok(Some(path));
        }
        self.config.update(|config| {
            if config.update.pending_update.as_ref() == Some(&record) {
                config.update.pending_update = None;
            }
        })?;
        Ok(None)
    }

    pub fn clear(&self) -> Result<(), InfraError> {
        Ok(self.config.update(|c| c.update.pending_update = None)?)
    }
}

pub fn download_release(
    release: &UpdateRelease,
    dest_dir: &Path,
    cancel_flag: &AtomicBool,
    mut on_progress: impl FnMut(f64) + Send,
) -> Result<PathBuf, InfraError> {
    use sha2::{Digest, Sha256};
    if !fastcmd_domain::single_path_segment(&release.name) {
        return Err(InfraError::Invalid("invalid update filename".into()));
    }
    if release.sha256.as_deref().is_some_and(|s| !valid_digest(s)) {
        return Err(InfraError::Invalid("invalid update SHA-256".into()));
    }
    let cancelled = || {
        if cancel_flag.load(Ordering::Acquire) {
            Err(InfraError::Invalid("更新下载已取消".into()))
        } else {
            Ok(())
        }
    };
    cancelled()?;
    fs::create_dir_all(dest_dir)?;
    let destination = dest_dir.join(&release.name);
    let part = dest_dir.join(format!("{}.part", release.name));
    // Own the partial file exclusively: never delete a different worker's file.
    let mut output = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&part)?;
    let result = (|| {
        let mut count = 0u64;
        let mut hash = Sha256::new();
        on_progress(0.0);
        let mut consume = |chunk: &[u8], total: u64| -> Result<(), InfraError> {
            cancelled()?;
            count += chunk.len() as u64;
            if release.size != 0 && count > release.size {
                return Err(InfraError::Invalid("update exceeds expected size".into()));
            }
            output.write_all(chunk)?;
            hash.update(chunk);
            if total != 0 {
                on_progress((count as f64 / total as f64).clamp(0.0, 1.0));
            }
            Ok(())
        };
        let url =
            reqwest::Url::parse(&release.url).map_err(|e| InfraError::Invalid(e.to_string()))?;
        if url.scheme() == "file" {
            let path = url
                .to_file_path()
                .map_err(|_| InfraError::Invalid("invalid local update URL".into()))?;
            let mut input = fs::File::open(path)?;
            let total = input.metadata()?.len();
            let mut buf = [0u8; 64 * 1024];
            loop {
                cancelled()?;
                let n = input.read(&mut buf)?;
                if n == 0 {
                    break;
                }
                consume(&buf[..n], total)?;
            }
        } else {
            crate::runtime::plugin_service::sync_http(async {
                let client = reqwest::Client::builder()
                    .https_only(true)
                    .connect_timeout(Duration::from_secs(15))
                    .timeout(Duration::from_secs(600))
                    .user_agent(concat!("FastCmd/", env!("CARGO_PKG_VERSION")))
                    .build()?;
                let mut response = tokio::select! {
                    result = client.get(url).send() => result?.error_for_status()?,
                    () = crate::runtime::plugin_service::wait_for_cancel(cancel_flag) => return Err(InfraError::Invalid("更新下载已取消".into())),
                };
                let total = response.content_length().unwrap_or(release.size);
                loop {
                    let chunk = tokio::select! {
                        result = response.chunk() => result?,
                        () = crate::runtime::plugin_service::wait_for_cancel(cancel_flag) => return Err(InfraError::Invalid("更新下载已取消".into())),
                    };
                    let Some(chunk) = chunk else { break };
                    consume(&chunk, total)?;
                }
                Ok(())
            })?;
        }
        cancelled()?;
        if release.size != 0 && count != release.size {
            return Err(InfraError::Invalid("incomplete update".into()));
        }
        if let Some(expected) = &release.sha256 {
            if !hex::encode(hash.finalize()).eq_ignore_ascii_case(expected) {
                return Err(InfraError::Invalid("update checksum mismatch".into()));
            }
        }
        output.sync_all()?;
        Ok(())
    })();
    drop(output);
    let result = result.and_then(|()| {
        cancelled()?;
        fs::rename(&part, &destination)?;
        Ok(())
    });
    if result.is_err() {
        let _ = fs::remove_file(&part);
    }
    result?;
    on_progress(1.0);
    Ok(destination)
}

pub fn launch_downloaded_update(
    downloaded_path: &Path,
    current_exe: Option<&Path>,
) -> Result<(), InfraError> {
    let source = downloaded_path.canonicalize()?;
    if !source.is_file() {
        return Err(InfraError::Invalid("missing downloaded update".into()));
    }
    let target = match current_exe {
        Some(path) => path.canonicalize()?,
        None => std::env::current_exe()?,
    };
    #[cfg(windows)]
    {
        use crate::runtime::runtime_environment::strip_verbatim_prefix;
        use std::os::windows::process::CommandExt;
        let source = strip_verbatim_prefix(source);
        let target = strip_verbatim_prefix(target);
        let extension = source
            .extension()
            .and_then(|e| e.to_str())
            .unwrap_or_default()
            .to_ascii_lowercase();
        let staging = if extension == "zip" {
            let temp = tempfile::Builder::new().prefix(".update-").tempdir_in(
                source
                    .parent()
                    .ok_or_else(|| InfraError::Invalid("missing update parent".into()))?,
            )?;
            ArchiveInstaller::extract(&source, &temp.path().join("payload"))?;
            Some(temp)
        } else if matches!(extension.as_str(), "exe" | "msi") {
            None
        } else {
            return Err(InfraError::Invalid("unsupported update installer".into()));
        };
        let system_root = std::env::var_os("SystemRoot")
            .ok_or_else(|| InfraError::Invalid("missing SystemRoot".into()))?;
        let powershell =
            PathBuf::from(system_root).join(r"System32\WindowsPowerShell1.0\powershell.exe");
        // Pass paths as environment values rather than interpolating them into executable code.
        let script = r#"$ErrorActionPreference = 'Stop'
$old = Get-Process -Id ([int]$env:POP_UPDATE_PID) -ErrorAction SilentlyContinue
if ($old) { $old.WaitForExit() }
$source = $env:POP_UPDATE_SOURCE
$target = $env:POP_UPDATE_TARGET
$dir = Split-Path -Parent $target
switch ($env:POP_UPDATE_EXT) {
    'zip' {
        Get-ChildItem -LiteralPath $env:POP_UPDATE_STAGE -Force | ForEach-Object {
            Copy-Item -LiteralPath $_.FullName -Destination $dir -Recurse -Force
        }
        Remove-Item -LiteralPath (Split-Path -Parent $env:POP_UPDATE_STAGE) -Recurse -Force
    }
    'exe' {
        $installer = Start-Process -FilePath $source -ArgumentList @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART',('/DIR="' + $dir + '"')) -Wait -PassThru
        if ($installer.ExitCode -ne 0) { throw 'Installer failed' }
    }
    'msi' {
        $installer = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\msiexec.exe') -ArgumentList @('/i',('"' + $source + '"'),'/norestart') -Wait -PassThru
        if ($installer.ExitCode -ne 0) { throw 'Installer failed' }
    }
}
Start-Process -FilePath $target
"#;
        let mut cmd = std::process::Command::new(powershell);
        cmd.args([
            "-NoLogo",
            "-NoProfile",
            "-NonInteractive",
            "-Command",
            script,
        ])
        .env("POP_UPDATE_PID", std::process::id().to_string())
        .env("POP_UPDATE_SOURCE", &source)
        .env("POP_UPDATE_TARGET", &target)
        .env("POP_UPDATE_EXT", extension)
        .creation_flags(0x00000008 | 0x00000200);
        if let Some(temp) = &staging {
            cmd.env("POP_UPDATE_STAGE", temp.path().join("payload"));
        }
        cmd.spawn()?;
        if let Some(temp) = staging {
            let _ = temp.keep();
        }
        Ok(())
    }
    #[cfg(not(windows))]
    {
        let _ = (source, target);
        Err(InfraError::Invalid(
            "update installer unsupported on this platform".into(),
        ))
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used)]
mod download_tests {
    use super::*;
    use sha2::{Digest, Sha256};
    #[test]
    fn offline_download_validates_and_cancels() {
        let temp = tempfile::tempdir().unwrap();
        let source = temp.path().join("source");
        let data = vec![42; 150_000];
        fs::write(&source, &data).unwrap();
        let mut release = UpdateRelease {
            version: "2.0.0".into(),
            name: "setup.exe".into(),
            url: reqwest::Url::from_file_path(&source).unwrap().to_string(),
            size: data.len() as u64,
            sha256: Some(hex::encode(Sha256::digest(&data))),
            checksum_url: None,
        };
        let dest = temp.path().join("downloads");
        let cancel = AtomicBool::new(false);
        let mut progress = Vec::new();
        let downloaded = download_release(&release, &dest, &cancel, |p| progress.push(p)).unwrap();
        assert_eq!(fs::read(&downloaded).unwrap(), data);
        assert_eq!(progress.first(), Some(&0.0));
        assert_eq!(progress.last(), Some(&1.0));
        assert!(progress.windows(2).all(|pair| pair[0] <= pair[1]));
        fs::remove_file(downloaded).unwrap();
        assert!(download_release(&release, &dest, &cancel, |p| {
            if p > 0.0 {
                cancel.store(true, Ordering::Release);
            }
        })
        .is_err());
        assert!(!dest.join("setup.exe.part").exists());
        assert!(!dest.join("setup.exe").exists());
        cancel.store(false, Ordering::Release);
        release.sha256 = Some("00".repeat(32));
        assert!(download_release(&release, &dest, &cancel, |_| {}).is_err());
        assert!(!dest.join("setup.exe.part").exists());
    }
}
