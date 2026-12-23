//! Native desktop integration and logical-coordinate window placement.
pub mod encoding;
pub mod error;
pub mod geometry;
pub mod traits;

#[cfg(not(target_os = "windows"))]
mod unix;
#[cfg(target_os = "windows")]
mod windows;

pub use error::PlatformError;
pub use geometry::*;
pub use traits::*;
#[cfg(target_os = "windows")]
pub use windows::prepare_interruptible_command;
