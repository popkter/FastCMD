use crate::{AppEvent, AppResult, EventSender, MutationGuard, ResourceOccupationCoordinator};
use fastcmd_domain::{AppPaths, ConfigRepository, PluginInstallRecord, PluginKind, PluginPackage};
use fastcmd_infra::{
    runtime::{
        plugin_service::PluginService,
        python_doctor::{
            check_missing_packages, install_packages, run_lines, PythonDoctor, PythonDoctorReport,
        },
        runtime_environment::{Executable, RuntimeEnvironment},
    },
    storage::config_repository::JsonConfigRepository,
    InfraError,
};
use std::{
    collections::HashMap,
    path::{Path, PathBuf},
    process::Command,
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Mutex,
    },
    time::Duration,
};

type ActiveInstalls = Arc<Mutex<HashMap<PluginKind, Arc<AtomicBool>>>>;

/// The shell receives this guarded facade. Only the runtime resolver needs the
/// lower-level read path to find installed executables.
pub struct ManagedPluginService {
    inner: Arc<PluginService>,
    paths: AppPaths,
    active: ActiveInstalls,
    python_cancel: Mutex<Option<Arc<AtomicBool>>>,
    occupation: Arc<ResourceOccupationCoordinator>,
    events: EventSender,
}
struct Mutation {
    active: Option<ActiveInstalls>,
    _guard: MutationGuard,
    kind: PluginKind,
    events: EventSender,
    status: String,
}
impl Mutation {
    fn finish<T>(mut self, result: Result<T, InfraError>) -> AppResult<T> {
        self.status = result
            .as_ref()
            .map_or_else(|e| e.to_string(), |_| "complete".into());
        Ok(result?)
    }
}
impl Drop for Mutation {
    fn drop(&mut self) {
        if let Some(active) = &self.active {
            active
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .remove(&self.kind);
        }
        // Publish completion before releasing the lease so the next busy event follows it.
        let _ = self.events.send(AppEvent::PluginStateChanged {
            plugin: self.kind,
            busy: false,
            status: std::mem::take(&mut self.status),
        });
    }
}
impl ManagedPluginService {
    pub(crate) fn new(
        paths: AppPaths,
        occupation: Arc<ResourceOccupationCoordinator>,
        events: EventSender,
    ) -> AppResult<Self> {
        let inner = Arc::new(PluginService::new(paths.clone()));
        {
            let _recovery = [
                PluginKind::Android,
                PluginKind::Powershell,
                PluginKind::Python,
            ]
            .into_iter()
            .map(|kind| occupation.try_begin_mutation(kind))
            .collect::<AppResult<Vec<_>>>()?;
            inner.recover()?;
            for kind in [
                PluginKind::Android,
                PluginKind::Powershell,
                PluginKind::Python,
            ] {
                if let Err(error) = inner.seed(kind) {
                    tracing::warn!(?kind, %error, "deferring plugin seed activation");
                }
            }
        }
        Ok(Self {
            inner,
            paths,
            active: Default::default(),
            python_cancel: Default::default(),
            occupation,
            events,
        })
    }
    fn begin(&self, kind: PluginKind, status: &str) -> AppResult<Mutation> {
        let guard = self.occupation.try_begin_mutation(kind)?;
        let _ = self.events.send(AppEvent::PluginStateChanged {
            plugin: kind,
            busy: true,
            status: status.into(),
        });
        Ok(Mutation {
            active: None,
            _guard: guard,
            kind,
            events: self.events.clone(),
            status: "cancelled".into(),
        })
    }
    pub fn record(&self, kind: PluginKind) -> AppResult<Option<PluginInstallRecord>> {
        Ok(self.inner.record(kind)?)
    }
    pub fn executable(&self, kind: PluginKind) -> AppResult<PathBuf> {
        Ok(self.inner.executable(kind)?)
    }
    pub fn latest_package(&self, kind: PluginKind) -> AppResult<PluginPackage> {
        Ok(self.inner.discover_latest_package(kind)?)
    }
    fn status(&self, kind: PluginKind, status: &str) {
        let _ = self.events.send(AppEvent::PluginStateChanged {
            plugin: kind,
            busy: true,
            status: status.into(),
        });
    }
    pub fn install_plugin(
        &self,
        kind: PluginKind,
        package_opt: Option<PluginPackage>,
        archive_opt: Option<&Path>,
    ) -> AppResult<PluginInstallRecord> {
        let mut mutation = self.begin(kind, "discovering")?;
        let cancel = Arc::new(AtomicBool::new(false));
        self.active
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .insert(kind, cancel.clone());
        mutation.active = Some(self.active.clone());
        let result = (|| {
            let package = match package_opt {
                Some(p) => p,
                None => self.inner.discover_latest_package(kind)?,
            };
            if let Some(archive) = archive_opt {
                self.status(kind, "extracting");
                self.inner
                    .install_cancelable(kind, &package, archive, &cancel)
            } else {
                self.status(kind, "downloading");
                self.inner
                    .download_and_install(kind, &package, &cancel, |status| {
                        self.status(kind, status)
                    })
            }
        })();
        mutation.finish(result)
    }
    pub fn cancel_install(&self, kind: PluginKind) -> bool {
        let active = self.active.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(token) = active.get(&kind) {
            token.store(true, Ordering::Release);
            self.status(kind, "正在取消...");
            true
        } else {
            false
        }
    }
    pub fn install(
        &self,
        kind: PluginKind,
        package: &PluginPackage,
        archive: &Path,
    ) -> AppResult<PluginInstallRecord> {
        self.install_plugin(kind, Some(package.clone()), Some(archive))
    }
    pub async fn install_from_url(
        &self,
        kind: PluginKind,
        package: PluginPackage,
    ) -> AppResult<PluginInstallRecord> {
        let mut mutation = self.begin(kind, "downloading")?;
        let cancel = Arc::new(AtomicBool::new(false));
        self.active
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .insert(kind, cancel.clone());
        mutation.active = Some(self.active.clone());
        let inner = self.inner.clone();
        let events = self.events.clone();
        tokio::task::spawn_blocking(move || {
            mutation.finish(
                inner.download_and_install(kind, &package, &cancel, |status| {
                    let _ = events.send(AppEvent::PluginStateChanged {
                        plugin: kind,
                        busy: true,
                        status: status.into(),
                    });
                }),
            )
        })
        .await
        .map_err(std::io::Error::other)?
    }
    fn resolve(&self, kind: Executable) -> AppResult<PathBuf> {
        let config = JsonConfigRepository::new(self.paths.clone()).load()?;
        let runtime = RuntimeEnvironment::new(
            self.paths.clone(),
            fastcmd_platform::create_platform_integration().process_terminator(),
        );
        Ok(runtime.resolve(kind, &config)?)
    }
    pub fn stop_android_services(&self) -> AppResult<()> {
        let mutation = self.begin(PluginKind::Android, "正在停止设备服务")?;
        let result = match self.resolve(Executable::Adb) {
            Ok(adb) => run_lines(
                Command::new(adb).arg("kill-server"),
                &AtomicBool::new(false),
                Some(Duration::from_secs(5)),
                |_| {},
            ),
            Err(_) => Ok(()),
        };
        mutation.finish(result)
    }
    pub fn python_doctor_check(
        &self,
        path: Option<&Path>,
        source: Option<&str>,
    ) -> AppResult<PythonDoctorReport> {
        let imports = if let Some(source) = source {
            PythonDoctor::imports(source, path.and_then(Path::parent))
        } else if let Some(path) = path {
            PythonDoctor::inspect_file(path)?
        } else {
            return Err(crate::AppError::Invalid(
                "missing Python source or path".into(),
            ));
        };
        let mut report = PythonDoctorReport {
            imports,
            missing: vec![],
            interpreter: None,
            error: None,
        };
        match self.resolve(Executable::Python) {
            Ok(path) => {
                report.interpreter = Some(path.to_string_lossy().into_owned());
                match check_missing_packages(&path, &report.imports) {
                    Ok(missing) => report.missing = missing,
                    Err(e) => report.error = Some(e.to_string()),
                }
            }
            Err(e) => report.error = Some(e.to_string()),
        }
        Ok(report)
    }
    pub fn python_install_dependencies(&self, packages: &[String]) -> AppResult<()> {
        let mutation = self.begin(PluginKind::Python, "正在安装 Python 依赖")?;
        let interpreter = self.resolve(Executable::Python)?;
        let cancel = Arc::new(AtomicBool::new(false));
        *self.python_cancel.lock().unwrap_or_else(|e| e.into_inner()) = Some(cancel.clone());
        let result = install_packages(&interpreter, packages, &cancel, |line| {
            self.status(PluginKind::Python, line)
        });
        *self.python_cancel.lock().unwrap_or_else(|e| e.into_inner()) = None;
        mutation.finish(result)
    }
    pub fn python_cancel_install(&self) -> bool {
        if let Some(token) = self
            .python_cancel
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
        {
            token.store(true, Ordering::Release);
            self.status(PluginKind::Python, "正在取消...");
            true
        } else {
            false
        }
    }
    pub fn uninstall(&self, kind: PluginKind) -> AppResult<()> {
        self.begin(kind, "uninstalling")?
            .finish(self.inner.uninstall(kind))
    }
    pub fn seed(&self, kind: PluginKind) -> AppResult<bool> {
        self.begin(kind, "seeding")?.finish(self.inner.seed(kind))
    }
    pub fn migrate(
        &self,
        kind: PluginKind,
        package: &PluginPackage,
        source: &Path,
    ) -> AppResult<bool> {
        self.begin(kind, "migrating")?
            .finish(self.inner.migrate(kind, package, source))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn startup_activates_ready_seeds_and_retains_failed_seeds() -> AppResult<()> {
        let temp = tempfile::tempdir()?;
        let paths = AppPaths::new(temp.path());
        let package = PluginPackage {
            version: "7.6.6".into(),
            url: "https://example.com/powershell.zip".into(),
            digest: "a".repeat(64),
            algorithm: Default::default(),
            inner: String::new(),
        };
        let seed = paths.plugins_dir().join("powershell/seed");
        let failed_seed = paths.plugins_dir().join("android/seed");
        std::fs::create_dir_all(seed.join("runtime"))?;
        std::fs::create_dir_all(&failed_seed)?;
        std::fs::write(seed.join("package.json"), serde_json::to_vec(&package)?)?;
        let executable = if cfg!(windows) { "pwsh.exe" } else { "pwsh" };
        std::fs::write(seed.join("runtime").join(executable), b"seed")?;

        let (events, _) = tokio::sync::broadcast::channel(16);
        let service = ManagedPluginService::new(
            paths,
            Arc::new(ResourceOccupationCoordinator::default()),
            events,
        )?;
        let kind = PluginKind::Powershell;
        assert_eq!(service.record(kind)?.and_then(|r| r.package), Some(package));
        assert_eq!(std::fs::read(service.executable(kind)?)?, b"seed");
        assert!(!seed.exists());
        assert!(failed_seed.is_dir());
        Ok(())
    }

    #[test]
    fn active_install_cancel_token_is_removed_on_completion() -> AppResult<()> {
        let temp = tempfile::tempdir()?;
        let occupation = Arc::new(ResourceOccupationCoordinator::default());
        let (events, mut receiver) = tokio::sync::broadcast::channel(16);
        let service =
            ManagedPluginService::new(AppPaths::new(temp.path()), occupation.clone(), events)?;
        let kind = PluginKind::Powershell;
        let mut mutation = service.begin(kind, "installing")?;
        let cancel = Arc::new(AtomicBool::new(false));
        service
            .active
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .insert(kind, cancel.clone());
        mutation.active = Some(service.active.clone());
        assert!(service.cancel_install(kind));
        assert!(cancel.load(Ordering::Acquire));
        assert!(occupation.is_mutating(kind));
        assert!(mutation
            .finish::<()>(Err(InfraError::Invalid("已取消安装".into())))
            .is_err());
        assert!(!service.cancel_install(kind));
        assert!(!occupation.is_mutating(kind));
        assert!(matches!(
            receiver.try_recv(),
            Ok(AppEvent::PluginStateChanged { busy: true, .. })
        ));
        assert!(matches!(
            receiver.try_recv(),
            Ok(AppEvent::PluginStateChanged { busy: true, .. })
        ));
        assert!(matches!(
            receiver.try_recv(),
            Ok(AppEvent::PluginStateChanged { busy: false, .. })
        ));
        Ok(())
    }
}
