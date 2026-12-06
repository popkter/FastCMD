use std::{
    env, fs,
    path::{Path, PathBuf},
};

use fastcmd_domain::{AppPaths, PluginKind};
use serde::Serialize;

use crate::{
    runtime::{
        plugin_service::{PluginService, PluginUsageLease},
        runtime_environment::{resolve_usable_shim_target, strip_verbatim_prefix},
    },
    InfraError,
};

#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
pub struct MediaRuntime {
    pub ffmpeg: PathBuf,
    pub ffprobe: PathBuf,
}

/// Keep this lease until every process using the media pair has stopped.
pub struct MediaRuntimeLease {
    pub runtime: MediaRuntime,
    _usage: PluginUsageLease,
}

pub struct MediaRuntimeResolver {
    plugins: PluginService,
    search_paths: Vec<PathBuf>,
}

impl MediaRuntimeResolver {
    /// Production uses only an explicitly installed, verified FFmpeg plugin.
    pub fn managed(paths: AppPaths) -> Self {
        Self::with_search_paths(paths, Vec::new())
    }

    /// Only source checkouts may opt into a snapshotted development PATH.
    /// The obsolete resources/ffmpeg bundle is never used.
    pub fn development(paths: AppPaths, resources: &Path) -> Self {
        let source_checkout = resources.parent().is_some_and(|root| {
            root.join("Cargo.toml").is_file()
                && root.join("crates/fastcmd-infra/Cargo.toml").is_file()
        });
        let search_paths = if source_checkout {
            env::var_os("PATH")
                .map(|paths| env::split_paths(&paths).collect())
                .unwrap_or_default()
        } else {
            Vec::new()
        };
        Self::with_search_paths(paths, search_paths)
    }

    /// Explicit paths permit isolated tests without changing process-global PATH.
    pub fn with_search_paths(paths: AppPaths, search_paths: Vec<PathBuf>) -> Self {
        Self {
            plugins: PluginService::new(paths),
            search_paths: search_paths
                .into_iter()
                .filter(|p| p.is_absolute())
                .collect(),
        }
    }

    pub fn resolve(&self) -> Result<MediaRuntime, InfraError> {
        Ok(self.acquire()?.runtime)
    }

    pub fn acquire(&self) -> Result<MediaRuntimeLease, InfraError> {
        // Read the record under the same cross-process lock as plugin mutation.
        let usage = self.plugins.usage_lease(PluginKind::Ffmpeg)?;
        if let Some(record) = self.plugins.record(PluginKind::Ffmpeg).map_err(|error| {
            InfraError::Invalid(format!(
                "FFmpeg 视频插件安装记录已损坏，请在插件管理中修复：{}",
                error_detail(error)
            ))
        })? {
            if record.removed {
                return Err(not_installed());
            }
            let ffmpeg = self
                .plugins
                .executable(PluginKind::Ffmpeg)
                .map_err(|error| {
                    InfraError::Invalid(format!(
                        "FFmpeg 视频插件不完整，请在插件管理中修复：{}",
                        error_detail(error)
                    ))
                })?;
            let runtime = ffmpeg
                .parent()
                .and_then(|dir| pair_in(dir, false))
                .ok_or_else(|| {
                    InfraError::Invalid("FFmpeg 视频插件不完整，请在插件管理中修复".into())
                })?;
            return Ok(MediaRuntimeLease {
                runtime,
                _usage: usage,
            });
        }
        // Removed, malformed and broken records never fall back to system tools.
        for dir in &self.search_paths {
            if let Some(runtime) = pair_in(dir, true) {
                return Ok(MediaRuntimeLease {
                    runtime,
                    _usage: usage,
                });
            }
        }
        Err(not_installed())
    }
}

fn error_detail(error: InfraError) -> String {
    match error {
        InfraError::Invalid(detail) | InfraError::Busy(detail) => detail,
        other => other.to_string(),
    }
}

fn not_installed() -> InfraError {
    InfraError::Invalid("未安装 FFmpeg 视频插件，请在插件管理中安装后重试".into())
}

