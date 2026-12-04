mod playlist;
use crate::{AppError, AppEvent, AppResult, EventSender};
use parking_lot::Mutex;
pub use playlist::{Playlist, PlaylistEntry, PlaylistStore};
use poptools_domain::AppPaths;
use poptools_infra::media::{CachedFrame, VideoEngine, VideoFrameCache, VideoMetadata};
use serde::Serialize;
use std::{
    fs,
    future::Future,
    path::{Path, PathBuf},
    sync::Arc,
};
use tokio::sync::{watch, RwLock};
use uuid::Uuid;

#[derive(Clone, Debug, Serialize)]
pub struct PlaybackState {
    pub playing: bool,
    pub position: f64,
    pub duration: Option<f64>,
    pub fps: f64,
    pub rate: f64,
    pub volume: f64,
    pub resolution: Option<u32>,
}
impl Default for PlaybackState {
    fn default() -> Self {
        Self {
            playing: false,
            position: 0.0,
            duration: None,
            fps: 30.0,
            rate: 1.0,
            volume: 1.0,
            resolution: None,
        }
    }
}
#[derive(Clone, Debug, Serialize)]
pub struct VideoState {
    pub playlist: Playlist,
    pub playback: PlaybackState,
}
pub struct ScrubCoordinator {
    decode: Arc<tokio::sync::Mutex<()>>,
    encode: Arc<tokio::sync::Mutex<()>>,
    proxy: Option<PathBuf>,
    sequence: u64,
}
impl ScrubCoordinator {
    fn reset(&mut self) {
        self.sequence = self.sequence.wrapping_add(1);
        if let Some(p) = self.proxy.take() {
            let _ = fs::remove_file(p);
        }
    }
}
pub struct FilmstripService {
    worker: tokio::sync::Mutex<()>,
    engine: Arc<VideoEngine>,
}
impl FilmstripService {
    async fn generate(
        &self,
        path: &Path,
        times: &[f64],
        height: u32,
    ) -> AppResult<Vec<(f64, Vec<u8>)>> {
        Ok(self.engine.generate_filmstrip(path, times, height).await?)
    }
}
struct State {
    store: PlaylistStore,
    playback: PlaybackState,
    scrub: ScrubCoordinator,
    revision: u64,
}
impl State {
    fn sync_selection(&mut self) {
        self.revision = self.revision.wrapping_add(1);
        self.scrub.reset();
        self.playback.playing = false;
        self.playback.duration = None;
        self.playback.fps = 30.0;
        self.playback.position = self
            .store
            .data
            .playlist
            .iter()
            .find(|e| Some(&e.path) == self.store.data.selected.as_ref())
            .map_or(0.0, |e| e.position);
    }
    fn seek(&mut self, seconds: f64) -> AppResult<()> {
        if !seconds.is_finite() {
            return Err(AppError::Invalid("invalid seek".into()));
        }
        let pos = seconds
            .max(0.0)
            .min(self.playback.duration.unwrap_or(f64::MAX));
        self.store.edit(|d| {
            let entry = d
                .playlist
                .iter_mut()
                .find(|e| Some(&e.path) == d.selected.as_ref())
                .ok_or_else(|| AppError::NotFound("selected video".into()))?;
            entry.position = pos;
            Ok(())
        })?;
        self.playback.position = pos;
        self.scrub.sequence = self.scrub.sequence.wrapping_add(1);
        Ok(())
    }
}
pub struct VideoPreviewService {
    engine: Arc<VideoEngine>,
    filmstrip: FilmstripService,
    cache: VideoFrameCache,
    state: Mutex<State>,
    events: EventSender,
    cache_dir: PathBuf,
    shutdown: watch::Sender<bool>,
    jobs: RwLock<()>,
}
impl VideoPreviewService {
    pub fn new(paths: &AppPaths, engine: VideoEngine, events: EventSender) -> AppResult<Self> {
        let mut state = State {
            store: PlaylistStore::load(paths)?,
            playback: Default::default(),
            scrub: ScrubCoordinator {
                decode: Default::default(),
                encode: Default::default(),
                proxy: None,
                sequence: 0,
            },
            revision: 0,
        };
        state.sync_selection();
        let engine = Arc::new(engine);
        Ok(Self {
            filmstrip: FilmstripService {
                worker: Default::default(),
                engine: engine.clone(),
            },
            engine,
            cache: VideoFrameCache::new(),
            state: Mutex::new(state),
            events,
            cache_dir: paths.video_cache_dir().join(Uuid::new_v4().to_string()),
            shutdown: watch::channel(false).0,
            jobs: RwLock::new(()),
        })
    }
    fn edit<T>(&self, f: impl FnOnce(&mut State) -> AppResult<T>) -> AppResult<T> {
        let mut s = self.state.lock();
        if *self.shutdown.borrow() {
            return Err(AppError::Closed);
        }
        let old = s.store.data.selected.clone();
        let v = f(&mut s)?;
        if old != s.store.data.selected {
            s.sync_selection();
            self.cache.clear();
        }
        let _ = self.events.send(AppEvent::VideoStateChanged);
        Ok(v)
    }
    pub fn snapshot(&self) -> VideoState {
        let state = self.state.lock();
        VideoState {
            playlist: state.store.data.clone(),
            playback: state.playback.clone(),
        }
    }
    pub fn playlist(&self) -> Playlist {
        self.state.lock().store.data.clone()
    }
    pub fn playback(&self) -> PlaybackState {
        self.state.lock().playback.clone()
    }
    pub fn add(&self, files: &[PathBuf]) -> AppResult<()> {
        self.edit(|s| s.store.add(files))
    }
    pub fn select(&self, index: usize) -> AppResult<()> {
        self.edit(|s| {
            s.store.edit(|d| {
                let entry = d
                    .playlist
                    .get(index)
                    .ok_or_else(|| AppError::NotFound(index.to_string()))?;
                d.selected = Some(entry.path.clone());
                Ok(())
            })
        })
    }
    pub fn remove(&self, index: usize) -> AppResult<()> {
        self.edit(|s| {
            s.store.edit(|d| {
                if index >= d.playlist.len() {
                    return Err(AppError::NotFound(index.to_string()));
                }
                let removed = d.playlist.remove(index);
                if d.selected.as_ref() == Some(&removed.path) {
                    d.selected = d
                        .playlist
                        .get(index)
                        .or_else(|| d.playlist.last())
                        .map(|e| e.path.clone());
                }
                Ok(())
            })
        })
    }
    pub fn reorder(&self, from: usize, to: usize) -> AppResult<()> {
        self.edit(|s| {
            s.store.edit(|d| {
                if from >= d.playlist.len() || to >= d.playlist.len() {
                    return Err(AppError::Invalid("playlist index out of range".into()));
                }
                let e = d.playlist.remove(from);
                d.playlist.insert(to, e);
                Ok(())
            })
        })
    }
    pub fn clear(&self) -> AppResult<()> {
        self.edit(|s| {
            s.store.edit(|d| {
                *d = Playlist::default();
                Ok(())
            })
        })
    }
    pub fn seek(&self, seconds: f64) -> AppResult<()> {
        self.edit(|s| s.seek(seconds))
    }
    pub fn step(&self, frames: i32) -> AppResult<()> {
        self.edit(|s| s.seek(s.playback.position + f64::from(frames) / s.playback.fps))
    }
    pub fn set_playing(&self, playing: bool) -> AppResult<()> {
        self.edit(|s| {
            s.store.selected()?;
            s.playback.playing = playing;
            Ok(())
        })
    }
    pub fn set_rate(&self, rate: f64) -> AppResult<()> {
        self.edit(|s| {
            if !rate.is_finite() || rate <= 0.0 {
                return Err(AppError::Invalid("invalid playback rate".into()));
            }
            s.playback.rate = rate;
            Ok(())
        })
    }
    pub fn set_volume(&self, volume: f64) -> AppResult<()> {
        self.edit(|s| {
            if !(0.0..=1.0).contains(&volume) {
                return Err(AppError::Invalid("volume outside 0..1".into()));
            }
            s.playback.volume = volume;
            Ok(())
        })
    }
    pub fn set_resolution(&self, height: Option<u32>) -> AppResult<()> {
        self.edit(|s| {
            if height == Some(0) {
                return Err(AppError::Invalid("invalid resolution".into()));
            }
            s.playback.resolution = height;
            s.scrub.sequence = s.scrub.sequence.wrapping_add(1);
            Ok(())
        })
    }
    fn selection(&self) -> AppResult<(u64, PathBuf)> {
        let s = self.state.lock();
        Ok((s.revision, s.store.selected()?.into()))
    }
    async fn work<T>(&self, job: impl Future<Output = AppResult<T>>) -> AppResult<T> {
        let _job = self.jobs.read().await;
        let mut stop = self.shutdown.subscribe();
        if *stop.borrow() {
            return Err(AppError::Closed);
        }
        tokio::select! {biased;_ = stop.changed()=>Err(AppError::Closed),result=job=>result}
    }
    pub async fn probe(&self) -> AppResult<VideoMetadata> {
        let (rev, path) = self.selection()?;
        self.work(async {
            let m = self.engine.probe_metadata(&path).await?;
            self.edit(|s| {
                check_revision(rev, s.revision)?;
                s.playback.duration = Some(m.duration_secs);
                s.playback.fps = m.fps;
                if s.playback.position > m.duration_secs {
                    s.seek(m.duration_secs)?;
                }
                Ok(())
            })?;
            Ok(m)
        })
        .await
    }
    pub async fn scrub(&self, position: f64) -> AppResult<String> {
        let (worker, seq, time, height, duration, fps) = self.edit(|s| {
            s.seek(position)?;
            Ok((
                s.scrub.decode.clone(),
                s.scrub.sequence,
                s.playback.position,
                s.playback.resolution,
                s.playback.duration,
                s.playback.fps,
            ))
        })?;
        self.work(async {
            // Coalesce queued pointer movements before spawning another decoder.
            let _worker = worker.lock().await;
            let path = {
                let s = self.state.lock();
                check_revision(seq, s.scrub.sequence)?;
                s.scrub
                    .proxy
                    .as_deref()
                    .unwrap_or(s.store.selected()?)
                    .to_owned()
            };
            let bytes = if let Some(duration) = duration {
                self.engine
                    .extract_frame_with_metadata(&path, time, height, duration, fps)
                    .await?
            } else {
                self.engine.extract_frame(&path, time, height).await?
            };
            let dimension = |start: usize| -> AppResult<u32> {
                let raw = bytes
                    .get(start..start + 4)
                    .and_then(|v| v.try_into().ok())
                    .ok_or_else(|| AppError::Invalid("incomplete PNG frame".into()))?;
                Ok(u32::from_be_bytes(raw))
            };
            let frame = CachedFrame {
                width: dimension(16)?,
                height: dimension(20)?,
                timestamp_secs: time,
                bytes,
            };
            self.edit(|s| {
                check_revision(seq, s.scrub.sequence)?;
                Ok(self.cache.put(frame))
            })
        })
        .await
    }
    pub fn frame(&self, id: &str) -> Option<Arc<CachedFrame>> {
        self.cache.get(id)
    }
    pub async fn filmstrip(&self, times: &[f64], height: u32) -> AppResult<Vec<(f64, Vec<u8>)>> {
        let (rev, path) = self.selection()?;
        self.work(async {
            let _worker = self.filmstrip.worker.lock().await;
            check_revision(rev, self.state.lock().revision)?;
            let strip = self.filmstrip.generate(&path, times, height).await?;
            check_revision(rev, self.state.lock().revision)?;
            Ok(strip)
        })
        .await
    }
    pub async fn build_proxy(&self, height: u32) -> AppResult<PathBuf> {
        let (rev, path) = self.selection()?;
        let (worker, decoder) = {
            let s = self.state.lock();
            (s.scrub.encode.clone(), s.scrub.decode.clone())
        };
        let dest = self.cache_dir.join(format!("{}.mp4", Uuid::new_v4()));
        self.work(async {
            let _worker = worker.lock().await;
            check_revision(rev, self.state.lock().revision)?;
            fs::create_dir_all(&self.cache_dir)?;
            self.engine.build_scrub_proxy(&path, &dest, height).await?;
            let _decoder = decoder.lock().await;
            let result = self.edit(|s| {
                check_revision(rev, s.revision)?;
                if let Some(old) = s.scrub.proxy.replace(dest.clone()) {
                    let _ = fs::remove_file(old);
                }
                Ok(dest.clone())
            });
            if result.is_err() {
                let _ = fs::remove_file(&dest);
            }
            result
        })
        .await
    }
    pub async fn shutdown(&self) {
        self.shutdown.send_replace(true);
        let _drain = self.jobs.write().await;
        let mut s = self.state.lock();
        s.playback.playing = false;
        s.scrub.reset();
        if let Err(error) = fs::remove_dir_all(&self.cache_dir) {
            if error.kind() != std::io::ErrorKind::NotFound {
                tracing::warn!(%error,"could not remove video session cache");
            }
        }
        self.cache.clear();
        let _ = self.events.send(AppEvent::VideoStateChanged);
    }
}
fn check_revision(expected: u64, actual: u64) -> AppResult<()> {
    if expected != actual {
        return Err(AppError::Conflict("video request superseded".into()));
    }
    Ok(())
}
