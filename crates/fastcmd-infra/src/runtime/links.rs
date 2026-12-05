use std::path::{Path, PathBuf};

use crate::InfraError;

/// Translate a resolved source link into a relative link that still names the
/// same member when the whole tree is copied or moved. Inputs are canonical.
pub(super) fn link_within_tree(
    root: &Path,
    parent: &Path,
    target: &Path,
    output: &Path,
) -> Result<(), InfraError> {
    if !parent.starts_with(root) || !target.starts_with(root) {
        return Err(InfraError::Invalid("link escapes the runtime tree".into()));
    }
    let common = parent
        .ancestors()
        .find(|base| target.starts_with(base))
        .ok_or_else(|| InfraError::Invalid("link has no common root".into()))?;
    let mut relative = PathBuf::from(".");
    for _ in parent
        .strip_prefix(common)
        .map_err(std::io::Error::other)?
        .components()
    {
        relative.push("..");
    }
    relative.push(target.strip_prefix(common).map_err(std::io::Error::other)?);
    #[cfg(unix)]
    std::os::unix::fs::symlink(relative, output)?;
    #[cfg(windows)]
    if target.is_dir() {
        std::os::windows::fs::symlink_dir(relative, output)?;
    } else {
        std::os::windows::fs::symlink_file(relative, output)?;
    }
    Ok(())
}
