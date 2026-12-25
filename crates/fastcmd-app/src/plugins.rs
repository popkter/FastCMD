use crate::{AppEvent, AppResult, EventSender, MutationGuard, ResourceOccupationCoordinator};
use fastcmd_domain::{
    single_path_segment, AppPaths, ConfigRepository, PluginInstallRecord, PluginKind, PluginPackage,
};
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
    fs::File,
    path::{Path, PathBuf},
    process::Command,
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Mutex,
    },
    time::Duration,
};

type ActiveInstalls = Arc<Mutex<HashMap<PluginKind, Arc<AtomicBool>>>>;

fn check_install_cancel(cancel: &AtomicBool) -> Result<(), InfraError> {
    if cancel.load(Ordering::Acquire) {
        return Err(InfraError::Invalid("已取消安装".into()));
    }
    Ok(())
}

fn bundled_scrcpy_manifest_name() -> Option<&'static str> {
    match fastcmd_domain::platform_key().ok()? {
        "windows-x64" => Some("scrcpy-manifest.json"),
        "macos-arm64" => Some("scrcpy-manifest-macos-arm64.json"),
        "macos-x64" => Some("scrcpy-manifest-macos-x64.json"),
        _ => None,
    }
}

fn install_bundled_scrcpy(inner: &PluginService, resources_dir: &Path) -> AppResult<()> {
    if inner.executable(PluginKind::Android).is_ok() {
        return Ok(());
    }
    let Some(manifest_name) = bundled_scrcpy_manifest_name() else {
        return Ok(());
    };
    let vendor = resources_dir.join("vendor");
    let manifest_path = vendor.join(manifest_name);
    if !manifest_path.is_file() {
        return Ok(());
    }
    #[derive(serde::Deserialize)]
    struct Manifest {
        version: String,
        url: String,
        sha256: String,
        archive: String,
        directory: Option<String>,
    }
    let manifest: Manifest = serde_json::from_reader(File::open(manifest_path)?)?;
    if !single_path_segment(&manifest.archive) {
        return Err(crate::AppError::Invalid(
            "invalid bundled scrcpy archive name".into(),
        ));
    }
    let archive = vendor.join(&manifest.archive);
    if !archive.is_file() {
        return Ok(());
    }
    let directory = manifest.directory.unwrap_or_else(|| {
        let prefix = match manifest_name {
            "scrcpy-manifest-macos-arm64.json" => "scrcpy-macos-aarch64",
            "scrcpy-manifest-macos-x64.json" => "scrcpy-macos-x86_64",
            _ => "scrcpy-win64",
        };
        format!("{prefix}-v{}", manifest.version)
    });
    let package = PluginPackage {
        version: manifest.version,
        url: manifest.url,
        digest: manifest.sha256,
        algorithm: Default::default(),
        inner: directory,
    };
    inner.install(PluginKind::Android, &package, &archive)?;
    Ok(())
}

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
        resources_dir: &Path,
        occupation: Arc<ResourceOccupationCoordinator>,
        events: EventSender,
    ) -> AppResult<Self> {
        let inner = Arc::new(PluginService::new(paths.clone()));
        {
            let _recovery = [
                PluginKind::Android,
                PluginKind::Powershell,
                PluginKind::Python,
                PluginKind::Ffmpeg,
            ]
            .into_iter()
            .map(|kind| occupation.try_begin_mutation(kind))
            .collect::<AppResult<Vec<_>>>()?;
            inner.recover()?;
            for kind in [
                PluginKind::Android,
                PluginKind::Powershell,
                PluginKind::Python,
                PluginKind::Ffmpeg,
            ] {
                if let Err(error) = inner.seed(kind) {
                    tracing::warn!(?kind, %error, "deferring plugin seed activation");
                }
            }
            if let Err(error) = install_bundled_scrcpy(&inner, resources_dir) {
                tracing::warn!(%error, "could not install bundled scrcpy");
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
        self.install_plugin_with_cancel(kind, package_opt, archive_opt, Arc::default())
    }
    pub fn install_plugin_with_cancel(
        &self,
        kind: PluginKind,
        package_opt: Option<PluginPackage>,
        archive_opt: Option<&Path>,
        cancel: Arc<AtomicBool>,
    ) -> AppResult<PluginInstallRecord> {
        check_install_cancel(&cancel)?;
        let mut mutation = self.begin(kind, "discovering")?;
        self.active
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .insert(kind, cancel.clone());
        mutation.active = Some(self.active.clone());
        let result = (|| {
            check_install_cancel(&cancel)?;
            let package = match package_opt {
                Some(p) => p,
                None => {
                    let discovered = self.inner.discover_latest_package(kind);
                    check_install_cancel(&cancel)?;
                    discovered?
                }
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
        self.python_install_dependencies_with_cancel(packages, Arc::default())
    }
    pub fn python_install_dependencies_with_cancel(
        &self,
        packages: &[String],
        cancel: Arc<AtomicBool>,
    ) -> AppResult<()> {
        check_install_cancel(&cancel)?;
        let mutation = self.begin(PluginKind::Python, "正在安装 Python 依赖")?;
        check_install_cancel(&cancel)?;
        let interpreter = self.resolve(Executable::Python);
        check_install_cancel(&cancel)?;
        let interpreter = interpreter?;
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

        let (events, _) = EventSender::channel(16);
        let service = ManagedPluginService::new(
            paths,
            &temp.path().join("resources"),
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
    fn startup_activates_ffmpeg_seeds_without_overriding_explicit_removal() -> AppResult<()> {
        let temp = tempfile::tempdir()?;
        let paths = AppPaths::new(temp.path().join("data"));
        let resources = temp.path().join("resources");
        let vendor = resources.join("vendor");
        std::fs::create_dir_all(&vendor)?;
        let package =
            PluginService::new(paths.clone()).discover_latest_package(PluginKind::Ffmpeg)?;
        std::fs::write(
            vendor.join("ffmpeg-runtime.json"),
            include_str!("../../../resources/vendor/ffmpeg-runtime.json"),
        )?;
        std::fs::write(
            vendor.join(package.url.rsplit('/').next().unwrap_or("ffmpeg.zip")),
            b"local download cache is not an installer seed",
        )?;
        let start = || {
            let (events, _) = EventSender::channel(16);
            ManagedPluginService::new(
                paths.clone(),
                &resources,
                Arc::new(ResourceOccupationCoordinator::default()),
                events,
            )
        };
        let kind = PluginKind::Ffmpeg;
        assert!(start()?.record(kind)?.is_none());

        let seed = paths.plugins_dir().join("ffmpeg/seed");
        let stage = |with_license: bool| -> AppResult<()> {
            std::fs::create_dir_all(seed.join("runtime/bin"))?;
            std::fs::write(seed.join("package.json"), serde_json::to_vec(&package)?)?;
            std::fs::write(seed.join("runtime/README.txt"), b"seed readme")?;
            for name in ["ffmpeg", "ffprobe"] {
                std::fs::write(
                    seed.join("runtime/bin")
                        .join(format!("{name}{}", std::env::consts::EXE_SUFFIX)),
                    b"seed executable",
                )?;
            }
            if with_license {
                std::fs::write(seed.join("runtime/LICENSE"), b"seed license")?;
            }
            Ok(())
        };
        stage(false)?;
        let failed = start()?;
        assert!(failed.record(kind)?.is_none());
        assert!(failed.executable(kind).is_err());
        assert!(seed.is_dir());
        drop(failed);

        stage(true)?;
        let service = start()?;
        assert_eq!(
            service.record(kind)?.and_then(|record| record.package),
            Some(package.clone())
        );
        assert_eq!(
            std::fs::read(service.executable(kind)?)?,
            b"seed executable"
        );
        assert!(!seed.exists());
        service.uninstall(kind)?;
        drop(service);

        // A later Bundled reinstall must respect the user's previous uninstall.
        stage(true)?;
        let removed = start()?;
        assert!(removed.record(kind)?.is_some_and(|record| record.removed));
        assert!(removed.executable(kind).is_err());
        assert!(!seed.exists());
        Ok(())
    }

    #[test]
    fn startup_installs_bundled_scrcpy_only_when_needed() -> AppResult<()> {
        let Some(manifest_name) = bundled_scrcpy_manifest_name() else {
            return Ok(());
        };
        let temp = tempfile::tempdir()?;
        let paths = AppPaths::new(temp.path().join("data"));
        let resources = temp.path().join("resources");
        let vendor = resources.join("vendor");
        std::fs::create_dir_all(&vendor)?;
        // Small, stored ZIP fixture with scrcpy, adb and server files for both platforms.
        let hex = concat!(
            "504b030414000000000000002100ee40e50507000000070000001c0000007363726370792d77696e36342d76342e302f7363",
            "726370792e65786566697874757265504b030414000000000000002100ee40e5050700000007000000190000007363726370",
            "792d77696e36342d76342e302f6164622e65786566697874757265504b030414000000000000002100ee40e5050700000007",
            "000000180000007363726370792d77696e36342d76342e302f73637263707966697874757265504b03041400000000000000",
            "2100ee40e5050700000007000000150000007363726370792d77696e36342d76342e302f61646266697874757265504b0304",
            "14000000000000002100ee40e50507000000070000001f0000007363726370792d77696e36342d76342e302f736372637079",
            "2d73657276657266697874757265504b0102140014000000000000002100ee40e50507000000070000001c00000000000000",
            "000000008001000000007363726370792d77696e36342d76342e302f7363726370792e657865504b01021400140000000000",
            "00002100ee40e50507000000070000001900000000000000000000008001410000007363726370792d77696e36342d76342e",
            "302f6164622e657865504b0102140014000000000000002100ee40e505070000000700000018000000000000000000000080",
            "017f0000007363726370792d77696e36342d76342e302f736372637079504b0102140014000000000000002100ee40e50507",
            "000000070000001500000000000000000000008001bc0000007363726370792d77696e36342d76342e302f616462504b0102",
            "140014000000000000002100ee40e50507000000070000001f00000000000000000000008001f60000007363726370792d77",
            "696e36342d76342e302f7363726370792d736572766572504b05060000000005000500670100003a0100000000",
        );
        let zip: Vec<u8> = (0..hex.len())
            .step_by(2)
            .map(|i| u8::from_str_radix(&hex[i..i + 2], 16).map_err(std::io::Error::other))
            .collect::<Result<_, _>>()?;
        let archive = vendor.join("scrcpy-win64-v4.0.zip");
        let mut manifest = serde_json::json!({
            "version": "4.0",
            "url": "https://example.com/scrcpy-win64-v4.0.zip",
            "archive": "scrcpy-win64-v4.0.zip",
            "sha256": "020136dd2bd51c1c0eddc8fd57fec466e5519288ff486784174e4891cda11783",
        });
        if !cfg!(windows) {
            manifest["directory"] = serde_json::json!("scrcpy-win64-v4.0");
        }
        std::fs::write(vendor.join(manifest_name), serde_json::to_vec(&manifest)?)?;
        let start = || {
            let (events, _) = EventSender::channel(16);
            ManagedPluginService::new(
                paths.clone(),
                &resources,
                Arc::new(ResourceOccupationCoordinator::default()),
                events,
            )
        };
        let kind = PluginKind::Android;
        assert!(start()?.executable(kind).is_err()); // Manifest alone is not enough.
        std::fs::write(&archive, zip)?;
        let service = start()?;
        let executable = service.executable(kind)?;
        let record = service.record(kind)?;
        assert_eq!(
            record
                .as_ref()
                .and_then(|r| r.package.as_ref())
                .map(|p| p.version.as_str()),
            Some("4.0")
        );
        assert_eq!(std::fs::read(&executable)?, b"fixture");
        drop(service);
        let restarted = start()?;
        assert_eq!(restarted.record(kind)?, record);
        assert_eq!(restarted.executable(kind)?, executable);
        Ok(())
    }

    #[test]
    fn cancellation_during_resource_checks_prevents_installation() -> AppResult<()> {
        use fastcmd_domain::{ResourceGuard, ResourceKind};

        // Simulate cancellation after admission starts but before registration
        // in the service's active installation map.
        struct CancelDuringAdmission(Arc<AtomicBool>);
        impl ResourceGuard for CancelDuringAdmission {
            fn occupation_reason(&self, _: &ResourceKind) -> Option<String> {
                self.0.store(true, Ordering::Release);
                None
            }
        }

        let temp = tempfile::tempdir()?;
        let occupation = Arc::new(ResourceOccupationCoordinator::default());
        let (events, _) = EventSender::channel(16);
        let service = ManagedPluginService::new(
            AppPaths::new(temp.path()),
            &temp.path().join("resources"),
            occupation.clone(),
            events,
        )?;
        let kind = PluginKind::Ffmpeg;
        let plugin = Arc::<AtomicBool>::default();
        occupation.register(Arc::new(CancelDuringAdmission(plugin.clone())));
        let result = service.install_plugin_with_cancel(kind, None, Some(temp.path()), plugin);
        assert!(matches!(result, Err(error) if error.to_string().contains("已取消安装")));
        assert!(!service.cancel_install(kind));
        assert!(!occupation.any_mutating());

        let python = Arc::<AtomicBool>::default();
        occupation.register(Arc::new(CancelDuringAdmission(python.clone())));
        let result = service.python_install_dependencies_with_cancel(&[], python);
        assert!(matches!(result, Err(error) if error.to_string().contains("已取消安装")));
        assert!(!service.python_cancel_install());
        assert!(!occupation.any_mutating());
        Ok(())
    }

    #[test]
    fn active_install_cancel_token_is_removed_on_completion() -> AppResult<()> {
        let temp = tempfile::tempdir()?;
        let occupation = Arc::new(ResourceOccupationCoordinator::default());
        let (events, mut receiver) = EventSender::channel(16);
        let service = ManagedPluginService::new(
            AppPaths::new(temp.path()),
            &temp.path().join("resources"),
            occupation.clone(),
            events,
        )?;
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