fn pair_in(dir: &Path, resolve_shims: bool) -> Option<MediaRuntime> {
    let executable = |stem: &str| {
        let path = dir.join(format!("{stem}{}", env::consts::EXE_SUFFIX));
        let path = if resolve_shims {
            resolve_usable_shim_target(&path)?
        } else {
            path.is_file().then_some(path)?
        };
        fs::canonicalize(path).ok().map(strip_verbatim_prefix)
    };
    let ffmpeg = executable("ffmpeg")?;
    let ffprobe = executable("ffprobe")?;
    (ffmpeg.parent() == ffprobe.parent()).then_some(MediaRuntime { ffmpeg, ffprobe })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::storage::atomic_json::AtomicJsonFile;
    use fastcmd_domain::{HashAlgorithm, PluginInstallRecord, PluginPackage};

    fn binary(dir: &Path, name: &str) -> std::io::Result<PathBuf> {
        fs::create_dir_all(dir)?;
        let path = dir.join(format!("{name}{}", env::consts::EXE_SUFFIX));
        fs::write(&path, b"test executable")?;
        Ok(strip_verbatim_prefix(path.canonicalize()?))
    }

    fn pair(dir: &Path) -> std::io::Result<MediaRuntime> {
        Ok(MediaRuntime {
            ffmpeg: binary(dir, "ffmpeg")?,
            ffprobe: binary(dir, "ffprobe")?,
        })
    }

    fn installed_pair(paths: &AppPaths) -> Result<MediaRuntime, InfraError> {
        let root = paths.plugins_dir().join("ffmpeg");
        let runtime = root.join(".install-fixture/runtime");
        let pair = pair(&runtime.join("bin"))?;
        fs::write(runtime.join("LICENSE"), b"license")?;
        fs::write(runtime.join("README.txt"), b"readme")?;
        AtomicJsonFile::write_at(
            &root.join("installed.json"),
            &PluginInstallRecord {
                removed: false,
                directory: Some(".install-fixture".into()),
                package: Some(PluginPackage {
                    version: "9.1".into(),
                    url: "https://example.com/ffmpeg.zip".into(),
                    digest: "a".repeat(64),
                    algorithm: HashAlgorithm::Sha256,
                    inner: "ffmpeg".into(),
                }),
            },
        )?;
        Ok(pair)
    }

    #[test]
    fn managed_pair_wins_and_works_without_path() -> Result<(), Box<dyn std::error::Error>> {
        let temp = tempfile::tempdir()?;
        let paths = AppPaths::new(temp.path().join("用户 with spaces"));
        let expected = installed_pair(&paths)?;
        let system = temp.path().join("system");
        pair(&system)?;
        assert_eq!(
            MediaRuntimeResolver::with_search_paths(paths.clone(), vec![system]).resolve()?,
            expected
        );
        assert_eq!(MediaRuntimeResolver::managed(paths).resolve()?, expected);
        assert!(expected.ffmpeg.is_absolute() && expected.ffprobe.is_absolute());
        Ok(())
    }

    #[test]
    fn removed_or_broken_plugins_never_fall_back() -> Result<(), Box<dyn std::error::Error>> {
        let temp = tempfile::tempdir()?;
        let paths = AppPaths::new(temp.path().join("data"));
        let expected = installed_pair(&paths)?;
        let system = temp.path().join("system");
        pair(&system)?;
        let resolver = MediaRuntimeResolver::with_search_paths(paths.clone(), vec![system]);
        fs::remove_file(expected.ffprobe)?;
        assert!(resolver.resolve().is_err());
        PluginService::new(paths).uninstall(PluginKind::Ffmpeg)?;
        assert!(resolver.resolve().is_err());
        Ok(())
    }

    #[test]
    fn corrupt_records_require_repair_even_with_a_complete_development_pair(
    ) -> Result<(), Box<dyn std::error::Error>> {
        let temp = tempfile::tempdir()?;
        let paths = AppPaths::new(temp.path().join("data"));
        installed_pair(&paths)?;
        fs::write(
            paths.plugins_dir().join("ffmpeg/installed.json"),
            b"{broken json",
        )?;
        let system = temp.path().join("system");
        pair(&system)?;
        let resolver = MediaRuntimeResolver::with_search_paths(paths, vec![system]);
        let error = match resolver.acquire() {
            Ok(_) => return Err("corrupt plugin fell back to development tools".into()),
            Err(error) => error,
        };
        assert!(error.to_string().contains("安装记录已损坏"));
        assert!(error.to_string().contains("修复"));
        Ok(())
    }

    #[test]
    fn missing_readme_invalidates_the_managed_runtime() -> Result<(), Box<dyn std::error::Error>> {
        let temp = tempfile::tempdir()?;
        let paths = AppPaths::new(temp.path().join("data"));
        installed_pair(&paths)?;
        fs::remove_file(
            paths
                .plugins_dir()
                .join("ffmpeg/.install-fixture/runtime/README.txt"),
        )?;
        assert!(MediaRuntimeResolver::managed(paths).resolve().is_err());
        Ok(())
    }

    #[test]
    fn unrecorded_and_old_bundled_files_are_not_an_installation(
    ) -> Result<(), Box<dyn std::error::Error>> {
        let temp = tempfile::tempdir()?;
        let paths = AppPaths::new(temp.path().join("data"));
        pair(&paths.plugins_dir().join("ffmpeg/untracked/runtime/bin"))?;
        pair(&temp.path().join("resources/ffmpeg"))?;
        assert!(MediaRuntimeResolver::managed(paths).resolve().is_err());
        Ok(())
    }

    #[test]
    fn missing_package_metadata_is_not_a_managed_installation(
    ) -> Result<(), Box<dyn std::error::Error>> {
        let temp = tempfile::tempdir()?;
        let paths = AppPaths::new(temp.path().join("data"));
        installed_pair(&paths)?;
        let record_file = paths.plugins_dir().join("ffmpeg/installed.json");
        let mut record: PluginInstallRecord = serde_json::from_slice(&fs::read(&record_file)?)?;
        record.package = None;
        AtomicJsonFile::write_at(&record_file, &record)?;
        let system = temp.path().join("system");
        pair(&system)?;
        assert!(PluginService::new(paths.clone())
            .executable(PluginKind::Ffmpeg)
            .is_err());
        assert!(MediaRuntimeResolver::with_search_paths(paths, vec![system])
            .resolve()
            .is_err());
        Ok(())
    }

    #[test]
    fn development_requires_a_complete_pair_in_one_directory(
    ) -> Result<(), Box<dyn std::error::Error>> {
        let temp = tempfile::tempdir()?;
        let first = temp.path().join("first");
        let second = temp.path().join("second");
        binary(&first, "ffmpeg")?;
        binary(&second, "ffprobe")?;
        let resolver = MediaRuntimeResolver::with_search_paths(
            AppPaths::new(temp.path().join("data")),
            vec![first, second.clone()],
        );
        assert!(resolver.resolve().is_err());
        let expected = pair(&second)?;
        assert_eq!(resolver.resolve()?, expected);
        Ok(())
    }

    #[test]
    fn lease_blocks_uninstall_until_media_is_released() -> Result<(), Box<dyn std::error::Error>> {
        let temp = tempfile::tempdir()?;
        let paths = AppPaths::new(temp.path());
        installed_pair(&paths)?;
        let resolver = MediaRuntimeResolver::managed(paths.clone());
        let lease = resolver.acquire()?;
        let plugins = PluginService::new(paths);
        assert!(matches!(
            plugins.uninstall(PluginKind::Ffmpeg),
            Err(InfraError::Busy(_))
        ));
        drop(lease);
        plugins.uninstall(PluginKind::Ffmpeg)?;
        assert!(resolver.resolve().is_err());
        Ok(())
    }

    #[test]
    fn relative_search_paths_are_excluded() {
        let resolver = MediaRuntimeResolver::with_search_paths(
            AppPaths::new("data"),
            vec![PathBuf::from("."), PathBuf::from("tools")],
        );
        assert!(resolver.search_paths.is_empty());
    }
}
