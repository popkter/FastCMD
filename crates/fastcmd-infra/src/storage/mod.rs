pub mod atomic_json;
pub mod config_repository;
pub mod custom_tool_transfer;
pub mod json_tool_repository;
pub mod legacy_migration;
pub mod parameter_state_store;
pub mod tool_registry;
pub mod workspace_paths;

use std::{
    fs::{self, File},
    io,
    path::Path,
};

/// Keep a stable lock file across atomic replacements of the protected JSON files.
fn lock_directory(directory: &Path, name: &str) -> io::Result<File> {
    fs::create_dir_all(directory)?;
    let lock = File::options()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .open(directory.join(name))?;
    fs2::FileExt::lock_exclusive(&lock)?;
    Ok(lock)
}
