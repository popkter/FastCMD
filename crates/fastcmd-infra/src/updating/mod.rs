pub mod app_logging;
pub mod app_updater;

pub use app_updater::{download_release, launch_downloaded_update, UpdateRelease};
