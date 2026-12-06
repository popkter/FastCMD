use crate::{AppError, AppResult};
use fastcmd_domain::{PluginKind, ResourceGuard, ResourceKind};
use parking_lot::{Mutex, RwLock};
use std::{
    collections::{HashMap, HashSet},
    sync::Arc,
};

fn plugin_label(kind: PluginKind) -> &'static str {
    match kind {
        PluginKind::Python => "Python 插件",
        PluginKind::Android => "Android 插件",
        PluginKind::Powershell => "PowerShell 插件",
        PluginKind::Ffmpeg => "FFmpeg 视频插件",
    }
}

#[derive(Default)]
struct Flags {
    kinds: HashSet<PluginKind>,
    starting: HashMap<PluginKind, usize>,
    closed: bool,
}
#[derive(Default)]
pub struct ResourceOccupationCoordinator {
    guards: RwLock<Vec<Arc<dyn ResourceGuard>>>,
    mutating: Arc<Mutex<Flags>>,
    changed: Arc<tokio::sync::Notify>,
}
pub struct MutationGuard {
    kind: PluginKind,
    flags: Arc<Mutex<Flags>>,
    changed: Arc<tokio::sync::Notify>,
}
impl Drop for MutationGuard {
    fn drop(&mut self) {
        self.flags.lock().kinds.remove(&self.kind);
        self.changed.notify_waiters();
    }
}
impl ResourceOccupationCoordinator {
    pub fn register(&self, guard: Arc<dyn ResourceGuard>) {
        self.guards.write().push(guard);
    }
    pub fn is_mutating(&self, kind: PluginKind) -> bool {
        self.mutating.lock().kinds.contains(&kind)
    }
    pub fn any_mutating(&self) -> bool {
        !self.mutating.lock().kinds.is_empty()
    }
    pub fn occupation_reason(&self, resource: &ResourceKind) -> Option<String> {
        self.guards
            .read()
            .iter()
            .find_map(|g| g.occupation_reason(resource))
    }
    pub fn try_begin_mutation(&self, kind: PluginKind) -> AppResult<MutationGuard> {
        let mut flags = self.mutating.lock();
        if flags.closed {
            return Err(AppError::Closed);
        }
        if flags.kinds.contains(&kind) {
            return Err(AppError::Busy(format!(
                "{}正在安装或变更中，请稍后重试",
                plugin_label(kind)
            )));
        }
        if flags.starting.contains_key(&kind) {
            return Err(AppError::Busy(format!(
                "{}相关任务正在启动，请稍后重试",
                plugin_label(kind)
            )));
        }
        flags.kinds.insert(kind);
        let mutation = MutationGuard {
            kind,
            flags: self.mutating.clone(),
            changed: self.changed.clone(),
        };
        drop(flags);
        if let Some(reason) = self.occupation_reason(&ResourceKind::Plugin(kind)) {
            return Err(AppError::Busy(reason));
        }
        Ok(mutation)
    }
    pub(crate) async fn shutdown(&self) {
        self.mutating.lock().closed = true;
        loop {
            let notified = self.changed.notified();
            let idle = {
                let flags = self.mutating.lock();
                flags.kinds.is_empty() && flags.starting.is_empty()
            };
            if idle {
                return;
            }
            notified.await;
        }
    }
    /// Reserve resources while the workload publishes itself to its registered guard.
    pub(crate) fn admit<T>(
        &self,
        kinds: &[PluginKind],
        start: impl FnOnce() -> AppResult<T>,
    ) -> AppResult<T> {
        let mut flags = self.mutating.lock();
        if flags.closed {
            return Err(AppError::Closed);
        }
        if let Some(kind) = kinds.iter().find(|kind| flags.kinds.contains(kind)) {
            return Err(AppError::Busy(format!(
                "{}正在安装或变更中，请稍后重试",
                plugin_label(*kind)
            )));
        }
        for kind in kinds {
            *flags.starting.entry(*kind).or_default() += 1;
        }
        let _admission = Admission { owner: self, kinds };
        drop(flags);
        start()
    }
}

/// Protect the launch until its service publishes an active ResourceGuard, including
/// on an early return from process or PTY creation.
struct Admission<'a> {
    owner: &'a ResourceOccupationCoordinator,
    kinds: &'a [PluginKind],
}
impl Drop for Admission<'_> {
    fn drop(&mut self) {
        let mut flags = self.owner.mutating.lock();
        for k in self.kinds {
            if let Some(count) = flags.starting.get_mut(k) {
                *count -= 1;
                if *count == 0 {
                    flags.starting.remove(k);
                }
            }
        }
        self.owner.changed.notify_waiters();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn plugin_mutation_and_admission_messages_are_localized() -> AppResult<()> {
        let coordinator = ResourceOccupationCoordinator::default();
        for (kind, label) in [
            (PluginKind::Python, "Python 插件"),
            (PluginKind::Android, "Android 插件"),
            (PluginKind::Powershell, "PowerShell 插件"),
            (PluginKind::Ffmpeg, "FFmpeg 视频插件"),
        ] {
            let mutation = coordinator.try_begin_mutation(kind)?;
            let expected = format!("{label}正在安装或变更中，请稍后重试");
            assert!(
                matches!(coordinator.try_begin_mutation(kind), Err(AppError::Busy(message)) if message == expected)
            );
            assert!(
                matches!(coordinator.admit(&[kind], || Ok(())), Err(AppError::Busy(message)) if message == expected)
            );
            drop(mutation);
            coordinator.admit(&[kind], || {
                assert!(matches!(coordinator.try_begin_mutation(kind), Err(AppError::Busy(message)) if message == format!("{label}相关任务正在启动，请稍后重试")));
                Ok(())
            })?;
            let _mutation = coordinator.try_begin_mutation(kind)?;
        }
        Ok(())
    }
}
