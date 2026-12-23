use fastcmd_domain::DomainError;
use fastcmd_platform::PlatformError;
use thiserror::Error;

/// Result alias shared by the infra adapters.
pub type InfraResult<T> = Result<T, InfraError>;

#[derive(Debug, Error)]
pub enum InfraError {
    #[error(transparent)]
    Io(#[from] std::io::Error),
    #[error(transparent)]
    Json(#[from] serde_json::Error),
    #[error(transparent)]
    Domain(#[from] DomainError),
    #[error(transparent)]
    Platform(#[from] PlatformError),
    #[error(transparent)]
    Http(#[from] reqwest::Error),
    #[error("invalid data: {0}")]
    Invalid(String),
    #[error("resource is busy: {0}")]
    Busy(String),
    #[error("process timed out")]
    Timeout,
}

impl From<InfraError> for DomainError {
    fn from(error: InfraError) -> Self {
        match error {
            InfraError::Domain(source) => source,
            InfraError::Io(source) => Self::Io(source),
            InfraError::Json(source) => Self::Validation(source.to_string()),
            InfraError::Invalid(message) => Self::Validation(message),
            other => Self::Io(std::io::Error::other(other)),
        }
    }
}
