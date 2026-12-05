use crate::{AppError, AppResult};
use parking_lot::Mutex;
use std::{collections::BTreeMap, future::Future, pin::Pin};
use tokio::sync::watch;

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
#[repr(u8)]
pub enum ShutdownPhase {
    Ui = 1,
    Workloads = 2,
    Workers = 3,
    Infrastructure = 4,
}
pub type ShutdownHook = Box<dyn Fn() -> Pin<Box<dyn Future<Output = ()> + Send>> + Send + Sync>;

#[derive(Default)]
pub struct LifecycleManager {
    state: Mutex<State>,
}
#[derive(Default)]
struct State {
    hooks: BTreeMap<ShutdownPhase, Vec<ShutdownHook>>,
    done: Option<watch::Receiver<bool>>,
}
impl LifecycleManager {
    pub fn register(&self, phase: ShutdownPhase, hook: ShutdownHook) -> AppResult<()> {
        let mut state = self.state.lock();
        if state.done.is_some() {
            return Err(AppError::Closed);
        }
        state.hooks.entry(phase).or_default().push(hook);
        Ok(())
    }
    /// All callers await the same shutdown, even if the initiating caller is cancelled.
    pub async fn shutdown_all(&self) {
        let mut done = {
            let mut state = self.state.lock();
            if let Some(done) = &state.done {
                done.clone()
            } else {
                let (tx, rx) = watch::channel(false);
                let hooks = std::mem::take(&mut state.hooks);
                tokio::spawn(async move {
                    for hook in hooks.into_values().flatten() {
                        if let Err(error) = tokio::spawn(async move { hook().await }).await {
                            tracing::error!(%error,"shutdown hook failed");
                        }
                    }
                    tx.send_replace(true);
                });
                state.done = Some(rx.clone());
                rx
            }
        };
        let _ = done.wait_for(|finished| *finished).await;
    }
}
