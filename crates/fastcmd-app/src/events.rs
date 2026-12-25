use crate::ConsoleDelta;
use fastcmd_domain::PluginKind;
use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use std::{
    collections::{HashSet, VecDeque},
    sync::Arc,
};
use tokio::sync::broadcast::{self, error::RecvError, error::SendError};

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(tag = "type", content = "payload", rename_all = "snake_case")]
pub enum AppEvent {
    ConsoleDelta(ConsoleDelta),
    ExecutionStateChanged {
        tool_id: String,
        running: bool,
        exit_code: Option<i32>,
        status: String,
    },
    ExecutionCapacityRequested {
        requested_tool_id: String,
        victim_tool_id: String,
        victim_title: String,
    },
    TerminalData {
        tab_id: String,
        #[serde(default)]
        generation: u64,
        data_base64_or_utf8: String,
    },
    TerminalTabsChanged,
    LauncherStateChanged,
    RecordingStateChanged {
        recording: bool,
        exporting: bool,
        message: String,
    },
    PluginStateChanged {
        plugin: PluginKind,
        busy: bool,
        status: String,
    },
    VideoStateChanged,
    UpdateStateChanged {
        state: String,
        version: Option<String>,
        progress: Option<f64>,
    },
}

// Keep state transitions in a separate, bounded history. Stream traffic uses
// the broadcast ring only, so a burst of output cannot evict completion events.
#[derive(Clone)]
pub struct EventSender {
    tx: broadcast::Sender<AppEvent>,
    history: Arc<Mutex<StateHistory>>,
}

#[derive(Default)]
struct StateHistory {
    next: u64,
    entries: VecDeque<(u64, AppEvent)>,
}

impl StateHistory {
    const LIMIT: usize = 2048;

    fn record(&mut self, position: u64, event: AppEvent) {
        if self.entries.len() == Self::LIMIT {
            // Progress and window notifications can themselves be noisy.
            // Compact older transitions by subject, preserving relative order
            // and the latest state of each tool. Keep the last plugin idle
            // boundary as well: it ends cancellation of the previous job.
            let mut tools = HashSet::new();
            let mut plugins = HashSet::new();
            let mut kinds = HashSet::new();
            let mut recent = VecDeque::new();
            while let Some((seq, state)) = self.entries.pop_back() {
                let latest = match &state {
                    AppEvent::ExecutionStateChanged { tool_id, .. } => {
                        tools.insert(tool_id.clone())
                    }
                    AppEvent::PluginStateChanged { plugin, busy, .. } => {
                        plugins.insert((*plugin, *busy))
                    }
                    _ => kinds.insert(std::mem::discriminant(&state)),
                };
                if latest {
                    recent.push_front((seq, state));
                }
            }
            // A long session can fill the history with thousands of distinct
            // finished tools. Make room in batches without evicting a live
            // tool, a plugin boundary or a pending capacity request.
            let mut excess = recent.len().saturating_sub(Self::LIMIT * 3 / 4);
            if excess > 0 {
                recent.retain(|(_, event)| {
                    if excess > 0
                        && matches!(
                            event,
                            AppEvent::ExecutionStateChanged { running: false, .. }
                        )
                    {
                        excess -= 1;
                        return false;
                    }
                    true
                });
            }
            if recent.len() == Self::LIMIT {
                recent.pop_front();
            }
            self.entries = recent;
        }
        self.entries.push_back((position, event));
    }
}

pub struct RecoverableEvents {
    rx: broadcast::Receiver<AppEvent>,
    history: Arc<Mutex<StateHistory>>,
    next: u64,
    replay: VecDeque<AppEvent>,
}

impl EventSender {
    pub fn channel(capacity: usize) -> (Self, broadcast::Receiver<AppEvent>) {
        let (tx, rx) = broadcast::channel(capacity);
        (
            Self {
                tx,
                history: Arc::default(),
            },
            rx,
        )
    }

    pub fn subscribe(&self) -> broadcast::Receiver<AppEvent> {
        self.tx.subscribe()
    }

    pub fn subscribe_recoverable(&self) -> RecoverableEvents {
        let history = self.history.lock();
        RecoverableEvents {
            rx: self.tx.subscribe(),
            history: self.history.clone(),
            next: history.next,
            replay: VecDeque::new(),
        }
    }

    pub fn send(&self, event: AppEvent) -> Result<usize, SendError<AppEvent>> {
        let state = match &event {
            AppEvent::ConsoleDelta(_) | AppEvent::TerminalData { .. } => None,
            _ => Some(event.clone()),
        };
        // Position assignment must be serialized with publication across producers.
        // A send with no subscribers does not advance Tokio's receiver cursor.
        let mut history = self.history.lock();
        let receivers = self.tx.send(event)?;
        let position = history.next;
        history.next += 1;
        if let Some(state) = state {
            history.record(position, state);
        }
        Ok(receivers)
    }
}

