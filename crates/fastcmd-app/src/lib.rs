//! Desktop-independent application services for FastCmd.
pub mod backup_service;
pub mod console_buffer;
pub mod container;
pub mod error;
pub mod events;
pub mod execution;
pub mod features;
pub mod lifecycle;
pub mod media_runtime;
pub mod occupation;
pub mod plugins;
pub mod preset_registry;
mod runtime_env_vars;
pub mod updater;
mod utf8;

pub use backup_service::WorkspaceBackupService;
pub use console_buffer::{ConsoleDelta, ConsoleLine, ConsoleRingBuffer};
pub use container::ApplicationContainer;
pub use error::{AppError, AppResult};
pub use events::{AppEvent, EventSender};
pub use execution::ExecutionCoordinator;
pub use features::{
    floating_launcher::FloatingLauncherService,
    parameter_state::ParameterStateService,
    recording::AndroidRecordingService,
    scripts::{ScriptCatalogService, ToolAnalysisService},
    terminal::TerminalSessionManager,
    video_preview::VideoPreviewService,
};
pub use lifecycle::{LifecycleManager, ShutdownHook, ShutdownPhase};
pub use media_runtime::MediaRuntimeService;
pub use occupation::{MutationGuard, ResourceOccupationCoordinator};
pub use plugins::ManagedPluginService;
pub use preset_registry::{PresetDescriptor, PresetRegistry};
pub use updater::UpdateService;
