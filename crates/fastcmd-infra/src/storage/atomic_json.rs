use std::{
    fs::{self, File},
    io::{self, BufWriter, Write},
    path::{Path, PathBuf},
    time::{SystemTime, UNIX_EPOCH},
};

use serde::Serialize;
use tempfile::{Builder, NamedTempFile};

use crate::InfraError;

pub struct AtomicJsonFile {
    backups_dir: PathBuf,
}

impl AtomicJsonFile {
    pub fn new(backups_dir: impl Into<PathBuf>) -> Self {
        Self {
            backups_dir: backups_dir.into(),
        }
    }

    pub fn write<T: Serialize>(&self, target: &Path, value: &T) -> Result<(), InfraError> {
        Self::write_at(target, value)
    }

    /// Sync the entire replacement before publishing it on the same filesystem.
    pub fn write_at<T: Serialize>(target: &Path, value: &T) -> Result<(), InfraError> {
        let parent = target
            .parent()
            .filter(|p| !p.as_os_str().is_empty())
            .unwrap_or(Path::new("."));
        fs::create_dir_all(parent)?;
        let mut temporary = NamedTempFile::new_in(parent)?;
        {
            let mut writer = BufWriter::new(temporary.as_file_mut());
            serde_json::to_writer_pretty(&mut writer, value)?;
            writer.write_all(b"\n")?;
            writer.flush()?;
        }
        temporary.as_file().sync_all()?;
        temporary.persist(target).map_err(|err| err.error)?;
        #[cfg(unix)]
        File::open(parent)?.sync_all()?;
        Ok(())
    }

    pub fn backup(&self, target: &Path, reason: &str) -> Result<Option<PathBuf>, InfraError> {
        if reason.is_empty()
            || !reason
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b == b'-')
        {
            return Err(InfraError::Invalid("invalid backup suffix".into()));
        }
        let mut source = match File::open(target) {
            Err(err) if err.kind() == io::ErrorKind::NotFound => return Ok(None),
            other => other?,
        };
        let name = target
            .file_name()
            .ok_or_else(|| InfraError::Invalid("missing backup source name".into()))?;
        fs::create_dir_all(&self.backups_dir)?;
        let timestamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_err(io::Error::other)?
            .as_micros();
        let mut backup = Builder::new()
            .prefix(&format!("{}.{timestamp}.", name.to_string_lossy()))
            .suffix(&format!(".{reason}"))
            .tempfile_in(&self.backups_dir)?;
        io::copy(&mut source, backup.as_file_mut())?;
        backup.as_file().sync_all()?;
        let (_, path) = backup.keep().map_err(|err| err.error)?;
        #[cfg(unix)]
        File::open(&self.backups_dir)?.sync_all()?;
        Ok(Some(path))
    }
}
