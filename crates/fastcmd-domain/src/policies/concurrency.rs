use crate::{ExecutorKind, ToolDefinition};

/// Capacity is counted separately for ordinary tools and the single scrcpy session.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ConcurrencyPolicy {
    ordinary_limit: usize,
}

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize)]
#[serde(tag = "decision", rename_all = "snake_case")]
pub enum CapacityDecision {
    Start,
    StartScrcpy,
    AlreadyRunning,
    Replace { victim_id: String },
    ReplacementPending,
}

impl ConcurrencyPolicy {
    pub fn new(ordinary_limit: usize) -> Self {
        Self {
            ordinary_limit: ordinary_limit.clamp(1, 5),
        }
    }

    pub fn ordinary_limit(&self) -> usize {
        self.ordinary_limit
    }

    /// `ordinary_fifo` contains active ordinary tool IDs, oldest start first.
    /// The caller owns the sessions and the pending replacement confirmation.
    pub fn decide(
        &self,
        tool: &ToolDefinition,
        ordinary_fifo: &[String],
        scrcpy_running: bool,
        replacement_pending: bool,
    ) -> CapacityDecision {
        if tool.executor.kind == ExecutorKind::Internal
            && tool.executor.command.eq_ignore_ascii_case("scrcpy")
        {
            return if scrcpy_running {
                CapacityDecision::AlreadyRunning
            } else {
                CapacityDecision::StartScrcpy
            };
        }
        if replacement_pending {
            return CapacityDecision::ReplacementPending;
        }
        if ordinary_fifo.contains(&tool.id) {
            return CapacityDecision::AlreadyRunning;
        }
        match ordinary_fifo.first() {
            Some(oldest) if ordinary_fifo.len() >= self.ordinary_limit => {
                CapacityDecision::Replace {
                    victim_id: oldest.clone(),
                }
            }
            _ => CapacityDecision::Start,
        }
    }
}
