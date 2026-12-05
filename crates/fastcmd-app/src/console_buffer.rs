use crate::{AppEvent, EventSender};
use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, VecDeque};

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
}

#[derive(Default)]
struct Buffer {
    seq: u64,
    lines: HashMap<String, VecDeque<ConsoleLine>>,
    tails: HashMap<(String, String), String>,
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
    pub fn clear(&self, id: &str) -> ConsoleDelta {
        let mut b = self.buffer.lock();
        b.lines.remove(id);
        b.tails.retain(|(tool, _), _| tool != id);
        let delta = ConsoleDelta {
            tool_id: id.into(),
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
