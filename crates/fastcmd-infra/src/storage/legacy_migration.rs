use crate::InfraError;
use std::{
    ffi::OsStr,
    fs,
    io::{self, Write},
    path::Path,
};

const MARKER: &str = ".migrated_from_poptools";
const FILES: &[&str] = &["config.json", "video-preview.json"];
const DIRECTORIES: &[&str] = &["tools", "scripts", "themes", "backups"];

pub fn migrate_default_legacy_data_if_needed(target_dir: &Path) -> Result<bool, InfraError> {
    if target_dir.file_name() != Some(OsStr::new("FastCmd")) {
        return Ok(false);
    }
    match target_dir.parent().map(|parent| parent.join("PopTools")) {
        Some(legacy_dir) if legacy_dir != target_dir => {
            migrate_legacy_poptools_data(target_dir, &legacy_dir)
        }
        _ => Ok(false),
    }
}

/// Copy only persistent user data, keeping the original workspace and any
/// existing destination files intact. Never follow links in the copied tree.
pub fn migrate_legacy_poptools_data(
    target_dir: &Path,
    legacy_dir: &Path,
) -> Result<bool, InfraError> {
    for name in [MARKER, "config.json", "tools"] {
        if target_dir.join(name).exists() {
            return Ok(false);
        }
    }
    if !legacy_dir.is_dir()
        || !FILES.iter().any(|name| legacy_dir.join(name).is_file())
            && !DIRECTORIES
                .iter()
                .any(|name| legacy_dir.join(name).is_dir())
    {
        return Ok(false);
    }

    let legacy_root = legacy_dir.canonicalize()?;
    // Guard explicit callers against aliases or destinations inside the source.
    for ancestor in target_dir.ancestors() {
        if let Ok(resolved) = ancestor.canonicalize() {
            if resolved.starts_with(&legacy_root) {
                return Ok(false);
            }
            break;
        }
    }

    fs::create_dir_all(target_dir)?;
    // Serialize concurrent first-run attempts, then recheck the guards.
    let _lock = super::lock_directory(target_dir, ".migration.lock")?;
    if [MARKER, "config.json", "tools"]
        .iter()
        .any(|name| target_dir.join(name).exists())
    {
        return Ok(false);
    }

    for name in FILES {
        if let Some(kind) = entry_type(&legacy_dir.join(name))? {
            if kind.is_file() {
                copy_file(&legacy_dir.join(name), &target_dir.join(name))?;
            }
        }
    }
    for name in DIRECTORIES {
        if let Some(kind) = entry_type(&legacy_dir.join(name))? {
            if kind.is_dir() {
                copy_directory(&legacy_dir.join(name), &target_dir.join(name))?;
            }
        }
    }
    fs::write(
        target_dir.join(MARKER),
        "Migrated persistent PopTools data to FastCmd.\n",
    )?;
    Ok(true)
}

fn entry_type(path: &Path) -> io::Result<Option<fs::FileType>> {
    match fs::symlink_metadata(path) {
        Ok(metadata) => Ok(Some(metadata.file_type())),
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(None),
        Err(error) => Err(error),
    }
}

fn copy_file(source: &Path, destination: &Path) -> io::Result<()> {
    if entry_type(destination)?.is_some() {
        return Ok(());
    }
    let parent = destination
        .parent()
        .ok_or_else(|| io::Error::other("missing destination parent"))?;
    let mut temporary = tempfile::NamedTempFile::new_in(parent)?;
    io::copy(&mut fs::File::open(source)?, &mut temporary)?;
    temporary.flush()?;
    match temporary.persist_noclobber(destination) {
        Ok(_) => Ok(()),
        Err(error) if error.error.kind() == io::ErrorKind::AlreadyExists => Ok(()),
        Err(error) => Err(error.error),
    }
}

