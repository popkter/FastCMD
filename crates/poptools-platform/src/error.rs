use poptools_domain::DomainError;
use std::io;
use thiserror::Error;

#[derive(Debug, Error)]
pub enum PlatformError {
    #[error(transparent)]
    Io(#[from] io::Error),
    #[error("{0} is unavailable on this platform")]
    Unsupported(&'static str),
    #[error("{0}")]
    Operation(String),
}

impl From<PlatformError> for DomainError {
    fn from(value: PlatformError) -> Self {
        match value {
            PlatformError::Io(error) => Self::Io(error),
            other => Self::Io(io::Error::other(other)),
        }
    }
}
