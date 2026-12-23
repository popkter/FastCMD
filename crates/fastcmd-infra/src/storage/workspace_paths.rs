//! Environment-driven workspace resolution and directory creation.
//!
//! The domain `AppPaths` value stays a pure, immutable snapshot; this module
//! owns the environment probing and filesystem side effects that produce and
//! materialize it.

use crate::error::{InfraError, InfraResult};
use fastcmd_domain::AppPaths;
use std::{env, fs, io};

/// Resolve the application workspace from the process environment.
///
/// A non-empty `FASTCMD_DATA_DIR` (checked first) or `POPTOOLS_DATA_DIR`
/// overrides the default per-user location
/// (`directories::BaseDirs::data_local_dir()` joined with `FastCmd`).
pub fn resolve_app_paths_from_environment() -> InfraResult<AppPaths> {
    if let Some(path) = ["FASTCMD_DATA_DIR", "POPTOOLS_DATA_DIR"]
        .into_iter()
        .find_map(|name| env::var_os(name).filter(|value| !value.is_empty()))
    {
        return Ok(AppPaths::new(path));
    }
    let dirs = directories::BaseDirs::new().ok_or_else(|| {
        InfraError::Domain(fastcmd_domain::DomainError::Path(
            "could not locate the user's application data directory".into(),
        ))
    })?;
    Ok(AppPaths::new(dirs.data_local_dir().join("FastCmd")))
}

/// Idempotently create the workspace directories, including missing parents.
///
/// Existing files are never touched; passing a workspace whose root is a
/// regular file fails with the underlying `io::Error`.
pub fn ensure_app_paths(paths: &AppPaths) -> io::Result<()> {
    for dir in paths.required_directories() {
        fs::create_dir_all(dir)?;
    }
    Ok(())
}
