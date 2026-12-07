//! Workspace layout, persisted models, pure policies and adapter contracts for FastCmd.

pub mod error;
pub mod models;
pub mod paths;
pub mod policies;
pub mod ports;

pub use error::DomainError;
pub use models::{config::*, plugin::*, terminal::*, tool::*, update::*};
pub use paths::{platform_key, single_path_segment, AppPaths};
pub use policies::{adb_detection::*, concurrency::*, parameter_state::*, parameter_templates::*};
pub use ports::*;
