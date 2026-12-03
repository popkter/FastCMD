use std::{
    fs, io,
    path::{Path, PathBuf},
};

use poptools_domain::{
    AppPaths, DomainError, ToolDefinition, ToolOrigin, ToolRepository, ToolSection,
};

use super::{atomic_json::AtomicJsonFile, lock_directory};
use crate::InfraError;

pub struct JsonToolRepository {
    paths: AppPaths,
    files: AtomicJsonFile,
}

impl JsonToolRepository {
    pub fn new(paths: AppPaths) -> Self {
        Self {
            files: AtomicJsonFile::new(paths.backups_dir()),
            paths,
        }
    }

    /// Serialize application operations spanning tools, scripts and config across
    /// workspace instances. The lock stays outside the replaceable tools tree.
    pub fn lock_workspace(&self) -> io::Result<fs::File> {
        lock_directory(self.paths.data_dir(), ".workspace.lock")
    }

    pub fn contains_custom_file(&self, id: &str) -> Result<bool, DomainError> {
        Ok(Self::target(self.paths.custom_tools_dir(), id)?.try_exists()?)
    }

    fn remove(&self, path: &Path, reason: &str) -> Result<bool, InfraError> {
        if self.files.backup(path, reason)?.is_none() {
            return Ok(false);
        }
        fs::remove_file(path)?;
        Ok(true)
    }

    fn load_directory(
        &self,
        dir: &Path,
        custom: bool,
        tools: &mut Vec<ToolDefinition>,
    ) -> Result<(), InfraError> {
        let entries = match fs::read_dir(dir) {
            Err(err) if err.kind() == io::ErrorKind::NotFound => return Ok(()),
            other => other?,
        };
        let mut files = Vec::new();
        for entry in entries {
            let entry = entry?;
            let path = entry.path();
            if entry.file_type()?.is_file() && path.extension().is_some_and(|ext| ext == "json") {
                files.push(path);
            }
        }
        files.sort();
        // Quarantine invalid definitions before resolving legacy filename conflicts.
        let mut valid = Vec::new();
        for path in files {
            let bytes = match fs::read(&path) {
                Ok(bytes) => bytes,
                Err(error) => {
                    tracing::warn!(%error, path = %path.display(), "could not read user tool");
                    continue;
                }
            };
            match serde_json::from_slice::<ToolDefinition>(&bytes) {
                Ok(tool) => valid.push((path, tool)),
                Err(error) => {
                    tracing::warn!(%error, path = %path.display(), "invalid user tool");
                    if let Err(error) = self.remove(&path, "invalid") {
                        tracing::warn!(%error, path = %path.display(), "could not quarantine user tool");
                    }
                }
            }
        }
        for (path, mut tool) in valid {
            if custom {
                tool.origin = ToolOrigin::Custom;
                tool.section = ToolSection::Custom;
                tool.editable = true;
            } else {
                tool.origin = ToolOrigin::Override;
            }
            let canonical = dir.join(format!("{}.json", tool.id));
            if canonical != path {
                if !canonical.try_exists()? {
                    self.files.write(&canonical, &tool)?;
                    fs::remove_file(&path)?;
                } else if canonical.canonicalize()? != path.canonicalize()? {
                    self.remove(&path, "legacy-conflict")?;
                    continue;
                }
            }
            tools.push(tool);
        }
        Ok(())
    }

    fn target(dir: PathBuf, id: &str) -> Result<PathBuf, DomainError> {
        ToolDefinition::validate_id(id)?;
        Ok(dir.join(format!("{id}.json")))
    }
}

impl ToolRepository for JsonToolRepository {
    fn list_tools(&self) -> Result<Vec<ToolDefinition>, DomainError> {
        let _lock = lock_directory(&self.paths.tools_dir(), ".tools.lock")?;
        let mut tools = Vec::new();
        self.load_directory(&self.paths.override_tools_dir(), false, &mut tools)?;
        self.load_directory(&self.paths.custom_tools_dir(), true, &mut tools)?;
        Ok(tools)
    }

    fn save_tool(&self, tool: &ToolDefinition) -> Result<(), DomainError> {
        tool.validate()?;
        let _lock = lock_directory(&self.paths.tools_dir(), ".tools.lock")?;
        let dir = if tool.origin == ToolOrigin::Custom {
            self.paths.custom_tools_dir()
        } else {
            self.paths.override_tools_dir()
        };
        Ok(self
            .files
            .write(&dir.join(format!("{}.json", tool.id)), tool)?)
    }

    fn remove_override(&self, tool_id: &str) -> Result<bool, DomainError> {
        let path = Self::target(self.paths.override_tools_dir(), tool_id)?;
        let _lock = lock_directory(&self.paths.tools_dir(), ".tools.lock")?;
        Ok(self.remove(&path, "reset")?)
    }

    fn delete_tool(&self, tool_id: &str) -> Result<bool, DomainError> {
        let path = Self::target(self.paths.custom_tools_dir(), tool_id)?;
        let _lock = lock_directory(&self.paths.tools_dir(), ".tools.lock")?;
        if !path.try_exists()? {
            return Ok(false);
        }
        // Remove the stale override first. A failed deletion can then be retried
        // without resurrecting the old override in place of the custom tool.
        self.remove(
            &self
                .paths
                .override_tools_dir()
                .join(format!("{tool_id}.json")),
            "stale-override",
        )?;
        Ok(self.remove(&path, "deleted")?)
    }
}
