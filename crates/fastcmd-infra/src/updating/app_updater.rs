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
    platform_key, AppEdition, AppPaths, ConfigRepository, HashAlgorithm, PendingUpdateRecord,
};
use semver::Version;
use serde::Deserialize;
use tempfile::NamedTempFile;
use tokio::io::AsyncWriteExt;

use crate::{
    runtime::archive_installer::ArchiveInstaller, storage::config_repository::JsonConfigRepository,
    InfraError,
};

pub const GITHUB_REPO: &str = "popkter/FastCMD";
const RELEASES_URL: &str = "https://api.github.com/repos/popkter/FastCMD/releases?per_page=100";
pub const RELEASES_PAGE_URL: &str = "https://github.com/popkter/FastCMD/releases";
pub const OFFICIAL_PROXY_ORIGIN: &str = "https://fastcmd.site";
const OFFICIAL_PROXY_RELEASES_URL: &str = "https://fastcmd.site/api/releases";

#[derive(Debug, Deserialize)]
pub struct GithubRelease {
    pub tag_name: String,
    #[serde(default)]
    pub name: Option<String>,
    #[serde(default)]
    pub body: Option<String>,
    #[serde(default)]
    pub html_url: Option<String>,
    #[serde(default)]
    pub published_at: Option<String>,
    #[serde(default)]
    pub draft: bool,
    #[serde(default)]
    pub prerelease: bool,
    #[serde(default)]
    pub assets: Vec<ReleaseAsset>,
}

#[derive(Debug, Deserialize)]
pub struct ReleaseAsset {
    pub name: String,
    pub browser_download_url: String,
    pub size: u64,
    pub digest: Option<String>,
    #[serde(default)]
    pub state: Option<String>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, serde::Serialize, Deserialize)]
pub struct UpdateRelease {
    pub version: String,
    pub name: String,
    pub url: String,
    pub size: u64,
    pub sha256: Option<String>,
    pub checksum_url: Option<String>,
    #[serde(default)]
    pub tag_name: Option<String>,
    #[serde(default)]
    pub fallback_url: Option<String>,
    #[serde(default)]
    pub fallback_checksum_url: Option<String>,
    #[serde(default)]
    pub release_name: Option<String>,
    #[serde(default)]
    pub notes: Option<String>,
    #[serde(default)]
    pub release_page_url: Option<String>,
    #[serde(default)]
    pub published_at: Option<String>,
    #[serde(default)]
    pub prerelease: bool,
    #[serde(default)]
    pub edition: Option<String>,
}

pub fn detect_app_edition(exe_path: Option<&Path>) -> Option<AppEdition> {
    let content = fs::read(exe_path?.parent()?.join("edition.json")).ok()?;
    let manifest: serde_json::Value = serde_json::from_slice(&content).ok()?;
    AppEdition::parse(manifest.get("edition")?.as_str()?)
}

