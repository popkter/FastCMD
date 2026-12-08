use crate::{AppError, AppResult, ResourceOccupationCoordinator};
use fastcmd_domain::{PluginKind, ResourceGuard, ResourceKind};
use fastcmd_infra::media::{MediaRuntime, MediaRuntimeLease, MediaRuntimeResolver};
use parking_lot::Mutex;
use std::sync::{Arc, Weak};

#[derive(Default)]
struct Activity {
    desktop: Option<MediaRuntimeLease>,
    jobs: usize,
}

/// Owns explicit media usage leases for Qt decoders and Rust background jobs.
/// The shared filesystem lease also protects the plugin from another process.
pub struct MediaRuntimeService {
    resolver: Arc<MediaRuntimeResolver>,
    occupation: Weak<ResourceOccupationCoordinator>,
    active: Arc<Mutex<Activity>>,
}

pub struct MediaJob {
    // Drop the filesystem lease before marking the job idle for mutations.
    lease: MediaRuntimeLease,
    _activity: JobActivity,
}

struct JobActivity {
    active: Arc<Mutex<Activity>>,
}

impl MediaJob {
    pub fn runtime(&self) -> &MediaRuntime {
        &self.lease.runtime
    }
}

impl Drop for JobActivity {
    fn drop(&mut self) {
        self.active.lock().jobs -= 1;
    }
}

impl MediaRuntimeService {
    pub fn new(
        resolver: Arc<MediaRuntimeResolver>,
        occupation: Weak<ResourceOccupationCoordinator>,
    ) -> Self {
        Self {
            resolver,
            occupation,
            active: Arc::default(),
        }
    }

    pub fn resolve(&self) -> AppResult<MediaRuntime> {
        Ok(self.resolver.resolve()?)
    }

    /// One desktop controller owns the session; repeated acquires are idempotent.
    pub fn acquire_desktop(&self) -> AppResult<MediaRuntime> {
        self.occupation
            .upgrade()
            .ok_or(AppError::Closed)?
            .admit(&[PluginKind::Ffmpeg], || {
                let mut active = self.active.lock();
                if let Some(lease) = &active.desktop {
                    return Ok(lease.runtime.clone());
                }
                let lease = self.resolver.acquire()?;
                let runtime = lease.runtime.clone();
                active.desktop = Some(lease);
                Ok(runtime)
            })
    }

    /// The caller must stop its desktop decoders before releasing this lease.
    /// Independently running Rust jobs keep their own leases until completion.
    pub fn release_desktop(&self) {
        self.active.lock().desktop.take();
    }

    pub fn begin_job(&self) -> AppResult<MediaJob> {
        self.occupation
            .upgrade()
            .ok_or(AppError::Closed)?
            .admit(&[PluginKind::Ffmpeg], || {
                let lease = self.resolver.acquire()?;
                self.active.lock().jobs += 1;
                Ok(MediaJob {
                    lease,
                    _activity: JobActivity {
                        active: self.active.clone(),
                    },
                })
            })
    }
}

impl ResourceGuard for MediaRuntimeService {
    fn occupation_reason(&self, resource: &ResourceKind) -> Option<String> {
        if *resource != ResourceKind::Plugin(PluginKind::Ffmpeg) {
            return None;
        }
        let active = self.active.lock();
        if active.desktop.is_some() {
            Some("视频插件正在使用，请先关闭视频或清空播放列表".into())
        } else if active.jobs > 0 {
            Some("视频处理尚未结束，请稍后重试".into())
        } else {
            None
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use fastcmd_domain::AppPaths;
    use fastcmd_infra::runtime::plugin_service::PluginService;
    use std::fs;

    #[test]
    fn desktop_and_jobs_block_mutations_until_all_usage_ends() -> AppResult<()> {
        let dir = tempfile::tempdir()?;
        let paths = AppPaths::new(dir.path());
        let root = paths.plugins_dir().join("ffmpeg");
        let runtime = root.join("fixture/runtime");
        fs::create_dir_all(runtime.join("bin"))?;
        for name in ["ffmpeg", "ffprobe"] {
            fs::write(
                runtime
                    .join("bin")
                    .join(format!("{name}{}", std::env::consts::EXE_SUFFIX)),
                b"fixture",
            )?;
        }
        fs::write(runtime.join("LICENSE"), b"fixture license")?;
        fs::write(runtime.join("README.txt"), b"fixture readme")?;
        fs::write(
            root.join("installed.json"),
            serde_json::to_vec(&serde_json::json!({
                "removed": false, "directory": "fixture",
                "package": {"version":"test", "url":"https://example.com/media.zip",
                    "digest":"a".repeat(64), "algorithm":"sha256", "inner":""}
            }))?,
        )?;
        let occupation = Arc::new(ResourceOccupationCoordinator::default());
        let media = Arc::new(MediaRuntimeService::new(
            Arc::new(MediaRuntimeResolver::managed(paths.clone())),
            Arc::downgrade(&occupation),
        ));
        occupation.register(media.clone());
        let mutation = occupation.try_begin_mutation(PluginKind::Ffmpeg)?;
        assert!(matches!(media.acquire_desktop(), Err(AppError::Busy(_))));
        assert!(matches!(media.begin_job(), Err(AppError::Busy(_))));
        drop(mutation);

        let runtime = media.acquire_desktop()?;
        assert_eq!(media.acquire_desktop()?, runtime);
        let job = media.begin_job()?;
        assert!(matches!(
            occupation.try_begin_mutation(PluginKind::Ffmpeg),
            Err(AppError::Busy(_))
        ));
        // A second facade bypasses the app coordinator, as another process would.
        let independent = PluginService::new(paths);
        assert!(independent.uninstall(PluginKind::Ffmpeg).is_err());
        media.release_desktop();
        assert!(occupation.try_begin_mutation(PluginKind::Ffmpeg).is_err());
        assert!(independent.uninstall(PluginKind::Ffmpeg).is_err());
        drop(job);
        let _mutation = occupation.try_begin_mutation(PluginKind::Ffmpeg)?;
        independent.uninstall(PluginKind::Ffmpeg)?;
        assert!(media.resolve().is_err());
        Ok(())
    }
}
