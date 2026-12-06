use crate::{
    execution::ExecutionServices,
    features::{
        floating_launcher::FloatingLauncherService,
        recording::AndroidRecordingService,
        scripts::{ScriptCatalogService, ToolAnalysisService, WorkspaceCatalog},
        terminal::TerminalSessionManager,
        video_preview::VideoPreviewService,
    },
    *,
};
use fastcmd_domain::AppPaths;
use fastcmd_infra::{
    desktop::theme_catalog::ThemeCatalog,
    media::{MediaRuntimeResolver, VideoEngine},
    runtime::{background_process::BackgroundProcess, runtime_environment::RuntimeEnvironment},
    storage::{
        config_repository::JsonConfigRepository,
        legacy_migration::migrate_default_legacy_data_if_needed,
    },
};
use fastcmd_platform::{create_platform_integration, PlatformIntegration};
use std::{future::Future, path::Path, sync::Arc};

pub struct ApplicationContainer {
    pub paths: AppPaths,
    resources: std::path::PathBuf,
    pub android: fastcmd_infra::android::AdbDeviceService,
    pub platform: Arc<dyn PlatformIntegration>,
    pub config_repo: Arc<JsonConfigRepository>,
    pub tool_registry: Arc<WorkspaceCatalog>,
    pub theme_catalog: Arc<ThemeCatalog>,
    pub plugin_service: Arc<ManagedPluginService>,
    pub runtime_env: Arc<RuntimeEnvironment>,
    pub media_runtime: Arc<MediaRuntimeService>,
    pub occupation: Arc<ResourceOccupationCoordinator>,
    pub lifecycle: Arc<LifecycleManager>,
    pub preset_registry: Arc<PresetRegistry>,
    pub console: Arc<ConsoleRingBuffer>,
    pub execution: Arc<ExecutionCoordinator>,
    pub scripts: Arc<ScriptCatalogService>,
    pub terminal: Arc<TerminalSessionManager>,
    pub video_preview: Arc<VideoPreviewService>,
    pub recording: Arc<AndroidRecordingService>,
    pub launcher: Arc<FloatingLauncherService>,
    pub backup: Arc<WorkspaceBackupService>,
    pub updater: Arc<UpdateService>,
    pub events: EventSender,
}
impl ApplicationContainer {
    pub fn user_guide(&self) -> AppResult<serde_json::Value> {
        let guide = std::fs::File::open(self.resources.join("help/guide.json"))?;
        Ok(serde_json::from_reader(guide)?)
    }

