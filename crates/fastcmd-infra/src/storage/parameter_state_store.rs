use super::atomic_json::AtomicJsonFile;
use crate::InfraError;
use fastcmd_domain::{AppPaths, ParameterStateFile};
use std::{fs, io, path::PathBuf};

pub struct ParameterStateStore {
    path: PathBuf,
    atomic: AtomicJsonFile,
}
impl ParameterStateStore {
    pub fn new(paths: &AppPaths) -> Self {
        Self {
            path: paths.parameter_state_file(),
            atomic: AtomicJsonFile::new(paths.backups_dir()),
        }
    }
    pub fn load(&self) -> Result<ParameterStateFile, InfraError> {
        let bytes = match fs::read(&self.path) {
            Err(e) if e.kind() == io::ErrorKind::NotFound => {
                return Ok(ParameterStateFile::default())
            }
            other => other?,
        };
        match serde_json::from_slice(&bytes) {
            Ok(state) => Ok(state),
            Err(_) => {
                self.atomic.backup(&self.path, "corrupt")?;
                let state = ParameterStateFile::default();
                self.save(&state)?;
                Ok(state)
            }
        }
    }
    pub fn save(&self, state: &ParameterStateFile) -> Result<(), InfraError> {
        self.atomic.write(&self.path, state)
    }
}
