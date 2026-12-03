use std::{fs, path::PathBuf, sync::Mutex};

use poptools_domain::AppPaths;
use tracing_subscriber::EnvFilter;

use crate::InfraError;

/// Install the process-wide subscriber at application startup. RUST_LOG controls the filter.
pub fn init_file_logging(paths: &AppPaths) -> Result<PathBuf, InfraError> {
    fs::create_dir_all(paths.logs_dir())?;
    let path = paths.logs_dir().join("workbench.log");
    let file = fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(&path)?;
    tracing_subscriber::fmt()
        .with_env_filter(
            EnvFilter::try_from_default_env().unwrap_or_else(|_| EnvFilter::new("info")),
        )
        .with_ansi(false)
        .with_writer(Mutex::new(file))
        .try_init()
        .map_err(|err| InfraError::Busy(err.to_string()))?;
    Ok(path)
}