    pub fn new(paths: AppPaths, resources: &Path) -> AppResult<Self> {
        Self::with_platform(paths, resources, create_platform_integration())
    }
    pub fn with_platform(
        paths: AppPaths,
        resources: &Path,
        platform: Arc<dyn PlatformIntegration>,
    ) -> AppResult<Self> {
        if let Err(error) = migrate_default_legacy_data_if_needed(paths.data_dir()) {
            tracing::warn!(%error, "failed to migrate legacy PopTools data");
        }
        paths.ensure()?;
        let events = tokio::sync::broadcast::channel(256).0;
        let config_repo = Arc::new(JsonConfigRepository::new(paths.clone()));
        let tool_registry = Arc::new(WorkspaceCatalog::load(&paths, resources.join("tools"))?);
        let theme_catalog = Arc::new(ThemeCatalog::load(&resources.join("themes"), &paths)?);
        let terminator = platform.clone().process_terminator();
        let runtime_env = Arc::new(RuntimeEnvironment::new(paths.clone(), terminator.clone()));
        let occupation = Arc::new(ResourceOccupationCoordinator::default());
        let plugin_service = Arc::new(ManagedPluginService::new(
            paths.clone(),
            resources,
            occupation.clone(),
            events.clone(),
        )?);
        let preset_registry = Arc::new(PresetRegistry::default());
        let console = Arc::new(ConsoleRingBuffer::with_events(10_000, events.clone()));
        let analysis = Arc::new(ToolAnalysisService::new(paths.clone()));
        let services = ExecutionServices {
            paths: paths.clone(),
            config: config_repo.clone(),
            runtime: runtime_env.clone(),
            runner: BackgroundProcess::new(terminator.clone()),
            occupation: Arc::downgrade(&occupation),
            events: events.clone(),
        };
        let scripts = Arc::new(ScriptCatalogService::new(
            tool_registry.clone(),
            config_repo.clone(),
            analysis,
        ));
        let execution = Arc::new(ExecutionCoordinator::new(
            services,
            console.clone(),
            scripts.clone(),
        ));
        let terminal = Arc::new(TerminalSessionManager::new(
            config_repo.clone(),
            runtime_env.clone(),
            Arc::downgrade(&occupation),
            events.clone(),
        )?);
        // Source checkouts can explicitly use test tools; distributed editions
        // require the user's optional managed video plugin.
        let source_checkout = resources.parent().is_some_and(|root| {
            root.join("Cargo.toml").is_file()
                && root.join("crates/fastcmd-infra/Cargo.toml").is_file()
        });
        let media_resolver = Arc::new(if source_checkout {
            MediaRuntimeResolver::development(paths.clone(), resources)
        } else {
            MediaRuntimeResolver::managed(paths.clone())
        });
        let media_runtime = Arc::new(MediaRuntimeService::new(
            media_resolver.clone(),
            Arc::downgrade(&occupation),
        ));
        let video_preview = Arc::new(
            VideoPreviewService::new(
                &paths,
                VideoEngine::new(media_resolver, BackgroundProcess::new(terminator.clone())),
                events.clone(),
            )?
            .with_media_runtime(media_runtime.clone()),
        );
        let recording = Arc::new(AndroidRecordingService::new(
            paths.clone(),
            runtime_env.clone(),
            config_repo.clone(),
            terminator,
            Arc::downgrade(&occupation),
            events.clone(),
        ));
        let launcher = Arc::new(FloatingLauncherService::new(
            &*platform,
            config_repo.clone(),
            events.clone(),
        )?);
        let backup = Arc::new(WorkspaceBackupService::new(
            paths.clone(),
            tool_registry.clone(),
        ));
        let updater = Arc::new(UpdateService::new(
            paths.clone(),
            config_repo.clone(),
            events.clone(),
        )?);
        occupation.register(execution.clone());
        occupation.register(terminal.clone());
        occupation.register(recording.clone());
        occupation.register(media_runtime.clone());
        let lifecycle = Arc::new(LifecycleManager::default());
        register(&lifecycle, ShutdownPhase::Ui, &launcher, |s| async move {
            s.shutdown()
        })?;
        register(
            &lifecycle,
            ShutdownPhase::Workloads,
            &execution,
            |s| async move { s.shutdown().await },
        )?;
        register(
            &lifecycle,
            ShutdownPhase::Workloads,
            &recording,
            |s| async move { s.shutdown().await },
        )?;
        register(
            &lifecycle,
            ShutdownPhase::Workloads,
            &terminal,
            |s| async move { s.shutdown() },
        )?;
        register(
            &lifecycle,
            ShutdownPhase::Workers,
            &video_preview,
            |s| async move { s.shutdown().await },
        )?;
        register(
            &lifecycle,
            ShutdownPhase::Infrastructure,
            &updater,
            |s| async move { s.shutdown().await },
        )?;
        register(
            &lifecycle,
            ShutdownPhase::Infrastructure,
            &occupation,
            |s| async move { s.shutdown().await },
        )?;
        Ok(Self {
            resources: resources.to_owned(),
            android: fastcmd_infra::android::AdbDeviceService::new(runtime_env.clone()),
            paths,
            platform,
            config_repo,
            tool_registry,
            theme_catalog,
            plugin_service,
            runtime_env,
            media_runtime,
            occupation,
            lifecycle,
            preset_registry,
            console,
            execution,
            scripts,
            terminal,
            video_preview,
            recording,
            launcher,
            backup,
            updater,
            events,
        })
    }
}
fn register<T, F, Fut>(
    lifecycle: &LifecycleManager,
    phase: ShutdownPhase,
    service: &Arc<T>,
    shutdown: F,
) -> AppResult<()>
where
    T: Send + Sync + 'static,
    F: Fn(Arc<T>) -> Fut + Send + Sync + 'static,
    Fut: Future<Output = ()> + Send + 'static,
{
    let service = service.clone();
    lifecycle.register(phase, Box::new(move || Box::pin(shutdown(service.clone()))))
}
