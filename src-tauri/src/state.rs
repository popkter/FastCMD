use poptools_app::{AppError, ApplicationContainer};
use poptools_domain::DomainError;
use poptools_infra::InfraError;
use poptools_platform::PlatformError;
use serde::Serialize;
use std::sync::Arc;

pub struct AppState {
    pub container: Arc<ApplicationContainer>,
}

#[derive(Debug, Serialize)]
pub struct CommandError {
    pub code: &'static str,
    pub message: String,
}

impl From<AppError> for CommandError {
    fn from(error: AppError) -> Self {
        let code = match error {
            AppError::Domain(_) => "domain",
            AppError::Platform(_) => "platform",
            AppError::Infra(_) => "infra",
            AppError::Io(_) => "io",
            AppError::Json(_) => "json",
            AppError::Busy(_) => "busy",
            AppError::NotFound(_) => "not_found",
            AppError::Invalid(_) => "invalid",
            AppError::Conflict(_) => "conflict",
            AppError::Closed => "closed",
        };
        Self {
            code,
            message: error.to_string(),
        }
    }
}

macro_rules! through_app_error {
    ($($ty:ty),+) => {$(
        impl From<$ty> for CommandError {
            fn from(error: $ty) -> Self { AppError::from(error).into() }
        }
    )+};
}

through_app_error!(
    DomainError,
    PlatformError,
    InfraError,
    std::io::Error,
    serde_json::Error
);

impl From<tauri::Error> for CommandError {
    fn from(error: tauri::Error) -> Self {
        Self {
            code: "window",
            message: error.to_string(),
        }
    }
}
pub type CommandResult<T> = Result<T, CommandError>;
