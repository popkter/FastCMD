mod playlist;
use crate::{AppError, AppEvent, AppResult, EventSender, MediaRuntimeService};
use fastcmd_domain::AppPaths;
use fastcmd_infra::media::{CachedFrame, VideoEngine, VideoFrameCache, VideoMetadata};
use fastcmd_infra::runtime::runtime_environment::strip_verbatim_prefix;
use parking_lot::Mutex;
pub use playlist::{Playlist, PlaylistEntry, PlaylistStore};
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
        metadata: Option<&VideoMetadata>,
        cancelled: &watch::Receiver<bool>,
    ) -> AppResult<Vec<(f64, Vec<u8>)>> {
        if let Some(metadata) = metadata {
            Ok(self
                .engine
                .generate_filmstrip_with_metadata_cancelable(
                    path, times, height, metadata, cancelled,
                )
                .await?)
        } else {
            Ok(self
                .engine
                .generate_filmstrip_cancelable(path, times, height, cancelled)
                .await?)
        }
    }
}
struct State {
    store: PlaylistStore,
    playback: PlaybackState,
    metadata: Option<VideoMetadata>,
    scrub: ScrubCoordinator,
    revision: u64,
}
impl State {
    fn frame_source(&self) -> AppResult<(PathBuf, Option<VideoMetadata>)> {
        let mut metadata = self.metadata.clone();
        if let Some(proxy) = self.scrub.proxy.as_ref().filter(|p| p.is_file()) {
            // The proxy already had the source color conversion applied.
            if let Some(m) = &mut metadata {
                m.preview_color_filter = "";
            }
            return Ok((proxy.clone(), metadata));
        }
        Ok((self.store.selected()?.to_owned(), metadata))
    }

