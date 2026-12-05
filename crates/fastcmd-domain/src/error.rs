use thiserror::Error;

/// Errors at the boundary between persisted data and domain operations.
#[derive(Debug, Error)]
pub enum DomainError {
    #[error("invalid value: {0}")]
    Validation(String),
    #[error("invalid parameter template: {0}")]
    Template(String),
    #[error("cannot migrate persisted data: {0}")]
    Migration(String),
    #[error("invalid workspace path or platform: {0}")]
    Path(String),
    #[error("repository I/O: {0}")]
    Io(#[from] std::io::Error),
}
