use crate::PlatformError;
use serde::{Deserialize, Serialize};
use std::sync::Arc;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ForegroundWindowInfo {
    pub pid: u32,
    pub handle: u64,
    pub title: String,
}

pub trait ProcessTerminator: Send + Sync {
    /// Request an orderly exit, allowing recorders to write their container trailer.
    fn request_close(&self, _pid: u32) -> Result<(), PlatformError> {
        Err(PlatformError::Unsupported("graceful process close"))
    }
    /// Interrupt a console child so it can flush pending output without a window.
    fn request_interrupt(&self, pid: u32) -> Result<(), PlatformError> {
        self.request_close(pid)
    }
    fn terminate_tree(&self, pid: u32) -> Result<(), PlatformError>;
}

pub trait ForegroundMonitor: Send + Sync {
    fn current_foreground(&self) -> Option<ForegroundWindowInfo>;

    /// Dropping the returned subscription releases its native hook.
    fn subscribe(
        &self,
        on_change: Box<dyn Fn(ForegroundWindowInfo) + Send + Sync>,
    ) -> Result<Box<dyn Send + Sync>, PlatformError>;
}

pub trait WindowChromeAdapter: Send + Sync {
    /// `dark` is the resolved appearance, including the current system preference.
    fn set_dark_titlebar(&self, handle: u64, dark: bool) -> Result<(), PlatformError>;
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DesktopBackdrop {
    Auto,
    None,
    Mica,
    Acrylic,
    Tabbed,
}

pub trait DesktopBackdropAdapter: Send + Sync {
    fn set_backdrop(&self, handle: u64, backdrop: DesktopBackdrop) -> Result<(), PlatformError>;
}

pub trait PlatformIntegration:
    ProcessTerminator + ForegroundMonitor + WindowChromeAdapter + DesktopBackdropAdapter
{
    fn process_terminator(self: Arc<Self>) -> Arc<dyn ProcessTerminator>;
}

impl<T> PlatformIntegration for T
where
    T: ProcessTerminator
        + ForegroundMonitor
        + WindowChromeAdapter
        + DesktopBackdropAdapter
        + 'static,
{
    fn process_terminator(self: Arc<Self>) -> Arc<dyn ProcessTerminator> {
        self
    }
}

pub fn create_platform_integration() -> Arc<dyn PlatformIntegration> {
    #[cfg(target_os = "windows")]
    let desktop = crate::windows::WindowsDesktop;
    #[cfg(not(target_os = "windows"))]
    let desktop = crate::unix::UnixDesktop;
    Arc::new(desktop)
}

pub(crate) fn validate_process(pid: u32) -> Result<(), PlatformError> {
    if pid <= 1 || pid == std::process::id() {
        return Err(PlatformError::Operation(format!("invalid child pid {pid}")));
    }
    Ok(())
}