fn copy_directory(source: &Path, destination: &Path) -> io::Result<()> {
    match entry_type(destination)? {
        Some(kind) if !kind.is_dir() => return Ok(()),
        Some(_) => {}
        None => fs::create_dir(destination)?,
    }
    for entry in fs::read_dir(source)? {
        let entry = entry?;
        let name = entry.file_name();
        if name
            .to_string_lossy()
            .to_ascii_lowercase()
            .ends_with(".lock")
        {
            continue;
        }
        let target = destination.join(&name);
        let kind = entry.file_type()?;
        if kind.is_dir() {
            copy_directory(&entry.path(), &target)?;
        } else if kind.is_file() {
            copy_file(&entry.path(), &target)?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn migrates_only_persistent_data_and_is_idempotent() -> Result<(), InfraError> {
        let temp = tempfile::tempdir()?;
        let legacy = temp.path().join("PopTools");
        let target = temp.path().join("FastCmd");
        fs::create_dir_all(&legacy)?;
        for name in FILES {
            fs::write(legacy.join(name), name)?;
        }
        for name in DIRECTORIES {
            let nested = legacy.join(name).join("nested");
            fs::create_dir_all(&nested)?;
            fs::write(nested.join("data.txt"), name)?;
            fs::write(nested.join("data.lock"), "lock")?;
        }
        let excluded = [
            "logs",
            "video-preview-cache",
            "updates",
            "jira_feishu",
            "plugins",
            "python",
            "runtime",
            "泡泡cache",
            "outputs",
        ];
        for name in excluded {
            fs::create_dir(legacy.join(name))?;
            fs::write(legacy.join(name).join("old"), "old")?;
        }
        assert!(migrate_default_legacy_data_if_needed(&target)?);
        for name in FILES {
            assert_eq!(fs::read_to_string(target.join(name))?, *name);
            assert_eq!(fs::read_to_string(legacy.join(name))?, *name);
        }
        for name in DIRECTORIES {
            let relative = Path::new(name).join("nested");
            assert_eq!(
                fs::read_to_string(target.join(&relative).join("data.txt"))?,
                *name
            );
            assert!(!target.join(&relative).join("data.lock").exists());
            assert!(legacy.join(&relative).join("data.lock").exists());
        }
        for name in excluded {
            assert!(!target.join(name).exists());
            assert!(legacy.join(name).join("old").exists());
        }
        assert!(fs::read_to_string(target.join(MARKER))?.contains("PopTools"));
        fs::write(target.join("config.json"), "new config")?;
        assert!(!migrate_default_legacy_data_if_needed(&target)?);
        assert_eq!(
            fs::read_to_string(target.join("config.json"))?,
            "new config"
        );
        Ok(())
    }

    #[test]
    fn refuses_initialized_target_and_empty_or_missing_source() -> Result<(), InfraError> {
        let temp = tempfile::tempdir()?;
        let legacy = temp.path().join("PopTools");
        assert!(!migrate_default_legacy_data_if_needed(
            &temp.path().join("FastCmd")
        )?);
        fs::create_dir(&legacy)?;
        fs::create_dir(legacy.join("logs"))?;
        assert!(!migrate_default_legacy_data_if_needed(
            &temp.path().join("FastCmd")
        )?);
        fs::write(legacy.join("video-preview.json"), "legacy")?;
        for name in [MARKER, "config.json", "tools"] {
            let target = temp.path().join(name);
            fs::create_dir(&target)?;
            if name == "tools" {
                fs::create_dir(target.join(name))?;
            } else {
                fs::write(target.join(name), "existing")?;
            }
            assert!(!migrate_legacy_poptools_data(&target, &legacy)?);
            assert!(!target.join("video-preview.json").exists());
        }
        let other = temp.path().join("Custom");
        assert!(!migrate_default_legacy_data_if_needed(&other)?);
        assert!(!other.exists());
        assert!(!migrate_legacy_poptools_data(&legacy, &legacy)?);
        assert!(!migrate_legacy_poptools_data(
            &legacy.join("child"),
            &legacy
        )?);
        Ok(())
    }

    #[test]
    fn preserves_existing_files_and_marker_prevents_repeat_without_config_or_tools(
    ) -> Result<(), InfraError> {
        let temp = tempfile::tempdir()?;
        let source = temp.path().join("PopTools");
        let target = temp.path().join("FastCmd");
        fs::create_dir_all(source.join("scripts"))?;
        fs::create_dir_all(target.join("scripts"))?;
        fs::write(source.join("scripts/script.ps1"), "legacy")?;
        fs::write(target.join("scripts/script.ps1"), "existing")?;
        assert!(migrate_legacy_poptools_data(&target, &source)?);
        assert_eq!(
            fs::read_to_string(target.join("scripts/script.ps1"))?,
            "existing"
        );
        fs::write(source.join("scripts/new.ps1"), "new")?;
        assert!(!migrate_legacy_poptools_data(&target, &source)?);
        assert!(!target.join("scripts/new.ps1").exists());
        Ok(())
    }
}
