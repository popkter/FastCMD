use std::{
    fs,
    path::{Path, PathBuf},
    sync::Arc,
    time::Duration,
};

use poptools_domain::{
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

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize)]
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
            .user_agent("PopTools-Workbench-Updater")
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
            "windows-x64" => &["PopTools-windows-x64-Setup.exe", "PopTools-Setup.exe"],
            "windows-arm64" => &["PopTools-windows-arm64-Setup.exe"],
            "macos-arm64" => &["PopTools-macos-arm64.zip"],
            "macos-x64" => &["PopTools-macos-x64.zip"],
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
