use std::{
    collections::VecDeque,
    sync::{Arc, Mutex, MutexGuard},
};

#[derive(Clone, Debug, PartialEq, serde::Serialize)]
pub struct CachedFrame {
    pub width: u32,
    pub height: u32,
    pub timestamp_secs: f64,
    pub bytes: Vec<u8>,
}

#[derive(Default)]
struct Frames {
    sequence: u64,
    entries: VecDeque<(u64, Arc<CachedFrame>)>,
    total_bytes: usize,
    live: Option<Arc<CachedFrame>>,
}

/// Byte-budgeted LRU plus one independently replaceable live playback frame.
pub struct VideoFrameCache {
    max_bytes: usize,
    frames: Mutex<Frames>,
}

impl Default for VideoFrameCache {
    fn default() -> Self {
        Self::with_budget(80 * 1024 * 1024)
    }
}

impl VideoFrameCache {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn with_budget(max_bytes: usize) -> Self {
        Self {
            max_bytes,
            frames: Mutex::default(),
        }
    }

    fn frames(&self) -> MutexGuard<'_, Frames> {
        self.frames.lock().unwrap_or_else(|err| err.into_inner())
    }

    /// Returns an identifier that stays valid until eviction or clear.
    pub fn put(&self, frame: CachedFrame) -> String {
        let mut frames = self.frames();
        frames.sequence += 1;
        let key = frames.sequence;
        frames.total_bytes += frame.bytes.len();
        frames.entries.push_back((key, Arc::new(frame)));
        while frames.total_bytes > self.max_bytes && frames.entries.len() > 1 {
            if let Some((_, evicted)) = frames.entries.pop_front() {
                frames.total_bytes -= evicted.bytes.len();
            }
        }
        key.to_string()
    }

    /// Each update gets a fresh identifier. All live identifiers resolve to the latest frame.
    pub fn put_live(&self, frame: CachedFrame) -> String {
        let mut frames = self.frames();
        frames.sequence += 1;
        frames.live = Some(Arc::new(frame));
        format!("live/{}", frames.sequence)
    }

    /// Refreshes an LRU hit and shares the pixels with the reader.
    pub fn get(&self, key: &str) -> Option<Arc<CachedFrame>> {
        let mut frames = self.frames();
        if key.starts_with("live/") {
            return frames.live.clone();
        }
        let key = key.parse::<u64>().ok()?;
        let index = frames.entries.iter().position(|(id, _)| *id == key)?;
        let entry = frames.entries.remove(index)?;
        let frame = Arc::clone(&entry.1);
        frames.entries.push_back(entry);
        Some(frame)
    }

    /// Number of entries in the budgeted LRU.
    pub fn len(&self) -> usize {
        self.frames().entries.len()
    }

    pub fn is_empty(&self) -> bool {
        self.len() == 0
    }

    /// Frame payload bytes in the budgeted LRU.
    pub fn total_bytes(&self) -> usize {
        self.frames().total_bytes
    }

    pub fn clear(&self) {
        let mut frames = self.frames();
        frames.entries.clear();
        frames.total_bytes = 0;
        frames.live = None;
    }
}
