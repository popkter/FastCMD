pub mod app_logging;
pub mod app_updater;

pub use app_updater::{
    detect_app_edition, detect_current_edition, download_release, launch_downloaded_update,
    parse_checksum_sidecar, resolve_extracted_payload_dir, PendingUpdateInfo, UpdateRelease,
    GITHUB_REPO, RELEASES_PAGE_URL,
};