pub fn detect_current_edition() -> Option<AppEdition> {
    detect_app_edition(std::env::current_exe().ok().as_deref())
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
            .read_timeout(Duration::from_secs(60))
            .build()?;
        Ok(Self { client })
    }

    pub async fn check(
        &self,
        current: &str,
        include_prereleases: bool,
    ) -> Result<Option<UpdateRelease>, InfraError> {
        self.check_for_edition(current, include_prereleases, detect_current_edition())
            .await
    }

    pub async fn check_for_edition(
        &self,
        current: &str,
        include_prereleases: bool,
        edition: Option<AppEdition>,
    ) -> Result<Option<UpdateRelease>, InfraError> {
        let platform = platform_key()?;
        let mut selected = check_with_fetcher(
            current,
            include_prereleases,
            platform,
            edition,
            |url| async move {
                let response = self
                    .client
                    .get(url)
                    .header(reqwest::header::ACCEPT, "application/vnd.github+json")
                    .header("X-GitHub-Api-Version", "2022-11-28")
                    .send()
                    .await?;
                if response.status() != reqwest::StatusCode::OK {
                    return Err(InfraError::Invalid(format!(
                        "更新检查失败（HTTP {}）",
                        response.status()
                    )));
                }
                Ok(response.json().await?)
            },
        )
        .await?;
        if let Some(release) = selected.as_mut() {
            if release.sha256.is_none() {
                let cancel_flag = AtomicBool::new(false);
                let name = release.name.clone();
                release.sha256 = fetch_checksum_with_fallback(release, &cancel_flag, |url| {
                    let client = self.client.clone();
                    let name = name.clone();
                    async move { fetch_checksum(&client, &url, &name).await }
                })
                .await?;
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
        Self::select_release_for_edition(releases, current, include_prereleases, platform, None)
    }

    pub fn select_release_for_edition(
        releases: &[GithubRelease],
        current: &str,
        include_prereleases: bool,
        platform: &str,
        edition: Option<AppEdition>,
    ) -> Result<Option<UpdateRelease>, InfraError> {
        let current = parse_version(current)
            .ok_or_else(|| InfraError::Invalid("invalid installed version".into()))?;
        let expected: &[&str] = match platform {
            "windows-x64" => match edition {
                Some(AppEdition::Bundled | AppEdition::Clean) => &[
                    "FastCmd-windows-x64-Clean-Setup.exe",
                    "FastCmd-windows-x64-Setup.exe",
                    "FastCmd-Setup.exe",
                ],
                Some(AppEdition::Portable) => &["FastCmd-windows-x64-Portable.zip"],
                None => &[
                    "FastCmd-windows-x64-Clean-Setup.exe",
                    "FastCmd-windows-x64-Setup.exe",
                    "FastCmd-windows-x64-Portable.zip",
                    "FastCmd-Setup.exe",
                ],
            },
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
                            && is_https_url(&a.browser_download_url)
                            && asset_uploaded(a)
                    })
                })?;
                let sidecar = format!("{}.sha256", asset.name);
                let checksum_url = r
                    .assets
                    .iter()
                    .find(|a| {
                        a.name.eq_ignore_ascii_case(&sidecar)
                            && is_https_url(&a.browser_download_url)
                            && asset_uploaded(a)
                    })
                    .map(|a| a.browser_download_url.clone());
                let version_text = version.to_string();
                let matched_edition = if platform == "windows-x64" {
                    Some(
                        if asset
                            .name
                            .eq_ignore_ascii_case("FastCmd-windows-x64-Portable.zip")
                        {
                            AppEdition::Portable
                        } else if asset
                            .name
                            .eq_ignore_ascii_case("FastCmd-windows-x64-Clean-Setup.exe")
                        {
                            AppEdition::Clean
                        } else {
                            AppEdition::Bundled
                        },
                    )
                } else {
                    edition
                };
                let tag = r.tag_name.trim();
                let (fallback_url, fallback_checksum_url) =
                    release_fallback_urls(platform, tag, asset);
                Some((
                    version,
                    UpdateRelease {
                        release_name: trimmed_text(r.name.as_deref())
                            .or_else(|| Some(format!("FastCmd {version_text}"))),
                        notes: trimmed_text(r.body.as_deref()),
                        release_page_url: Some(
                            r.html_url
                                .as_deref()
                                .map(str::trim)
                                .filter(|url| is_https_url(url))
                                .map(str::to_owned)
                                .unwrap_or_else(|| {
                                    format!("{RELEASES_PAGE_URL}/tag/{}", r.tag_name.trim())
                                }),
                        ),
                        published_at: r.published_at.clone(),
                        prerelease: r.prerelease,
                        edition: matched_edition.map(|edition| edition.as_str().into()),
                        version: version_text,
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
                        tag_name: Some(tag.to_owned()),
                        fallback_url,
                        fallback_checksum_url,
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

/// Keep a successful GitHub answer (including no update) without consuming proxy quota.
async fn check_with_fetcher<F, Fut>(
    current: &str,
    include_prereleases: bool,
    platform: &str,
    edition: Option<AppEdition>,
    mut fetch: F,
) -> Result<Option<UpdateRelease>, InfraError>
where
    F: FnMut(&'static str) -> Fut,
    Fut: std::future::Future<Output = Result<Vec<GithubRelease>, InfraError>>,
{
    let select = |releases: Vec<GithubRelease>| {
        AppUpdater::select_release_for_edition(
            &releases,
            current,
            include_prereleases,
            platform,
            edition,
        )
    };
    let primary_error = match fetch(RELEASES_URL).await.and_then(select) {
        Ok(selected) => return Ok(selected),
        Err(error) => error,
    };
    tracing::warn!(error = %primary_error, "GitHub 更新检查失败，自动回退官方代理");
    fetch(OFFICIAL_PROXY_RELEASES_URL)
        .await
        .and_then(|releases| normalize_proxy_releases(releases, OFFICIAL_PROXY_ORIGIN))
        .and_then(select)
        .map_err(|fallback_error| InfraError::Invalid(format!(
            "更新检查失败：GitHub 直连：{primary_error}；官方代理：{fallback_error}。请稍后重试或前往 {RELEASES_PAGE_URL}"
        )))
}

fn url_with_segments(origin: &str, segments: &[&str]) -> Option<String> {
    let mut url = reqwest::Url::parse(origin).ok()?;
    url.path_segments_mut().ok()?.clear().extend(segments);
    Some(url.into())
}

fn official_proxy_download_url(origin: &str, tag: &str, key: &str) -> Option<String> {
    url_with_segments(origin, &["downloads", "tag", tag, key])
}

fn same_https_origin(url: &reqwest::Url, origin: &reqwest::Url) -> bool {
    url.scheme() == "https"
        && url.origin() == origin.origin()
        && url.username().is_empty()
        && url.password().is_none()
}

fn release_fallback_urls(
    platform: &str,
    tag: &str,
    asset: &ReleaseAsset,
) -> (Option<String>, Option<String>) {
    if platform != "windows-x64" {
        return (None, None);
    }
    let key = match asset.name.to_ascii_lowercase().as_str() {
        "fastcmd-windows-x64-setup.exe" => "bundled",
        "fastcmd-windows-x64-clean-setup.exe" => "clean",
        "fastcmd-windows-x64-portable.zip" => "portable",
        _ => return (None, None),
    };
    let Ok(url) = reqwest::Url::parse(&asset.browser_download_url) else {
        return (None, None);
    };
    let Ok(origin) = reqwest::Url::parse(OFFICIAL_PROXY_ORIGIN) else {
        return (None, None);
    };
    if same_https_origin(&url, &origin) {
        let sidecar = format!("{}.sha256", asset.name);
        let download = |name: &str| {
            url_with_segments(
                "https://github.com",
                &["popkter", "FastCMD", "releases", "download", tag, name],
            )
        };
        (download(&asset.name), download(&sidecar))
    } else if url.scheme() == "https"
        && url.host_str() == Some("github.com")
        && url.port().is_none()
        && url.username().is_empty()
        && url.password().is_none()
    {
        (
            official_proxy_download_url(OFFICIAL_PROXY_ORIGIN, tag, key),
            official_proxy_download_url(OFFICIAL_PROXY_ORIGIN, tag, &format!("{key}.sha256")),
        )
    } else {
        (None, None)
    }
}

/// Only tag-pinned downloads on the trusted HTTPS origin may enter OTA selection.
pub fn normalize_proxy_releases(
    mut releases: Vec<GithubRelease>,
    proxy_origin: &str,
) -> Result<Vec<GithubRelease>, InfraError> {
    let origin = reqwest::Url::parse(proxy_origin)
        .map_err(|error| InfraError::Invalid(format!("invalid official proxy origin: {error}")))?;
    if origin.scheme() != "https"
        || origin.host_str().is_none()
        || origin.port().is_some()
        || !origin.username().is_empty()
        || origin.password().is_some()
        || origin.path() != "/"
        || origin.query().is_some()
        || origin.fragment().is_some()
    {
        return Err(InfraError::Invalid("invalid official proxy origin".into()));
    }
    for release in &mut releases {
        release.assets.retain_mut(|asset| {
            let value = &asset.browser_download_url;
            // URL parsing resolves dot segments, so inspect them before parsing.
            let decoded_path = value
                .split(['?', '#'])
                .next()
                .unwrap_or_default()
                .to_ascii_lowercase()
                .replace("%2e", ".")
                .replace("%2f", "/")
                .replace("%5c", "\\");
            if value.chars().any(|c| c.is_control() || c.is_whitespace())
                || decoded_path.contains('\\')
                || decoded_path
                    .split('/')
                    .any(|segment| matches!(segment, "." | ".."))
            {
                return false;
            }
            let url = if value.starts_with("/downloads/tag/") {
                origin.join(value)
            } else {
                reqwest::Url::parse(value)
            };
            let Ok(url) = url else { return false };
            if !same_https_origin(&url, &origin)
                || !url.path().starts_with("/downloads/tag/")
                || url.query().is_some()
                || url.fragment().is_some()
            {
                return false;
            }
            asset.browser_download_url = url.into();
            true
        });
    }
    Ok(releases)
}

fn parse_version(tag: &str) -> Option<Version> {
    Version::parse(tag.trim().trim_start_matches(['v', 'V'])).ok()
}

fn valid_digest(value: &str) -> bool {
    value.len() == 64 && value.bytes().all(|b| b.is_ascii_hexdigit())
}

fn trimmed_text(value: Option<&str>) -> Option<String> {
    value
        .map(str::trim)
        .filter(|value| !value.is_empty())
        .map(str::to_owned)
}

fn is_https_url(value: &str) -> bool {
    reqwest::Url::parse(value).is_ok_and(|url| url.scheme() == "https" && url.host_str().is_some())
}

fn asset_uploaded(asset: &ReleaseAsset) -> bool {
    asset
        .state
        .as_deref()
        .map_or(true, |state| state.eq_ignore_ascii_case("uploaded"))
}

/// Read sha256sum sidecars without accepting a checksum belonging to another asset.
pub fn parse_checksum_sidecar(content: &str, expected_asset_name: &str) -> Option<String> {
    let normalize_name = |name: &str| {
        name.trim()
            .trim_start_matches('*')
            .trim_start_matches("./")
            .to_ascii_lowercase()
    };
    let expected = normalize_name(expected_asset_name);
    let lines: Vec<_> = content
        .lines()
        .map(str::trim)
        .filter(|line| !line.is_empty())
        .collect();
    for line in &lines {
        let (digest, name) = match line.find(char::is_whitespace) {
            Some(index) => (&line[..index], line[index..].trim()),
            None => (*line, ""),
        };
        if valid_digest(digest)
            && ((!name.is_empty() && normalize_name(name) == expected)
                || (name.is_empty() && lines.len() == 1))
        {
            return Some(digest.to_ascii_lowercase());
        }
    }
    None
}

async fn fetch_checksum(
    client: &reqwest::Client,
    url: &str,
    asset_name: &str,
) -> Result<Option<String>, InfraError> {
    if !is_https_url(url) {
        return Err(InfraError::Invalid(
            "update checksum URL must use HTTPS".into(),
        ));
    }
    let mut response = client.get(url).send().await?.error_for_status()?;
    let mut checksum = Vec::new();
    while let Some(chunk) = response.chunk().await? {
        if checksum.len() + chunk.len() > 64 * 1024 {
            return Err(InfraError::Invalid("oversized checksum file".into()));
        }
        checksum.extend_from_slice(&chunk);
    }
    Ok(parse_checksum_sidecar(
        &String::from_utf8_lossy(&checksum),
        asset_name,
    ))
}

#[cfg(test)]
mod source_tests {
    use super::*;
    use serde_json::json;
    use std::{error::Error, future::ready};

    fn release(url: &str) -> Result<Vec<GithubRelease>, InfraError> {
        Ok(serde_json::from_value(json!([{
            "tag_name": " v2.1.0+build.7 ",
            "assets": [{
                "name": "FastCmd-windows-x64-Clean-Setup.exe",
                "browser_download_url": url, "size": 3,
                "digest": format!("sha256:{}", "ab".repeat(32))
            }]
        }]))?)
    }

    #[tokio::test]
    async fn successful_github_check_never_fetches_proxy_even_when_current(
    ) -> Result<(), Box<dyn Error>> {
        for current in ["2.0.0", "2.1.0"] {
            let mut calls = Vec::new();
            let selected = check_with_fetcher(current, false, "windows-x64", Some(AppEdition::Clean), |url| {
                calls.push(url);
                ready(release("https://github.com/popkter/FastCMD/releases/download/v2.1.0%2Bbuild.7/FastCmd-windows-x64-Clean-Setup.exe"))
            }).await?;
            assert_eq!(calls, [RELEASES_URL]);
            if current == "2.1.0" {
                assert!(selected.is_none());
            } else {
                let selected = selected.ok_or("missing update")?;
                assert_eq!(selected.tag_name.as_deref(), Some("v2.1.0+build.7"));
                assert_eq!(
                    selected.fallback_url.as_deref(),
                    Some("https://fastcmd.site/downloads/tag/v2.1.0+build.7/clean")
                );
                assert_eq!(
                    selected.fallback_checksum_url.as_deref(),
                    Some("https://fastcmd.site/downloads/tag/v2.1.0+build.7/clean.sha256")
                );
            }
        }
        Ok(())
    }

    #[tokio::test]
    async fn github_errors_fall_back_to_normalized_proxy_releases() -> Result<(), Box<dyn Error>> {
        for reason in [
            "DNS failure",
            "TLS failure",
            "timeout",
            "HTTP 403",
            "HTTP 429",
            "HTTP 503",
            "invalid JSON",
        ] {
            let mut calls = Vec::new();
            let selected = check_with_fetcher(
                "2.0.0",
                false,
                "windows-x64",
                Some(AppEdition::Clean),
                |url| {
                    calls.push(url);
                    ready(if url == RELEASES_URL {
                        Err(InfraError::Invalid(reason.into()))
                    } else {
                        release("/downloads/tag/v2.1.0%2Bbuild.7/clean")
                    })
                },
            )
            .await?
            .ok_or("missing proxy update")?;
            assert_eq!(calls, [RELEASES_URL, OFFICIAL_PROXY_RELEASES_URL]);
            assert_eq!(
                selected.url,
                "https://fastcmd.site/downloads/tag/v2.1.0%2Bbuild.7/clean"
            );
            assert_eq!(selected.fallback_url.as_deref(), Some("https://github.com/popkter/FastCMD/releases/download/v2.1.0+build.7/FastCmd-windows-x64-Clean-Setup.exe"));
            assert_eq!(selected.fallback_checksum_url.as_deref(), Some("https://github.com/popkter/FastCMD/releases/download/v2.1.0+build.7/FastCmd-windows-x64-Clean-Setup.exe.sha256"));
        }
        Ok(())
    }

    #[tokio::test]
    async fn failed_sources_report_both_reasons_and_release_page() -> Result<(), Box<dyn Error>> {
        let mut calls = Vec::new();
        let result = check_with_fetcher("2.0.0", false, "windows-x64", None, |url| {
            calls.push(url);
            ready(Err(InfraError::Invalid(
                if url == RELEASES_URL {
                    "GitHub HTTP 429"
                } else {
                    "proxy timeout"
                }
                .into(),
            )))
        })
        .await;
        let error = result
            .err()
            .ok_or("both failures unexpectedly succeeded")?
            .to_string();
        for expected in [
            "GitHub HTTP 429",
            "proxy timeout",
            "官方代理",
            RELEASES_PAGE_URL,
        ] {
            assert!(error.contains(expected), "{error}");
        }
        assert_eq!(calls, [RELEASES_URL, OFFICIAL_PROXY_RELEASES_URL]);
        Ok(())
    }

    #[test]
    fn proxy_downloads_stay_on_the_exact_https_origin() -> Result<(), Box<dyn Error>> {
        for allowed in [
            "/downloads/tag/v2.1.0/clean",
            "https://fastcmd.site/downloads/tag/v2.1.0/clean",
        ] {
            let releases = normalize_proxy_releases(release(allowed)?, OFFICIAL_PROXY_ORIGIN)?;
            assert_eq!(
                releases[0].assets[0].browser_download_url,
                "https://fastcmd.site/downloads/tag/v2.1.0/clean"
            );
        }
        for blocked in [
            "https://evil.example/downloads/tag/v2.1.0/clean",
            "https://fastcmd.site.evil.example/downloads/tag/v2.1.0/clean",
            "//evil.example/downloads/tag/v2.1.0/clean",
            "http://fastcmd.site/downloads/tag/v2.1.0/clean",
            "https://fastcmd.site:8443/downloads/tag/v2.1.0/clean",
            "https://user@fastcmd.site/downloads/tag/v2.1.0/clean",
            "/downloads/latest/clean",
            "/downloads/tag/../v2.1.0/clean",
            "/downloads/tag/%2e%2e/v2.1.0/clean",
            "/downloads/tag/v2.1.0%2f..%2fclean",
            "/downloads/tag/v2.1.0%5c..%5cclean",
            "https://fastcmd.site/downloads/tag/a/../../tag/v2.1.0/clean",
            "/downloads/tag/v2.1.0/clean?redirect=https://evil.example",
            "/downloads/tag/v2.1.0/clean#fragment",
            "/downloads/tag/v2.1.0/\nclean",
        ] {
            let releases = normalize_proxy_releases(release(blocked)?, OFFICIAL_PROXY_ORIGIN)?;
            assert!(releases[0].assets.is_empty(), "{blocked}");
        }
        assert!(normalize_proxy_releases(Vec::new(), "http://fastcmd.site").is_err());
        Ok(())
    }

    #[test]
    fn fallback_assets_are_limited_to_supported_editions_and_origins() -> Result<(), Box<dyn Error>>
    {
        for (name, key) in [
            ("FastCmd-windows-x64-Setup.exe", "bundled"),
            ("FastCmd-windows-x64-Clean-Setup.exe", "clean"),
            ("FastCmd-windows-x64-Portable.zip", "portable"),
        ] {
            let asset = ReleaseAsset {
                name: name.into(),
                browser_download_url:
                    "https://github.com/popkter/FastCMD/releases/download/v2.1.0/update".into(),
                size: 3,
                digest: None,
                state: None,
            };
            let (url, checksum) = release_fallback_urls("windows-x64", "v2.1.0", &asset);
            assert_eq!(
                url,
                Some(format!(
                    "{OFFICIAL_PROXY_ORIGIN}/downloads/tag/v2.1.0/{key}"
                ))
            );
            assert_eq!(
                checksum,
                Some(format!(
                    "{OFFICIAL_PROXY_ORIGIN}/downloads/tag/v2.1.0/{key}.sha256"
                ))
            );
            assert_eq!(
                release_fallback_urls("windows-arm64", "v2.1.0", &asset),
                (None, None)
            );
        }
        for origin in [
            "https://evil.example/update",
            "https://fastcmd.site.evil.example/update",
            "https://github.com.evil.example/update",
        ] {
            let releases = release(origin)?;
            let selected = AppUpdater::select_release(&releases, "2.0.0", false, "windows-x64")?
                .ok_or("update")?;
            assert!(selected.fallback_url.is_none());
            assert!(selected.fallback_checksum_url.is_none());
        }
        let encoded = official_proxy_download_url(OFFICIAL_PROXY_ORIGIN, "v2/a ?#%", "clean")
            .ok_or("encoded URL")?;
        assert_eq!(
            encoded,
            "https://fastcmd.site/downloads/tag/v2%2Fa%20%3F%23%25/clean"
        );
        Ok(())
    }
}

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, Deserialize)]
pub struct PendingUpdateInfo {
    pub version: String,
    pub name: String,
    pub path: PathBuf,
    pub size: u64,
    pub sha256: String,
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
        Ok(self.ready_info(current)?.map(|info| info.path))
    }

    pub fn ready_info(&self, current: &str) -> Result<Option<PendingUpdateInfo>, InfraError> {
        let Some(record) = self.config.load()?.update.pending_update else {
            return Ok(None);
        };
        let current = parse_version(current)
            .ok_or_else(|| InfraError::Invalid("invalid installed version".into()))?;
        let path = self.paths.updates_dir().join(&record.file_name);
        let local_directory =
            matches!(fs::symlink_metadata(self.directory()), Ok(meta) if meta.is_dir());
        if record.validate().is_ok()
            && local_directory
            && parse_version(&record.version).is_some_and(|v| v.cmp_precedence(&current).is_gt())
            && matches!(fs::symlink_metadata(&path), Ok(m) if m.is_file() && m.len() == record.size)
            && AppUpdater::verify(&path, &record.sha256).is_ok()
        {
            return Ok(Some(PendingUpdateInfo {
                version: record.version,
                name: record.file_name,
                path,
                size: record.size,
                sha256: record.sha256,
            }));
        }
        let mut cleared = false;
        self.config.update(|config| {
            if config.update.pending_update.as_ref() == Some(&record) {
                config.update.pending_update = None;
                cleared = true;
            }
        })?;
        // Cleanup is limited to a regular file directly inside the updates directory.
        // Never follow a pending filename or symlink outside that directory.
        if cleared
            && local_directory
            && fastcmd_domain::single_path_segment(&record.file_name)
            && matches!(fs::symlink_metadata(&path), Ok(meta) if meta.is_file())
        {
            if let (Ok(directory), Ok(candidate)) =
                (self.directory().canonicalize(), path.canonicalize())
            {
                if candidate.parent() == Some(directory.as_path()) {
                    let _ = fs::remove_file(candidate);
                }
            }
        }
        Ok(None)
    }

    pub fn clear(&self) -> Result<(), InfraError> {
        Ok(self.config.update(|c| c.update.pending_update = None)?)
    }
}

fn check_download_cancelled(cancel_flag: &AtomicBool) -> Result<(), InfraError> {
    if cancel_flag.load(Ordering::Acquire) {
        Err(InfraError::Invalid("更新下载已取消".into()))
    } else {
        Ok(())
    }
}

async fn fetch_checksum_with_fallback<F, Fut>(
    release: &UpdateRelease,
    cancel_flag: &AtomicBool,
    mut fetch: F,
) -> Result<Option<String>, InfraError>
where
    F: FnMut(String) -> Fut,
    Fut: std::future::Future<Output = Result<Option<String>, InfraError>>,
{
    let mut errors = Vec::new();
    let mut previous = None;
    for url in [
        release.checksum_url.as_deref(),
        release.fallback_checksum_url.as_deref(),
    ]
    .into_iter()
    .flatten()
    .filter(|url| is_https_url(url))
    {
        check_download_cancelled(cancel_flag)?;
        if previous == Some(url) {
            continue;
        }
        previous = Some(url);
        let result = tokio::select! {
            result = fetch(url.to_owned()) => result,
            () = crate::runtime::plugin_service::wait_for_cancel(cancel_flag) => return Err(InfraError::Invalid("更新下载已取消".into())),
        };
        check_download_cancelled(cancel_flag)?;
        let error = match result {
            Ok(Some(digest)) if valid_digest(&digest) => {
                return Ok(Some(digest.to_ascii_lowercase()));
            }
            Ok(_) => "未找到与安装包匹配的有效 SHA-256".into(),
            Err(error) => error.to_string(),
        };
        tracing::warn!(url, %error, "更新校验和获取失败，尝试下一个下载源");
        errors.push(format!("{url}: {error}"));
    }
    check_download_cancelled(cancel_flag)?;
    if errors.is_empty() {
        Ok(None)
    } else {
        Err(InfraError::Invalid(format!(
            "无法获取有效的更新 SHA-256 校验和：{}",
            errors.join("；")
        )))
    }
}

fn fallback_download_url(primary: &reqwest::Url, fallback: Option<&str>) -> Option<reqwest::Url> {
    let fallback = reqwest::Url::parse(fallback?).ok()?;
    (fallback != *primary
        && (fallback.scheme() == "https"
            || (primary.scheme() == "file" && fallback.scheme() == "file")))
        .then_some(fallback)
}

fn download_attempt(
    url: &reqwest::Url,
    output: &mut fs::File,
    expected_size: u64,
    expected_sha256: Option<&str>,
    cancel_flag: &AtomicBool,
    on_progress: &mut (impl FnMut(f64) + Send),
) -> Result<(), InfraError> {
    use sha2::{Digest, Sha256};
    if url.scheme() == "https" && expected_sha256.is_none() {
        return Err(InfraError::Invalid(
            "远程更新缺少有效的 SHA-256 校验和，已拒绝下载未校验的安装包".into(),
        ));
    }
    let mut count = 0u64;
    let mut hash = Sha256::new();
    on_progress(0.0);
    check_download_cancelled(cancel_flag)?;
    let mut consume = |chunk: &[u8], total: u64| -> Result<(), InfraError> {
        check_download_cancelled(cancel_flag)?;
        count += chunk.len() as u64;
        if expected_size != 0 && count > expected_size {
            return Err(InfraError::Invalid("update exceeds expected size".into()));
        }
        output.write_all(chunk)?;
        hash.update(chunk);
        if total != 0 {
            on_progress((count as f64 / total as f64).clamp(0.0, 1.0));
        }
        Ok(())
    };
    if url.scheme() == "file" {
        let path = url
            .to_file_path()
            .map_err(|_| InfraError::Invalid("invalid local update URL".into()))?;
        let mut input = fs::File::open(path)?;
        let total = input.metadata()?.len();
        let mut buf = [0u8; 64 * 1024];
        loop {
            check_download_cancelled(cancel_flag)?;
            let n = input.read(&mut buf)?;
            if n == 0 {
                break;
            }
            consume(&buf[..n], total)?;
        }
    } else {
        crate::runtime::plugin_service::sync_http(async {
            let client = AppUpdater::new()?.client;
            let mut response = tokio::select! {
                result = client.get(url.clone()).send() => result?.error_for_status()?,
                () = crate::runtime::plugin_service::wait_for_cancel(cancel_flag) => return Err(InfraError::Invalid("更新下载已取消".into())),
            };
            let total = response.content_length().unwrap_or(expected_size);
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
    check_download_cancelled(cancel_flag)?;
    if expected_size != 0 && count != expected_size {
        return Err(InfraError::Invalid("incomplete update".into()));
    }
    if let Some(expected) = expected_sha256 {
        if !hex::encode(hash.finalize()).eq_ignore_ascii_case(expected) {
            return Err(InfraError::Invalid("update checksum mismatch".into()));
        }
    }
    output.sync_all()?;
    Ok(())
}

pub fn download_release(
    release: &UpdateRelease,
    dest_dir: &Path,
    cancel_flag: &AtomicBool,
    mut on_progress: impl FnMut(f64) + Send,
) -> Result<PathBuf, InfraError> {
    use std::io::Seek;
    if !fastcmd_domain::single_path_segment(&release.name) {
        return Err(InfraError::Invalid("invalid update filename".into()));
    }
    if release.sha256.as_deref().is_some_and(|s| !valid_digest(s)) {
        return Err(InfraError::Invalid("invalid update SHA-256".into()));
    }
    let cancelled = || check_download_cancelled(cancel_flag);
    cancelled()?;
    let url = reqwest::Url::parse(&release.url).map_err(|e| InfraError::Invalid(e.to_string()))?;
    if !matches!(url.scheme(), "file" | "https") {
        return Err(InfraError::Invalid("update URL must use HTTPS".into()));
    }
    let mut expected_sha256 = release.sha256.clone();
    if url.scheme() == "https" && expected_sha256.is_none() {
        expected_sha256 = crate::runtime::plugin_service::sync_http(async {
            let client = AppUpdater::new()?.client;
            fetch_checksum_with_fallback(release, cancel_flag, |url| {
                let client = &client;
                async move { fetch_checksum(client, &url, &release.name).await }
            })
            .await
        })?;
        if expected_sha256.is_none() {
            return Err(InfraError::Invalid(
                "远程更新缺少有效的 SHA-256 校验和，已拒绝下载未校验的安装包".into(),
            ));
        }
    }
    cancelled()?;
    fs::create_dir_all(dest_dir)?;
    let destination = dest_dir.join(&release.name);
    if matches!(fs::symlink_metadata(&destination), Ok(meta) if meta.is_file()
        && (release.size == 0 || meta.len() == release.size))
        && expected_sha256
            .as_deref()
            .is_some_and(|sha256| AppUpdater::verify(&destination, sha256).is_ok())
    {
        cancelled()?;
        on_progress(1.0);
        return Ok(destination);
    }
    let part = dest_dir.join(format!("{}.part", release.name));
    // Own the partial file exclusively: never delete a different worker's file.
    let mut output = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&part)?;
    let result = (|| {
        let primary_error = match download_attempt(
            &url,
            &mut output,
            release.size,
            expected_sha256.as_deref(),
            cancel_flag,
            &mut on_progress,
        ) {
            Ok(()) => return Ok(()),
            Err(error) => error,
        };
        // Cancellation is terminal, even if it races a transport or validation error.
        cancelled()?;
        let Some(fallback) = fallback_download_url(&url, release.fallback_url.as_deref()) else {
            return Err(primary_error);
        };
        tracing::warn!(%primary_error, url = %url, fallback_url = %fallback, "更新下载失败，自动切换备用源");
        output.set_len(0)?;
        output.rewind()?;
        let result = download_attempt(
            &fallback,
            &mut output,
            release.size,
            expected_sha256.as_deref(),
            cancel_flag,
            &mut on_progress,
        );
        cancelled()?;
        result.map_err(|fallback_error| {
            InfraError::Invalid(format!(
                "更新下载失败；主源：{primary_error}；备用源：{fallback_error}"
            ))
        })
    })();
    drop(output);
    let result = result.and_then(|()| {
        cancelled()?;
        if destination.try_exists()? {
            fs::remove_file(&destination)?;
        }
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

/// Resolve either a flat archive or the single FastCmd/ wrapper emitted by packaging.
pub fn resolve_extracted_payload_dir(stage_dir: &Path, target_exe_name: &str) -> PathBuf {
    let has_payload = |dir: &Path| {
        fs::read_dir(dir).is_ok_and(|entries| {
            entries.filter_map(Result::ok).any(|entry| {
                entry.file_type().is_ok_and(|kind| kind.is_file())
                    && entry.file_name().to_str().is_some_and(|name| {
                        name.eq_ignore_ascii_case(target_exe_name)
                            || name.eq_ignore_ascii_case("edition.json")
                    })
            })
        })
    };
    if has_payload(stage_dir) {
        return stage_dir.to_path_buf();
    }
    if let Ok(entries) = fs::read_dir(stage_dir) {
        let mut directories = entries
            .filter_map(Result::ok)
            .filter(|entry| entry.file_type().is_ok_and(|kind| kind.is_dir()));
        if let Some(directory) = directories.next() {
            if directories.next().is_none() && has_payload(&directory.path()) {
                return directory.path();
            }
        }
    }
    stage_dir.to_path_buf()
}

#[cfg(windows)]
const APPLY_UPDATE_SCRIPT: &str = r#"$ErrorActionPreference = 'Stop'
function Write-UpdateLog([string]$message) {
    Add-Content -LiteralPath $env:POP_UPDATE_LOG -Value ((Get-Date -Format o) + ' ' + $message) -Encoding UTF8
}
try {
Write-UpdateLog 'Waiting for FastCmd to exit'
$old = Get-Process -Id ([int]$env:POP_UPDATE_PID) -ErrorAction SilentlyContinue
if ($old -and -not $old.WaitForExit(60000)) { throw 'Timed out waiting for FastCmd to exit' }
Start-Sleep -Milliseconds 300
$source = $env:POP_UPDATE_SOURCE
$target = $env:POP_UPDATE_TARGET
$dir = Split-Path -Parent $target
switch ($env:POP_UPDATE_EXT) {
    'zip' {
        for ($attempt = 1; $attempt -le 5; $attempt++) {
            try {
                Get-ChildItem -LiteralPath $env:POP_UPDATE_STAGE -Force | ForEach-Object {
                    Copy-Item -LiteralPath $_.FullName -Destination $dir -Recurse -Force
                }
                break
            } catch {
                Write-UpdateLog ('Copy attempt ' + $attempt + ': ' + $_.Exception.Message)
                if ($attempt -eq 5) { throw }
                Start-Sleep -Milliseconds 500
            }
        }
        $tempRoot = [IO.Path]::GetFullPath($env:POP_UPDATE_TEMP_ROOT)
        $updatesDir = [IO.Path]::GetFullPath((Split-Path -Parent $source))
        if ((Split-Path -Parent $tempRoot) -ne $updatesDir -or (Split-Path -Leaf $tempRoot) -notlike '.update-*') {
            throw 'Invalid update temporary directory'
        }
        Remove-Item -LiteralPath $tempRoot -Recurse -Force
    }
    'exe' {
        $installerLog = Join-Path (Split-Path -Parent $source) 'installer-update.log'
        $installer = Start-Process -FilePath $source -ArgumentList @('/SP-', '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CLOSEAPPLICATIONS', ('/DIR="' + $dir + '"'), ('/LOG="' + $installerLog + '"')) -WindowStyle Hidden -Wait -PassThru
        if ($installer.ExitCode -ne 0) { throw ('Installer failed with exit code ' + $installer.ExitCode) }
    }
    'msi' {
        $installer = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\msiexec.exe') -ArgumentList @('/i',('"' + $source + '"'),'/norestart') -WindowStyle Hidden -Wait -PassThru
        if ($installer.ExitCode -ne 0) { throw ('Installer failed with exit code ' + $installer.ExitCode) }
    }
}
Write-UpdateLog 'Update applied; restarting FastCmd'
Start-Process -FilePath $target -WorkingDirectory $dir
} catch {
    Write-UpdateLog ('Update failed: ' + $_.Exception.Message)
    throw
}
"#;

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
        let mut payload_dir = None;
        let staging = if extension == "zip" {
            let temp = tempfile::Builder::new().prefix(".update-").tempdir_in(
                source
                    .parent()
                    .ok_or_else(|| InfraError::Invalid("missing update parent".into()))?,
            )?;
            let extracted = temp.path().join("payload");
            ArchiveInstaller::extract(&source, &extracted)?;
            let target_exe_name = target
                .file_name()
                .and_then(|name| name.to_str())
                .ok_or_else(|| InfraError::Invalid("invalid target executable name".into()))?;
            payload_dir = Some(resolve_extracted_payload_dir(&extracted, target_exe_name));
            Some(temp)
        } else if matches!(extension.as_str(), "exe" | "msi") {
            None
        } else {
            return Err(InfraError::Invalid("unsupported update installer".into()));
        };
        let system_root = std::env::var_os("SystemRoot")
            .ok_or_else(|| InfraError::Invalid("missing SystemRoot".into()))?;
        let powershell =
            PathBuf::from(system_root).join(r"System32\WindowsPowerShell\v1.0\powershell.exe");
        // Pass paths as environment values rather than interpolating them into executable code.
        let mut cmd = std::process::Command::new(powershell);
        cmd.args([
            "-NoLogo",
            "-NoProfile",
            "-NonInteractive",
            "-WindowStyle",
            "Hidden",
            "-Command",
            APPLY_UPDATE_SCRIPT,
        ])
        .env("POP_UPDATE_PID", std::process::id().to_string())
        .env("POP_UPDATE_SOURCE", &source)
        .env("POP_UPDATE_TARGET", &target)
        .env("POP_UPDATE_EXT", extension)
        .env(
            "POP_UPDATE_LOG",
            source
                .parent()
                .ok_or_else(|| InfraError::Invalid("missing update parent".into()))?
                .join("apply-update.log"),
        )
        .creation_flags(0x08000000 | 0x00000200);
        if let Some(temp) = &staging {
            cmd.env(
                "POP_UPDATE_TEMP_ROOT",
                strip_verbatim_prefix(temp.path().to_path_buf()),
            );
        }
        if let Some(payload) = payload_dir {
            cmd.env("POP_UPDATE_STAGE", strip_verbatim_prefix(payload));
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

    fn local_release(primary: &Path, fallback: &Path, data: &[u8]) -> UpdateRelease {
        UpdateRelease {
            version: "2.1.0".into(),
            name: "setup.exe".into(),
            url: reqwest::Url::from_file_path(primary).unwrap().to_string(),
            fallback_url: Some(reqwest::Url::from_file_path(fallback).unwrap().to_string()),
            size: data.len() as u64,
            sha256: Some(hex::encode(Sha256::digest(data))),
            ..UpdateRelease::default()
        }
    }

    #[test]
    fn download_fallback_restarts_and_verifies_the_entire_file() {
        let temp = tempfile::tempdir().unwrap();
        let primary = temp.path().join("primary");
        let fallback = temp.path().join("fallback");
        let data = vec![42; 150_000];
        fs::write(&fallback, &data).unwrap();
        let release = local_release(&primary, &fallback, &data);
        let cancel = AtomicBool::new(false);
        let destination = temp.path().join("downloads");
        // Missing source, a partial transfer, and a complete but corrupt transfer
        // must all recover without carrying bytes or hash state into the retry.
        for primary_data in [None, Some(vec![7; 70_000]), Some(vec![7; data.len()])] {
            if let Some(primary_data) = primary_data {
                fs::write(&primary, primary_data).unwrap();
            }
            let mut progress = Vec::new();
            let path =
                download_release(&release, &destination, &cancel, |p| progress.push(p)).unwrap();
            assert_eq!(fs::read(&path).unwrap(), data);
            assert_eq!(progress.iter().filter(|p| **p == 0.0).count(), 2);
            assert_eq!(progress.last(), Some(&1.0));
            assert!(!destination.join("setup.exe.part").exists());
            fs::remove_file(path).unwrap();
        }
    }

    #[test]
    fn download_fallback_cannot_bypass_size_or_digest_checks() {
        let temp = tempfile::tempdir().unwrap();
        let primary = temp.path().join("primary");
        let fallback = temp.path().join("fallback");
        let destination = temp.path().join("downloads");
        let release = local_release(&primary, &fallback, b"abc");
        for invalid in [b"bad".as_slice(), b"ab".as_slice(), b"abcd".as_slice()] {
            fs::write(&fallback, invalid).unwrap();
            let error = download_release(&release, &destination, &AtomicBool::new(false), |_| {})
                .unwrap_err()
                .to_string();
            assert!(error.contains("主源"));
            assert!(error.contains("备用源"));
            assert!(!destination.join("setup.exe.part").exists());
            assert!(!destination.join("setup.exe").exists());
        }
    }

    #[test]
    fn cancellation_never_starts_the_fallback_download() {
        let temp = tempfile::tempdir().unwrap();
        let primary = temp.path().join("primary");
        let fallback = temp.path().join("fallback");
        let destination = temp.path().join("downloads");
        let data = vec![42; 150_000];
        fs::write(&primary, &data).unwrap();
        fs::write(&fallback, &data).unwrap();
        let release = local_release(&primary, &fallback, &data);
        let cancel = AtomicBool::new(false);
        let mut progress = Vec::new();
        let error = download_release(&release, &destination, &cancel, |p| {
            progress.push(p);
            if p > 0.0 {
                cancel.store(true, Ordering::Release);
            }
        })
        .unwrap_err()
        .to_string();
        assert!(error.contains("已取消"));
        assert_eq!(progress.iter().filter(|p| **p == 0.0).count(), 1);
        assert!(!destination.join("setup.exe.part").exists());
        assert!(!destination.join("setup.exe").exists());
    }

    #[test]
    fn fallback_urls_keep_remote_downloads_on_https() {
        let remote = reqwest::Url::parse("https://github.com/update").unwrap();
        let local = reqwest::Url::parse("file:///offline.zip").unwrap();
        for rejected in [
            "http://fastcmd.site/update",
            "file:///offline.zip",
            "invalid",
        ] {
            assert!(fallback_download_url(&remote, Some(rejected)).is_none());
        }
        assert!(fallback_download_url(&remote, Some(remote.as_str())).is_none());
        assert!(fallback_download_url(&remote, Some("https://fastcmd.site/update")).is_some());
        assert!(fallback_download_url(&local, Some("file:///fallback.zip")).is_some());
    }

    fn checksum_release() -> UpdateRelease {
        UpdateRelease {
            checksum_url: Some("https://github.com/checksum".into()),
            fallback_checksum_url: Some("https://fastcmd.site/checksum".into()),
            ..UpdateRelease::default()
        }
    }

    #[tokio::test]
    async fn checksum_fallback_is_lazy_and_recovers_from_errors_or_invalid_content() {
        let release = checksum_release();
        let cancel = AtomicBool::new(false);
        let digest = "AB".repeat(32);
        let mut calls = Vec::new();
        let result = fetch_checksum_with_fallback(&release, &cancel, |url| {
            calls.push(url);
            std::future::ready(Ok(Some(digest.clone())))
        })
        .await
        .unwrap();
        assert_eq!(result, Some(digest.to_ascii_lowercase()));
        assert_eq!(calls, vec![release.checksum_url.clone().unwrap()]);
        for first_result in [
            Err(InfraError::Invalid("primary unavailable".into())),
            Ok(None),
            Ok(Some("not a digest".into())),
        ] {
            let mut first_result = Some(first_result);
            let mut calls = Vec::new();
            let result = fetch_checksum_with_fallback(&release, &cancel, |url| {
                calls.push(url);
                std::future::ready(
                    first_result
                        .take()
                        .unwrap_or_else(|| Ok(Some(digest.clone()))),
                )
            })
            .await
            .unwrap();
            assert_eq!(result, Some(digest.to_ascii_lowercase()));
            assert_eq!(
                calls,
                vec![
                    release.checksum_url.clone().unwrap(),
                    release.fallback_checksum_url.clone().unwrap()
                ]
            );
        }
    }

    #[tokio::test]
    async fn checksum_fallback_rejects_insecure_sources_and_aggregates_failures() {
        let release = checksum_release();
        let cancel = AtomicBool::new(false);
        let error = fetch_checksum_with_fallback(&release, &cancel, |url| {
            std::future::ready(Err(InfraError::Invalid(format!("failed {url}"))))
        })
        .await
        .unwrap_err()
        .to_string();
        assert!(error.contains("SHA-256"));
        assert!(error.contains("github.com"));
        assert!(error.contains("fastcmd.site"));
        let release = UpdateRelease {
            checksum_url: Some("http://github.com/checksum".into()),
            fallback_checksum_url: Some("file:///checksum".into()),
            ..UpdateRelease::default()
        };
        let mut calls = 0;
        assert_eq!(
            fetch_checksum_with_fallback(&release, &cancel, |_| {
                calls += 1;
                std::future::ready(Ok(Some("ab".repeat(32))))
            })
            .await
            .unwrap(),
            None
        );
        assert_eq!(calls, 0);
    }

    #[tokio::test]
    async fn checksum_cancellation_does_not_contact_the_fallback() {
        let release = checksum_release();
        let cancel = AtomicBool::new(false);
        let mut calls = 0;
        let error = fetch_checksum_with_fallback(&release, &cancel, |_| {
            calls += 1;
            cancel.store(true, Ordering::Release);
            std::future::ready(Err(InfraError::Invalid("interrupted".into())))
        })
        .await
        .unwrap_err()
        .to_string();
        assert!(error.contains("已取消"));
        assert_eq!(calls, 1);
    }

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
            ..UpdateRelease::default()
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

    #[cfg(windows)]
    #[test]
    #[ignore = "requires unrestricted PowerShell child execution"]
    fn portable_apply_script_merges_existing_directories_and_cleans_staging() {
        use std::os::windows::process::CommandExt;

        let root = tempfile::tempdir().unwrap();
        let updates = root.path().join("updates [test]");
        let temporary = updates.join(".update-test");
        let extracted = temporary.join("payload");
        let payload = extracted.join("FastCmd");
        let target = root.path().join("FastCmd installed [test]");
        let resources = "resources [data]";
        fs::create_dir_all(payload.join(resources)).unwrap();
        fs::create_dir_all(target.join(resources)).unwrap();
        fs::write(payload.join("fastcmd.exe"), b"new executable").unwrap();
        fs::write(payload.join(resources).join("updated file.txt"), b"new").unwrap();
        fs::write(payload.join(resources).join("added file.txt"), b"added").unwrap();
        fs::write(target.join("fastcmd.exe"), b"old executable").unwrap();
        fs::write(target.join(resources).join("updated file.txt"), b"old").unwrap();
        fs::write(
            target.join(resources).join("preserved file.txt"),
            b"preserved",
        )
        .unwrap();
        let source = updates.join("FastCmd Portable.zip");
        fs::write(&source, b"already extracted by Rust").unwrap();
        let log = updates.join("apply-update.log");
        // Run the actual ZIP branch, without launching an app or an installer.
        // PowerShell parses the entire script, including the unexecuted installer branches.
        let script = APPLY_UPDATE_SCRIPT.replace(
            "Start-Process -FilePath $target -WorkingDirectory $dir",
            "Write-UpdateLog 'Offline test completed'",
        );
        let powershell = PathBuf::from(std::env::var_os("SystemRoot").unwrap())
            .join(r"System32\WindowsPowerShell\v1.0\powershell.exe");
        let output = std::process::Command::new(powershell)
            .args([
                "-NoLogo",
                "-NoProfile",
                "-NonInteractive",
                "-WindowStyle",
                "Hidden",
                "-Command",
                &script,
            ])
            .env("POP_UPDATE_PID", "2147483647")
            .env("POP_UPDATE_SOURCE", &source)
            .env("POP_UPDATE_TARGET", target.join("fastcmd.exe"))
            .env("POP_UPDATE_EXT", "zip")
            .env(
                "POP_UPDATE_STAGE",
                resolve_extracted_payload_dir(&extracted, "fastcmd.exe"),
            )
            .env("POP_UPDATE_TEMP_ROOT", &temporary)
            .env("POP_UPDATE_LOG", &log)
            .creation_flags(0x08000000)
            .output()
            .unwrap();
        assert!(
            output.status.success(),
            "status: {}; stdout: {}; stderr: {}; log: {:?}",
            output.status,
            String::from_utf8_lossy(&output.stdout),
            String::from_utf8_lossy(&output.stderr),
            fs::read_to_string(&log)
        );
        assert_eq!(
            fs::read(target.join("fastcmd.exe")).unwrap(),
            b"new executable"
        );
        assert_eq!(
            fs::read(target.join(resources).join("updated file.txt")).unwrap(),
            b"new"
        );
        assert_eq!(
            fs::read(target.join(resources).join("added file.txt")).unwrap(),
            b"added"
        );
        assert_eq!(
            fs::read(target.join(resources).join("preserved file.txt")).unwrap(),
            b"preserved"
        );
        assert!(!target.join("FastCmd").exists());
        assert!(!target.join(resources).join(resources).exists());
        assert!(!temporary.exists());
        assert!(source.exists());
        assert!(fs::read_to_string(log)
            .unwrap()
            .contains("Offline test completed"));
    }
}
