use crate::{AppEvent, EventSender};
use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet, VecDeque};

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ConsoleLine {
    pub seq: u64,
    pub text: String,
    pub stream: String,
}
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ConsoleDelta {
    pub tool_id: String,
    pub reset: bool,
    pub trimmed_count: usize,
    pub appended: Vec<ConsoleLine>,
    /// Orders queued events against a recovery snapshot, including empty clears.
    /// This cursor is internal to the Rust event bus.
    #[serde(skip)]
    pub revision: u64,
}

#[derive(Default)]
struct Buffer {
    seq: u64,
    lines: HashMap<String, VecDeque<ConsoleLine>>,
    tails: HashMap<(String, String), String>,
    // A view can have local text even when no delta has reached the receiver.
    // Remember recent explicit clears independently of high-volume output.
    clears: VecDeque<(u64, String)>,
}

pub struct ConsoleRingBuffer {
    capacity: usize,
    buffer: Mutex<Buffer>,
    events: Option<EventSender>,
}
impl Default for ConsoleRingBuffer {
    fn default() -> Self {
        Self::new(10_000)
    }
}
impl ConsoleRingBuffer {
    pub fn new(capacity: usize) -> Self {
        Self {
            capacity: capacity.max(1),
            buffer: Mutex::default(),
            events: None,
        }
    }
    pub fn with_events(capacity: usize, events: EventSender) -> Self {
        Self {
            events: Some(events),
            ..Self::new(capacity)
        }
    }
    pub fn capacity(&self) -> usize {
        self.capacity
    }

    /// Keep incomplete lines until a newline or flush. Split unusually long lines
    /// to bound memory even for processes that never write a newline.
    pub fn append_chunk(&self, tool_id: &str, stream: &str, chunk: &str) -> Vec<ConsoleDelta> {
        let mut b = self.buffer.lock();
        let key = (tool_id.to_owned(), stream.to_owned());
        let mut tail = b.tails.remove(&key).unwrap_or_default();
        let mut lines = Vec::new();
        for part in chunk.split_inclusive('\n') {
            let complete = part.ends_with('\n');
            tail.push_str(part.strip_suffix('\n').unwrap_or(part));
            if complete && tail.ends_with('\r') {
                tail.pop();
            }
            let mut rest = tail.as_str();
            while rest.strip_suffix('\r').unwrap_or(rest).len() > 16 * 1024 {
                let mut cut = 16 * 1024;
                while !rest.is_char_boundary(cut) {
                    cut -= 1
                }
                lines.push(rest[..cut].to_owned());
                rest = &rest[cut..];
            }
            if complete {
                lines.push(rest.to_owned());
                tail.clear();
            } else if rest.len() != tail.len() {
                tail = rest.to_owned();
            }
        }
        if !tail.is_empty() {
            b.tails.insert(key, tail);
        }
        self.publish(&mut b, tool_id, stream, lines)
    }
    pub fn flush(&self, tool_id: &str, stream: &str) -> Vec<ConsoleDelta> {
        let mut b = self.buffer.lock();
        let lines = b
            .tails
            .remove(&(tool_id.into(), stream.into()))
            .into_iter()
            .collect();
        self.publish(&mut b, tool_id, stream, lines)
    }
    fn publish(
        &self,
        b: &mut Buffer,
        tool_id: &str,
        stream: &str,
        texts: Vec<String>,
    ) -> Vec<ConsoleDelta> {
        if texts.is_empty() {
            return Vec::new();
        }
        let appended: Vec<_> = texts
            .into_iter()
            .map(|text| {
                b.seq += 1;
                ConsoleLine {
                    seq: b.seq,
                    text,
                    stream: stream.into(),
                }
            })
            .collect();
        let revision = b.seq;
        std::iter::once(tool_id)
            .chain((!tool_id.is_empty()).then_some(""))
            .map(|id| {
                let ring = b.lines.entry(id.into()).or_default();
                let overflow = (ring.len() + appended.len()).saturating_sub(self.capacity);
                let trimmed_count = overflow.min(ring.len());
                ring.drain(..trimmed_count);
                let added = appended[overflow - trimmed_count..].to_vec();
                ring.extend(added.iter().cloned());
                let delta = ConsoleDelta {
                    tool_id: id.into(),
                    reset: false,
                    trimmed_count,
                    appended: added,
                    revision,
                };
                self.emit(&delta);
                delta
            })
            .collect()
    }
    pub fn snapshot(&self, id: &str) -> Vec<ConsoleLine> {
        self.buffer
            .lock()
            .lines
            .get(id)
            .into_iter()
            .flatten()
            .cloned()
            .collect()
    }
    /// Capture the changed rings and the event watermark in one critical section.
    /// The receiver can then retain unrelated events and skip only console events
    /// already represented by this snapshot. Never run callbacks under this lock.
    pub fn recover(
        &self,
        observed: &HashMap<String, u64>,
        observed_through: u64,
    ) -> (u64, Vec<ConsoleDelta>) {
        let b = self.buffer.lock();
        let mut changes = Vec::new();
        for (id, lines) in &b.lines {
            if lines.back().map(|line| line.seq) != observed.get(id).copied() {
                changes.push(ConsoleDelta {
                    tool_id: id.clone(),
                    revision: b.seq,
                    reset: true,
                    trimmed_count: 0,
                    appended: lines.iter().cloned().collect(),
                });
            }
        }
        let cleared = b
            .clears
            .iter()
            .rev()
            .take_while(|(revision, _)| *revision > observed_through)
            .map(|(_, id)| id);
        // A newer append wins over a clear. Its full snapshot is already above.
        let empty: HashSet<_> = observed
            .keys()
            .chain(cleared)
            .filter(|id| !b.lines.contains_key(*id))
            .collect();
        for id in empty {
            changes.push(ConsoleDelta {
                tool_id: id.clone(),
                revision: b.seq,
                reset: true,
                trimmed_count: 0,
                appended: Vec::new(),
            });
        }
        (b.seq, changes)
    }

    pub fn clear(&self, id: &str) -> ConsoleDelta {
        const CLEAR_HISTORY_LIMIT: usize = 2048;
        let mut b = self.buffer.lock();
        b.lines.remove(id);
        b.tails.retain(|(tool, _), _| tool != id);
        b.seq += 1;
        let revision = b.seq;
        if b.clears.len() == CLEAR_HISTORY_LIMIT {
            b.clears.pop_front();
        }
        b.clears.push_back((revision, id.into()));
        let delta = ConsoleDelta {
            tool_id: id.into(),
            revision: b.seq,
            reset: true,
            trimmed_count: 0,
            appended: vec![],
        };
        self.emit(&delta);
        delta
    }
    fn emit(&self, d: &ConsoleDelta) {
        if let Some(tx) = &self.events {
            let _ = tx.send(AppEvent::ConsoleDelta(d.clone()));
        }
    }
}