impl RecoverableEvents {
    /// Report the gap first so the consumer can reconcile stream snapshots.
    /// Restore only the skipped range, before reading any surviving messages.
    pub async fn recv(&mut self) -> Result<AppEvent, RecvError> {
        if let Some(event) = self.replay.pop_front() {
            return Ok(event);
        }
        let result = self.rx.recv().await;
        match &result {
            Ok(_) => self.next += 1,
            Err(RecvError::Lagged(count)) => {
                let skipped = self.next..self.next + count;
                self.next = skipped.end;
                let history = self.history.lock();
                for (position, state) in &history.entries {
                    if skipped.contains(position) {
                        self.replay.push_back(state.clone());
                    }
                }
            }
            Err(RecvError::Closed) => {}
        }
        result
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn completed_tools_do_not_evict_a_plugin_completion() {
        let bus = EventSender::channel(4).0;
        let mut rx = bus.subscribe_recoverable();
        assert!(bus
            .send(AppEvent::PluginStateChanged {
                plugin: PluginKind::Python,
                busy: false,
                status: "complete".into(),
            })
            .is_ok());
        for id in 0..StateHistory::LIMIT {
            assert!(bus
                .send(AppEvent::ExecutionStateChanged {
                    tool_id: id.to_string(),
                    running: false,
                    exit_code: Some(0),
                    status: "completed".into(),
                })
                .is_ok());
        }
        assert!(matches!(rx.recv().await, Err(RecvError::Lagged(_))));
        assert!(matches!(
            rx.recv().await,
            Ok(AppEvent::PluginStateChanged { busy: false, .. })
        ));
        assert!(bus.history.lock().entries.len() < StateHistory::LIMIT);
    }

    #[tokio::test]
    async fn compaction_separates_a_cancelled_install_from_its_successor() {
        let bus = EventSender::channel(4).0;
        let mut rx = bus.subscribe_recoverable();
        let install = |busy, status: &str| AppEvent::PluginStateChanged {
            plugin: PluginKind::Powershell,
            busy,
            status: status.into(),
        };
        assert!(bus.send(install(true, "cancelling")).is_ok());
        assert!(rx.recv().await.is_ok());
        assert!(bus.send(install(false, "cancelled")).is_ok());
        for _ in 0..StateHistory::LIMIT {
            assert!(bus.send(install(true, "downloading")).is_ok());
        }
        assert!(matches!(rx.recv().await, Err(RecvError::Lagged(_))));
        assert!(matches!(
            rx.recv().await,
            Ok(AppEvent::PluginStateChanged { busy: false, status, .. }) if status == "cancelled"
        ));
        assert!(matches!(
            rx.recv().await,
            Ok(AppEvent::PluginStateChanged { busy: true, status, .. }) if status == "downloading"
        ));
    }

    #[tokio::test]
    async fn state_history_compacts_progress_without_losing_unrelated_completions() {
        let bus = EventSender::channel(4).0;
        assert!(bus.send(AppEvent::VideoStateChanged).is_err());
        let mut rx = bus.subscribe_recoverable();
        let plugin = |kind, busy| AppEvent::PluginStateChanged {
            plugin: kind,
            busy,
            status: String::new(),
        };
        assert!(bus.send(plugin(PluginKind::Python, false)).is_ok());
        for _ in 0..StateHistory::LIMIT {
            assert!(bus.send(plugin(PluginKind::Ffmpeg, true)).is_ok());
        }
        assert!(bus.send(plugin(PluginKind::Ffmpeg, false)).is_ok());
        // Evict even the final update from the broadcast ring.
        for _ in 0..4 {
            assert!(bus.send(AppEvent::VideoStateChanged).is_ok());
        }
        assert!(matches!(rx.recv().await, Err(RecvError::Lagged(_))));
        assert!(matches!(
            rx.recv().await,
            Ok(AppEvent::PluginStateChanged {
                plugin: PluginKind::Python,
                busy: false,
                ..
            })
        ));
        let mut last = None;
        while let Ok(AppEvent::PluginStateChanged { plugin, busy, .. }) = rx.recv().await {
            assert_eq!(plugin, PluginKind::Ffmpeg);
            last = Some(busy);
        }
        assert_eq!(last, Some(false));
        assert!(bus.history.lock().entries.len() <= StateHistory::LIMIT);
    }
}