    fn sync_selection(&mut self) {
        self.revision = self.revision.wrapping_add(1);
        self.scrub.reset();
        self.metadata = None;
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
    fn seek_position(&self, seconds: f64) -> AppResult<f64> {
        if !seconds.is_finite() {
            return Err(AppError::Invalid("invalid seek".into()));
        }
        Ok(seconds
            .max(0.0)
            .min(self.playback.duration.unwrap_or(f64::MAX)))
    }
    fn update_entry_position(data: &mut Playlist, pos: f64) -> AppResult<()> {
        let entry = data
            .playlist
            .iter_mut()
            .find(|e| Some(&e.path) == data.selected.as_ref())
            .ok_or_else(|| AppError::NotFound("selected video".into()))?;
        entry.position = pos;
        Ok(())
    }
    fn seek_in_memory(&mut self, seconds: f64) -> AppResult<()> {
        let pos = self.seek_position(seconds)?;
        Self::update_entry_position(&mut self.store.data, pos)?;
        self.playback.position = pos;
        self.scrub.sequence = self.scrub.sequence.wrapping_add(1);
        Ok(())
    }
    fn seek(&mut self, seconds: f64) -> AppResult<()> {
        let pos = self.seek_position(seconds)?;
        self.store.edit(|d| Self::update_entry_position(d, pos))?;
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
    selection_revision: watch::Sender<u64>,
    jobs: RwLock<()>,
    media_runtime: Option<Arc<MediaRuntimeService>>,
}
impl VideoPreviewService {
    pub fn new(paths: &AppPaths, engine: VideoEngine, events: EventSender) -> AppResult<Self> {
        let mut state = State {
            store: PlaylistStore::load(paths)?,
            playback: Default::default(),
            metadata: None,
            scrub: ScrubCoordinator {
                decode: Default::default(),
                encode: Default::default(),
                proxy: None,
                sequence: 0,
            },
            revision: 0,
        };
        // The playlist loader canonicalizes restored paths, which on Windows
        // adds the verbatim prefix. Keep restored and newly added paths equal.
        for entry in &mut state.store.data.playlist {
            entry.path = strip_verbatim_prefix(std::mem::take(&mut entry.path));
        }
        state.store.data.selected = state.store.data.selected.take().map(strip_verbatim_prefix);
        state.sync_selection();
        let selection_revision = watch::channel(state.revision).0;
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
            selection_revision,
            jobs: RwLock::new(()),
            media_runtime: None,
        })
    }
    pub fn with_media_runtime(mut self, media_runtime: Arc<MediaRuntimeService>) -> Self {
        self.media_runtime = Some(media_runtime);
        self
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
            self.selection_revision.send_replace(s.revision);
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
            if !playing {
                s.store.edit(|_| Ok(()))?;
            }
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
    async fn work<T, F>(
        &self,
        expected_revision: u64,
        job: impl FnOnce(watch::Receiver<bool>) -> F,
    ) -> AppResult<T>
    where
        F: Future<Output = AppResult<T>>,
    {
        let _job = self.jobs.read().await;
        let mut stop = self.shutdown.subscribe();
        let mut selection = self.selection_revision.subscribe();
        if *stop.borrow() {
            return Err(AppError::Closed);
        }
        if *selection.borrow() != expected_revision {
            return Err(AppError::Invalid("stale selection".into()));
        }
        let _runtime = self
            .media_runtime
            .as_ref()
            .map(|r| r.begin_job())
            .transpose()?;
        let (cancel, cancelled) = watch::channel(false);
        let job = job(cancelled);
        tokio::pin!(job);
        let error = tokio::select! {
            biased;
            _ = stop.wait_for(|closed| *closed) => AppError::Closed,
            _ = selection.wait_for(|revision| *revision != expected_revision) => {
                AppError::Invalid("stale selection".into())
            }
            result = &mut job => return result,
        };
        // Do not drop a running future: its processes must terminate and be
        // reaped before the MediaJob and cross-process usage leases are released.
        cancel.send_replace(true);
        let _ = job.await;
        Err(error)
    }
    pub async fn probe(&self) -> AppResult<VideoMetadata> {
        let (rev, path) = self.selection()?;
        self.work(rev, |cancelled| async move {
            let m = self
                .engine
                .probe_metadata_cancelable(&path, &cancelled)
                .await?;
            self.edit(|s| {
                check_revision(rev, s.revision)?;
                s.playback.duration = Some(m.duration_secs);
                s.playback.fps = m.fps;
                s.metadata = Some(m.clone());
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
        let (worker, rev, seq, time, height) = {
            let mut s = self.state.lock();
            if *self.shutdown.borrow() {
                return Err(AppError::Closed);
            }
            s.seek_in_memory(position)?;
            (
                s.scrub.decode.clone(),
                s.revision,
                s.scrub.sequence,
                s.playback.position,
                s.playback.resolution,
            )
        };
        self.work(rev, |cancelled| async move {
            // Coalesce queued pointer movements before spawning another decoder.
            let _worker = worker.lock().await;
            let (path, metadata) = {
                let s = self.state.lock();
                check_revision(rev, s.revision)?;
                check_revision(seq, s.scrub.sequence)?;
                s.frame_source()?
            };
            let bytes = if let Some(metadata) = metadata {
                self.engine
                    .extract_frame_with_metadata_cancelable(
                        &path, time, height, &metadata, &cancelled,
                    )
                    .await?
            } else {
                self.engine
                    .extract_frame_cancelable(&path, time, height, &cancelled)
                    .await?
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
            let s = self.state.lock();
            if *self.shutdown.borrow() {
                return Err(AppError::Closed);
            }
            check_revision(rev, s.revision)?;
            check_revision(seq, s.scrub.sequence)?;
            Ok(self.cache.put(frame))
        })
        .await
    }
    pub fn frame(&self, id: &str) -> Option<Arc<CachedFrame>> {
        self.cache.get(id)
    }
    pub async fn filmstrip(&self, times: &[f64], height: u32) -> AppResult<Vec<(f64, Vec<u8>)>> {
        let (rev, _) = self.selection()?;
        self.work(rev, |cancelled| async move {
            let _worker = self.filmstrip.worker.lock().await;
            let (path, metadata) = {
                let s = self.state.lock();
                check_revision(rev, s.revision)?;
                s.frame_source()?
            };
            let strip = self
                .filmstrip
                .generate(&path, times, height, metadata.as_ref(), &cancelled)
                .await?;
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
        self.work(rev, |cancelled| async move {
            let _worker = worker.lock().await;
            check_revision(rev, self.state.lock().revision)?;
            fs::create_dir_all(&self.cache_dir)?;
            self.engine
                .build_scrub_proxy_cancelable(&path, &dest, height, &cancelled)
                .await?;
            // Keep the previous proxy alive while a filmstrip uses it.
            let _filmstrip = self.filmstrip.worker.lock().await;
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
    /// Signal active jobs and reject new ones without waiting for process cleanup.
    /// The desktop must do this before draining calls that hold its handle lock.
    pub fn request_shutdown(&self) {
        self.shutdown.send_replace(true);
    }

    pub async fn shutdown(&self) {
        self.request_shutdown();
        let _drain = self.jobs.write().await;
        let mut s = self.state.lock();
        if s.store.data.selected.is_some() {
            if let Err(error) = s.store.edit(|_| Ok(())) {
                tracing::warn!(%error, "could not save video session position");
            }
        }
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

#[cfg(test)]
mod tests {
    use super::*;
    use crate::ResourceOccupationCoordinator;
    use fastcmd_domain::PluginKind;
    use fastcmd_infra::media::MediaRuntimeResolver;
    use fastcmd_infra::runtime::background_process::BackgroundProcess;
    use fastcmd_platform::create_platform_integration;
    use std::time::Duration;
    use tokio::sync::{broadcast, oneshot};

    fn service(paths: &AppPaths, events: EventSender) -> AppResult<VideoPreviewService> {
        VideoPreviewService::new(
            paths,
            VideoEngine::new(
                Arc::new(fastcmd_infra::media::MediaRuntimeResolver::development(
                    paths.clone(),
                    &Path::new(env!("CARGO_MANIFEST_DIR")).join("../../resources"),
                )),
                BackgroundProcess::new(create_platform_integration().process_terminator()),
            ),
            events,
        )
    }

    #[test]
    fn restored_paths_deduplicate_new_selections() -> Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        let paths = AppPaths::new(dir.path());
        let input = dir.path().join("source.mp4");
        fs::write(&input, [])?;
        let (events, _) = EventSender::channel(16);
        service(&paths, events.clone())?.add(std::slice::from_ref(&input))?;
        let restored = service(&paths, events)?;
        restored.add(&[input])?;
        assert_eq!(restored.playlist().playlist.len(), 1);
        Ok(())
    }

    enum CancelWork {
        Clear,
        Switch,
        RequestShutdown,
        Shutdown,
    }

    async fn cancellation_drains_before_releasing_media(
        action: CancelWork,
    ) -> Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        let paths = AppPaths::new(dir.path().join("data"));
        let binaries = dir.path().join("runtime");
        fs::create_dir_all(&binaries)?;
        for stem in ["ffmpeg", "ffprobe"] {
            fs::write(
                binaries.join(format!("{stem}{}", std::env::consts::EXE_SUFFIX)),
                b"fixture",
            )?;
        }
        let resolver = Arc::new(MediaRuntimeResolver::with_search_paths(
            paths.clone(),
            vec![binaries],
        ));
        let occupation = Arc::new(ResourceOccupationCoordinator::default());
        let media = Arc::new(MediaRuntimeService::new(
            resolver.clone(),
            Arc::downgrade(&occupation),
        ));
        occupation.register(media.clone());
        let (events, _) = EventSender::channel(16);
        let video = Arc::new(
            VideoPreviewService::new(
                &paths,
                VideoEngine::new(
                    resolver,
                    BackgroundProcess::new(create_platform_integration().process_terminator()),
                ),
                events,
            )?
            .with_media_runtime(media),
        );
        let first = dir.path().join("first.mp4");
        let second = dir.path().join("second.mp4");
        fs::write(&first, [])?;
        fs::write(&second, [])?;
        video.add(&[first, second])?;
        let (revision, _) = video.selection()?;
        let (started, start) = oneshot::channel();
        let (draining, drain) = oneshot::channel();
        let (reaped, reap) = oneshot::channel();
        let worker = video.clone();
        let job = tokio::spawn(async move {
            worker
                .work(revision, |mut cancelled| async move {
                    let _ = started.send(());
                    cancelled
                        .wait_for(|cancelled| *cancelled)
                        .await
                        .map_err(|_| AppError::Closed)?;
                    let _ = draining.send(());
                    // Model process-tree cleanup completing after cancellation.
                    // The plugin must stay occupied until this finishes.
                    reap.await.map_err(|_| AppError::Closed)?;
                    Ok(())
                })
                .await
        });
        tokio::time::timeout(Duration::from_secs(2), start).await??;
        assert!(occupation.try_begin_mutation(PluginKind::Ffmpeg).is_err());
        let closing = match action {
            CancelWork::Clear => {
                video.clear()?;
                None
            }
            CancelWork::Switch => {
                video.select(1)?;
                None
            }
            CancelWork::RequestShutdown => {
                video.request_shutdown();
                None
            }
            CancelWork::Shutdown => {
                let video = video.clone();
                Some(tokio::spawn(async move { video.shutdown().await }))
            }
        };
        tokio::time::timeout(Duration::from_secs(2), drain).await??;
        assert!(occupation.try_begin_mutation(PluginKind::Ffmpeg).is_err());
        reaped
            .send(())
            .map_err(|_| "worker stopped before reaping")?;
        let result = tokio::time::timeout(Duration::from_secs(2), job).await??;
        if let Some(closing) = closing {
            assert!(matches!(result, Err(AppError::Closed)));
            tokio::time::timeout(Duration::from_secs(2), closing).await??;
        } else if matches!(action, CancelWork::RequestShutdown) {
            assert!(matches!(result, Err(AppError::Closed)));
            video.shutdown().await;
        } else {
            assert!(
                matches!(result, Err(AppError::Invalid(ref message)) if message == "stale selection")
            );
        }
        // No polling or grace period after completion: the lease is already gone.
        let _mutation = occupation.try_begin_mutation(PluginKind::Ffmpeg)?;
        Ok(())
    }

    #[tokio::test]
    async fn clear_cancels_work_and_releases_media_after_reaping(
    ) -> Result<(), Box<dyn std::error::Error>> {
        cancellation_drains_before_releasing_media(CancelWork::Clear).await
    }

    #[tokio::test]
    async fn switching_selection_cancels_work_and_releases_media_after_reaping(
    ) -> Result<(), Box<dyn std::error::Error>> {
        cancellation_drains_before_releasing_media(CancelWork::Switch).await
    }

    #[tokio::test]
    async fn shutdown_cancels_work_and_releases_media_after_reaping(
    ) -> Result<(), Box<dyn std::error::Error>> {
        cancellation_drains_before_releasing_media(CancelWork::Shutdown).await
    }

    #[tokio::test]
    async fn shutdown_signal_alone_cancels_work_before_the_lifecycle_drain(
    ) -> Result<(), Box<dyn std::error::Error>> {
        cancellation_drains_before_releasing_media(CancelWork::RequestShutdown).await
    }

    #[tokio::test]
    async fn stale_selection_does_not_start_queued_work() -> Result<(), Box<dyn std::error::Error>>
    {
        let dir = tempfile::tempdir()?;
        let paths = AppPaths::new(dir.path());
        let input = dir.path().join("source.mp4");
        fs::write(&input, [])?;
        let (events, _) = EventSender::channel(16);
        let video = service(&paths, events)?;
        video.add(&[input])?;
        let (revision, _) = video.selection()?;
        video.clear()?;
        let mut started = false;
        let result = video
            .work(revision, |_| {
                started = true;
                async { Ok(()) }
            })
            .await;
        assert!(!started);
        assert!(
            matches!(result, Err(AppError::Invalid(ref message)) if message == "stale selection")
        );
        Ok(())
    }

    #[tokio::test]
    #[ignore = "requires FFmpeg with libx264 and ffprobe on PATH"]
    async fn scrub_updates_memory_and_cache_without_disk_writes_or_events(
    ) -> Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        let paths = AppPaths::new(dir.path());
        let input = dir.path().join("source.mp4");
        let output = tokio::process::Command::new("ffmpeg")
            .args([
                "-nostdin",
                "-v",
                "error",
                "-f",
                "lavfi",
                "-i",
                "testsrc2=size=64x48:rate=4:duration=1",
                "-c:v",
                "libx264",
            ])
            .arg(&input)
            .output()
            .await?;
        assert!(output.status.success(), "{:?}", output.stderr);
        let (events, mut receiver) = EventSender::channel(16);
        let video = service(&paths, events.clone())?;
        video.add(&[input])?;
        video.probe().await?;
        video.build_proxy(24).await?;
        video.seek(0.25)?;
        video.set_playing(true)?;
        while receiver.try_recv().is_ok() {}
        let session = paths.video_session_file();
        let original = fs::read(&session)?;
        for (requested, expected) in [(0.5, 0.5), (-1.0, 0.0), (2.0, 1.0)] {
            let id = video.scrub(requested).await?;
            let frame = video.frame(&id).ok_or("missing scrub frame")?;
            assert_eq!(frame.timestamp_secs, expected);
            assert_eq!((frame.width, frame.height), (32, 24));
            assert!(frame.bytes.starts_with(b"\x89PNG\r\n\x1a\n"));
            assert_eq!(video.playback().position, expected);
            assert_eq!(video.playlist().playlist[0].position, expected);
            assert_eq!(fs::read(&session)?, original);
            assert!(matches!(
                receiver.try_recv(),
                Err(broadcast::error::TryRecvError::Empty)
            ));
        }
        let strip = video.filmstrip(&[0.5, 0.0], 48).await?;
        for (_, png) in strip {
            assert_eq!(&png[16..24], &[0, 0, 0, 32, 0, 0, 0, 24]);
        }
        video.set_playing(false)?;
        assert_eq!(service(&paths, events.clone())?.playback().position, 1.0);
        video.step(-1)?;
        assert_eq!(service(&paths, events.clone())?.playback().position, 0.75);
        video.scrub(0.5).await?;
        video.shutdown().await;
        assert_eq!(service(&paths, events)?.playback().position, 0.5);
        assert!(matches!(video.scrub(0.0).await, Err(AppError::Closed)));
        Ok(())
    }
}
