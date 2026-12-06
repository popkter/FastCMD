use crate::{single_path_segment, DomainError};
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum PluginKind {
    Python,
    Android,
    Powershell,
    Ffmpeg,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum RuntimeSourceKind {
    #[default]
    Managed,
    Custom,
    Auto,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum HashAlgorithm {
    #[default]
    Sha256,
    Sha512,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PluginPackage {
    pub version: String,
    pub url: String,
    pub digest: String,
    #[serde(default)]
    pub algorithm: HashAlgorithm,
    #[serde(default)]
    pub inner: String,
}

impl PluginPackage {
    pub fn validate(&self) -> Result<(), DomainError> {
        let length = match self.algorithm {
            HashAlgorithm::Sha256 => 64,
            HashAlgorithm::Sha512 => 128,
        };
        if self.digest.len() != length || !self.digest.bytes().all(|b| b.is_ascii_hexdigit()) {
            return Err(DomainError::Validation(
                "invalid plugin package digest".into(),
            ));
        }
        if !self.inner.is_empty() && !single_path_segment(&self.inner) {
            return Err(DomainError::Path("invalid inner package directory".into()));
        }
        if self.version.trim().is_empty() || self.url.trim().is_empty() {
            return Err(DomainError::Validation(
                "missing plugin version or URL".into(),
            ));
        }
        Ok(())
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(try_from = "InstallFields")]
pub struct PluginInstallRecord {
    pub removed: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub directory: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub package: Option<PluginPackage>,
}

#[derive(Deserialize)]
struct InstallFields {
    #[serde(default)]
    removed: bool,
    directory: Option<String>,
    package: Option<PluginPackage>,
}

impl TryFrom<InstallFields> for PluginInstallRecord {
    type Error = DomainError;

    fn try_from(fields: InstallFields) -> Result<Self, Self::Error> {
        let record = Self {
            removed: fields.removed,
            directory: fields.directory,
            package: fields.package,
        };
        record.validate()?;
        Ok(record)
    }
}

impl PluginInstallRecord {
    pub fn validate(&self) -> Result<(), DomainError> {
        if self.removed && (self.directory.is_some() || self.package.is_some()) {
            return Err(DomainError::Validation(
                "removed plugin has active installation metadata".into(),
            ));
        }
        if self
            .directory
            .as_deref()
            .is_some_and(|dir| !single_path_segment(dir))
        {
            return Err(DomainError::Path(
                "invalid plugin installation directory".into(),
            ));
        }
        if let Some(package) = &self.package {
            package.validate()?;
        }
        Ok(())
    }
}
