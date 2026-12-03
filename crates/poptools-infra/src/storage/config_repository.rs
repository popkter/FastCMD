use std::{
    fs::File,
    io::{self, Read},
    sync::Mutex,
    time::SystemTime,
};

use poptools_domain::{AppConfigSchema, AppPaths, ConfigRepository, DomainError};
use serde_json::Value;

use super::{atomic_json::AtomicJsonFile, lock_directory};
use crate::InfraError;

#[derive(Clone, Copy, PartialEq, Eq)]
struct Signature {
    modified: SystemTime,
    len: u64,
}

struct Snapshot {
    signature: Signature,
    config: AppConfigSchema,
}

pub struct JsonConfigRepository {
    paths: AppPaths,
    files: AtomicJsonFile,
    snapshot: Mutex<Option<Snapshot>>,
}

impl JsonConfigRepository {
    pub fn new(paths: AppPaths) -> Self {
        Self {
            files: AtomicJsonFile::new(paths.backups_dir()),
            paths,
            snapshot: Mutex::new(None),
        }
    }

    fn load_locked(&self) -> Result<AppConfigSchema, InfraError> {
        let path = self.paths.config_file();
        let mut file = match File::open(&path) {
            Err(err) if err.kind() == io::ErrorKind::NotFound => {
                let config = AppConfigSchema::default();
                self.save_locked(&config)?;
                return Ok(config);
            }
            other => other?,
        };
        let metadata = file.metadata()?;
        let signature = Signature {
            modified: metadata.modified()?,
            len: metadata.len(),
        };
        if let Some(cached) = self
            .snapshot
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
        {
            if cached.signature == signature {
                return Ok(cached.config.clone());
            }
        }
        // Read errors belong to the filesystem. Only successfully read, invalid
        // data should trigger replacement with defaults.
        let mut bytes = Vec::new();
        file.read_to_end(&mut bytes)?;
        drop(file);
        let parsed = serde_json::from_slice::<Value>(&bytes)
            .map_err(InfraError::from)
            .and_then(|doc| {
                let migrated = doc.get("schema_version").and_then(Value::as_u64) != Some(2);
                Ok((AppConfigSchema::from_json_value(doc)?, migrated))
            });
        match parsed {
            Ok((config, false)) => {
                *self.snapshot.lock().unwrap_or_else(|e| e.into_inner()) = Some(Snapshot {
                    signature,
                    config: config.clone(),
                });
                Ok(config)
            }
            Ok((config, true)) => {
                self.files.backup(&path, "v1")?;
                self.save_locked(&config)?;
                Ok(config)
            }
            Err(error) => {
                tracing::warn!(%error, path = %path.display(), "backing up unreadable configuration");
                self.files.backup(&path, "corrupt")?;
                let config = AppConfigSchema::default();
                self.save_locked(&config)?;
                Ok(config)
            }
        }
    }

    fn save_locked(&self, config: &AppConfigSchema) -> Result<(), InfraError> {
        self.files.write(&self.paths.config_file(), config)?;
        // The next load derives both contents and signature from the same open file.
        *self.snapshot.lock().unwrap_or_else(|e| e.into_inner()) = None;
        Ok(())
    }

    pub fn update(&self, edit: impl FnOnce(&mut AppConfigSchema)) -> Result<(), DomainError> {
        let _lock = lock_directory(self.paths.data_dir(), ".config.lock")?;
        let mut config = self.load_locked()?;
        edit(&mut config);
        Ok(self.save_locked(&config)?)
    }
}

impl ConfigRepository for JsonConfigRepository {
    fn load(&self) -> Result<AppConfigSchema, DomainError> {
        let _lock = lock_directory(self.paths.data_dir(), ".config.lock")?;
        Ok(self.load_locked()?)
    }

    fn save(&self, config: &AppConfigSchema) -> Result<(), DomainError> {
        let _lock = lock_directory(self.paths.data_dir(), ".config.lock")?;
        Ok(self.save_locked(config)?)
    }
}
