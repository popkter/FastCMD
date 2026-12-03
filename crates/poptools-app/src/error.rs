use thiserror::Error;

#[derive(Debug, Error)]
pub enum AppError {
    #[error(transparent)]
    Domain(#[from] poptools_domain::DomainError),
    #[error(transparent)]
    Platform(#[from] poptools_platform::PlatformError),
    #[error(transparent)]
    Infra(#[from] poptools_infra::InfraError),
    #[error(transparent)]
    Io(#[from] std::io::Error),
    #[error(transparent)]
    Json(#[from] serde_json::Error),
    #[error("resource busy: {0}")]
    Busy(String),
    #[error("not found: {0}")]
    NotFound(String),
    #[error("invalid request: {0}")]
    Invalid(String),
    #[error("conflict: {0}")]
    Conflict(String),
    #[error("service has shut down")]
    Closed,
}

pub type AppResult<T> = Result<T, AppError>;
