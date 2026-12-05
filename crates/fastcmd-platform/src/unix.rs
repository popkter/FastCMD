use crate::traits::validate_process;
use crate::{
    DesktopBackdrop, DesktopBackdropAdapter, ForegroundMonitor, ForegroundWindowInfo,
    PlatformError, ProcessTerminator, WindowChromeAdapter,
};
use std::collections::{HashMap, HashSet};
use std::process::Command;

pub(crate) struct UnixDesktop;

impl ProcessTerminator for UnixDesktop {
    fn request_close(&self, pid: u32) -> Result<(), PlatformError> {
        validate_process(pid)?;
        let status = Command::new("kill")
            .arg("-INT")
            .arg(pid.to_string())
            .status()?;
        if !status.success() {
            return Err(PlatformError::Operation(format!(
                "interrupt pid {pid}: {status}"
            )));
        }
        Ok(())
    }
    fn terminate_tree(&self, pid: u32) -> Result<(), PlatformError> {
        validate_process(pid)?;
        // ps accepts these POSIX column specifiers on both macOS and Linux. Walk
        // parent IDs as well, since a child can start a separate process group.
        let ps = Command::new("ps")
            .args(["-A", "-o", "pid=", "-o", "ppid=", "-o", "pgid="])
            .output()?;
        if !ps.status.success() {
            return Err(PlatformError::Operation(format!(
                "cannot enumerate processes: {}",
                String::from_utf8_lossy(&ps.stderr).trim()
            )));
        }
        let mut root_present = false;
        let mut children: HashMap<u32, Vec<u32>> = HashMap::new();
        for line in String::from_utf8_lossy(&ps.stdout).lines() {
            let mut columns = line.split_whitespace();
            if let (Some(child), Some(parent), Some(group)) =
                (columns.next(), columns.next(), columns.next())
            {
                if let (Ok(child), Ok(parent)) = (child.parse(), parent.parse()) {
                    root_present |= child == pid;
                    children.entry(parent).or_default().push(child);
                    // Orphans can outlive the launcher and keep its pipes open.
                    if group.parse::<u32>() == Ok(pid) && parent != pid && child != pid {
                        children.entry(pid).or_default().push(child);
                    }
                }
            }
        }
        let mut tree = vec![pid];
        let mut seen = HashSet::from([pid]);
        let mut index = 0;
        while let Some(&parent) = tree.get(index) {
            if let Some(descendants) = children.get(&parent) {
                tree.extend(
                    descendants
                        .iter()
                        .copied()
                        .filter(|child| seen.insert(*child)),
                );
            }
            index += 1;
        }
        if seen.contains(&std::process::id()) {
            return Err(PlatformError::Operation(
                "refusing to terminate the caller's process tree".into(),
            ));
        }
        // Deliver all signals in a single invocation, descendants before the root.
        let targets = if root_present { &tree[..] } else { &tree[1..] };
        if targets.is_empty() {
            return Ok(());
        }
        let result = Command::new("kill")
            .arg("-KILL")
            .args(targets.iter().rev().map(u32::to_string))
            .output()?;
        if !result.status.success() {
            return Err(PlatformError::Operation(format!(
                "kill for pid {pid} returned {}: {}",
                result.status,
                String::from_utf8_lossy(&result.stderr).trim()
            )));
        }
        Ok(())
    }
}

impl ForegroundMonitor for UnixDesktop {
    fn current_foreground(&self) -> Option<ForegroundWindowInfo> {
        None
    }

    fn subscribe(
        &self,
        _: Box<dyn Fn(ForegroundWindowInfo) + Send + Sync>,
    ) -> Result<Box<dyn Send + Sync>, PlatformError> {
        Err(PlatformError::Unsupported(
            "native foreground notifications",
        ))
    }
}

impl WindowChromeAdapter for UnixDesktop {
    fn set_dark_titlebar(&self, _: u64, _: bool) -> Result<(), PlatformError> {
        Err(PlatformError::Unsupported("native titlebar theme"))
    }
}

impl DesktopBackdropAdapter for UnixDesktop {
    fn set_backdrop(&self, _: u64, _: DesktopBackdrop) -> Result<(), PlatformError> {
        Err(PlatformError::Unsupported("native desktop backdrop"))
    }
}
