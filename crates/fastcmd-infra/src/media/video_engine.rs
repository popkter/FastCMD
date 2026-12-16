use std::{
    collections::HashSet,
    fs,
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
    time::Duration,
};

use serde_json::Value;
use tokio::{process::Command, sync::watch};

use super::{MediaRuntimeLease, MediaRuntimeResolver};
use crate::{
    runtime::{
        background_process::{BackgroundProcess, OutputStream},
        runtime_environment::strip_verbatim_prefix,
    },
    InfraError,
};

#[derive(Clone, Debug, PartialEq)]
pub struct VideoMetadata {
    pub duration_secs: f64,
    pub fps: f64,
    /// Display dimensions, accounting for quarter turns in stream rotation metadata.
    pub width: u32,
    pub height: u32,
    pub has_audio: bool,
    pub codec_name: String,
    /// A fixed FFmpeg filter chosen here, never filter text supplied by the file.
    pub preview_color_filter: &'static str,
}

#[derive(Clone, Debug, PartialEq)]
pub struct FilmstripRequest {
    pub video_path: PathBuf,
    pub timestamps: Vec<f64>,
    pub thumb_height: u32,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub enum ScrubProxyState {
    #[default]
    Idle,
    Building,
    Ready(PathBuf),
    Failed(String),
}

pub fn parse_ffprobe_metadata(json: &str) -> Result<VideoMetadata, InfraError> {
    let document: Value = serde_json::from_str(json)?;
    let streams = document["streams"]
        .as_array()
        .ok_or_else(|| InfraError::Invalid("ffprobe returned no streams".into()))?;
    // Match FFmpeg's 0:V:0 stream selection, ignoring embedded cover art.
    let video = streams
        .iter()
        .find(|stream| {
            stream["codec_type"] == "video"
                && stream["disposition"]["attached_pic"] != 1
                && stream["disposition"]["timed_thumbnails"] != 1
        })
        .ok_or_else(|| InfraError::Invalid("no playable video stream".into()))?;
    let dimension = |key: &str| {
        video[key]
            .as_u64()
            .and_then(|n| u32::try_from(n).ok())
            .filter(|n| *n > 0)
            .ok_or_else(|| InfraError::Invalid(format!("invalid video {key}")))
    };
    let (mut width, mut height) = (dimension("width")?, dimension("height")?);
    let rotation = video["side_data_list"]
        .as_array()
        .and_then(|entries| entries.iter().find_map(|entry| number(&entry["rotation"])))
        .or_else(|| number(&video["tags"]["rotate"]));
    if rotation.is_some_and(|degrees| (degrees.rem_euclid(180.0) - 90.0).abs() < 0.01) {
        std::mem::swap(&mut width, &mut height);
    }
    let duration_secs = [&video["duration"], &document["format"]["duration"]]
        .into_iter()
        .filter_map(number)
        .find(|secs| *secs > 0.0)
        .ok_or_else(|| InfraError::Invalid("missing positive video duration".into()))?;
    // Unknown or variable rates may be reported as 0/0. Keep the legacy
    // preview's nominal 30 fps when neither rate is usable.
    let fps = ["avg_frame_rate", "r_frame_rate"]
        .iter()
        .filter_map(|key| frame_rate(&video[key]))
        .find(|fps| *fps < 1000.0)
        .unwrap_or(30.0);
    Ok(VideoMetadata {
        duration_secs,
        fps,
        width,
        height,
        has_audio: streams.iter().any(|stream| stream["codec_type"] == "audio"),
        codec_name: video["codec_name"].as_str().unwrap_or("unknown").into(),
        preview_color_filter: preview_color_filter(video, &document["format"]["tags"]),
    })
}

fn preview_color_filter(video: &Value, tags: &Value) -> &'static str {
    // swscale cannot negotiate YCgCo for either RGB frames or the scrub proxy.
    if video["color_space"] != "ycgco" {
        return "";
    }
    // Some Android AVC encoders signal YCgCo for BT.601 screen recordings.
    // Limit the reinterpretation to the observed scrcpy metadata combination.
    if video["codec_name"] == "h264"
        && video["color_transfer"] == "smpte170m"
        && matches!(video["color_primaries"].as_str(), None | Some("unknown"))
        && tags["comment"]
            .as_str()
            .is_some_and(|comment| comment.starts_with("Recorded by scrcpy "))
    {
        return "setparams=colorspace=smpte170m";
    }
    // Preserve genuine YCgCo content by converting its samples before scale.
    "zscale=matrixin=ycgco:matrix=bt709"
}

fn number(value: &Value) -> Option<f64> {
    value
        .as_f64()
        .or_else(|| value.as_str()?.parse().ok())
        .filter(|n| n.is_finite())
}

fn frame_rate(value: &Value) -> Option<f64> {
    let rate = if let Some((num, den)) = value.as_str().and_then(|s| s.split_once('/')) {
        num.parse::<f64>().ok()? / den.parse::<f64>().ok()?
    } else {
        number(value)?
    };
    (rate.is_finite() && rate > 0.0).then_some(rate)
}

/// Existing local files in selection order, with aliases collapsed.
pub fn local_video_paths(candidates: &[PathBuf]) -> Vec<PathBuf> {
    const EXTENSIONS: &[&str] = &["mp4", "mov", "mkv", "webm", "avi", "m4v", "ts"];
    let mut seen = HashSet::new();
    candidates
        .iter()
        .filter(|p| {
            p.extension()
                .and_then(|ext| ext.to_str())
                .is_some_and(|ext| {
                    EXTENSIONS
                        .iter()
                        .any(|supported| ext.eq_ignore_ascii_case(supported))
                })
                && p.is_file()
        })
        .filter_map(|p| fs::canonicalize(p).ok())
        .map(strip_verbatim_prefix)
        .filter(|p| seen.insert(p.clone()))
        .collect()
}

fn normalized_input(path: &Path) -> Result<PathBuf, InfraError> {
    let abs = std::path::absolute(path)?;
    Ok(strip_verbatim_prefix(abs))
}

pub struct VideoEngine {
    runtime: Arc<MediaRuntimeResolver>,
    runner: BackgroundProcess,
}

impl VideoEngine {
    pub fn new(runtime: Arc<MediaRuntimeResolver>, runner: BackgroundProcess) -> Self {
        Self { runtime, runner }
    }

    pub async fn probe_metadata(&self, video_path: &Path) -> Result<VideoMetadata, InfraError> {
        let (_cancel, cancelled) = watch::channel(false);
        self.probe_metadata_cancelable(video_path, &cancelled).await
    }

    pub async fn probe_metadata_cancelable(
        &self,
        video_path: &Path,
        cancelled: &watch::Receiver<bool>,
    ) -> Result<VideoMetadata, InfraError> {
        let runtime = self.runtime.acquire()?;
        let mut cmd = Command::new(&runtime.runtime.ffprobe);
        cmd.args([
            "-v",
            "error",
            "-show_entries",
            concat!(
                "format=duration:format_tags=comment:stream=codec_type,codec_name,width,height,duration,avg_frame_rate,r_frame_rate",
                ",color_space,color_transfer,color_primaries",
                ":stream_disposition=attached_pic,timed_thumbnails:stream_tags=rotate:stream_side_data=rotation"
            ),
            "-of",
            "json",
            "-i",
        ])
        .arg(normalized_input(video_path)?);
        let bytes = self
            .run(&mut cmd, Duration::from_secs(30), cancelled)
            .await?;
        let json = std::str::from_utf8(&bytes)
            .map_err(|err| InfraError::Invalid(format!("invalid ffprobe output: {err}")))?;
        parse_ffprobe_metadata(json)
    }

    /// Return a single PNG image, downscaled to fit the optional maximum height.
    pub async fn extract_frame(
        &self,
        video_path: &Path,
        timestamp_secs: f64,
        max_height: Option<u32>,
    ) -> Result<Vec<u8>, InfraError> {
        let (_cancel, cancelled) = watch::channel(false);
        self.extract_frame_cancelable(video_path, timestamp_secs, max_height, &cancelled)
            .await
    }

    pub async fn extract_frame_cancelable(
        &self,
        video_path: &Path,
        timestamp_secs: f64,
        max_height: Option<u32>,
        cancelled: &watch::Receiver<bool>,
    ) -> Result<Vec<u8>, InfraError> {
        if !timestamp_secs.is_finite() || timestamp_secs < 0.0 || max_height == Some(0) {
            return Err(InfraError::Invalid(
                "invalid frame timestamp or height".into(),
            ));
        }
        let metadata = self
            .probe_metadata_cancelable(video_path, cancelled)
            .await?;
        self.extract_frame_with_metadata_cancelable(
            video_path,
            timestamp_secs,
            max_height,
            &metadata,
            cancelled,
        )
        .await
    }

    /// Reuse the selected stream's timing and color handling during playback.
    pub async fn extract_frame_with_metadata(
        &self,
        video_path: &Path,
        timestamp_secs: f64,
        max_height: Option<u32>,
        metadata: &VideoMetadata,
    ) -> Result<Vec<u8>, InfraError> {
        let (_cancel, cancelled) = watch::channel(false);
        self.extract_frame_with_metadata_cancelable(
            video_path,
            timestamp_secs,
            max_height,
            metadata,
            &cancelled,
        )
        .await
    }

    pub async fn extract_frame_with_metadata_cancelable(
        &self,
        video_path: &Path,
        timestamp_secs: f64,
        max_height: Option<u32>,
        metadata: &VideoMetadata,
        cancelled: &watch::Receiver<bool>,
    ) -> Result<Vec<u8>, InfraError> {
        let duration = metadata.duration_secs;
        let fps = metadata.fps;
        if !timestamp_secs.is_finite() || timestamp_secs < 0.0 || max_height == Some(0) {
            return Err(InfraError::Invalid(
                "invalid frame timestamp or height".into(),
            ));
        }
        let mut timestamp = timestamp_secs;
        if duration.is_finite() && duration > 0.0 && fps.is_finite() && fps > 0.0 {
            let frame = 1.0 / fps;
            // Interactive callers clamp positions to duration. Preserve the
            // extraction API's error for timestamps well outside the video.
            if timestamp_secs > duration + 0.5 * frame {
                return Err(InfraError::Invalid(format!(
                    "no video frame at {timestamp_secs}s"
                )));
            }
            let upper = if duration > frame {
                duration - 0.5 * frame
            } else {
                0.0
            };
            timestamp = timestamp.min(upper.max(0.0));
            // At the end, target the start of the last nominal frame so input
            // seeking does not discard that frame while looking for a later PTS.
            if timestamp >= upper {
                timestamp = (duration - frame).max(0.0);
            }
        }
        let retry_distance = 0.05_f64.max(1.5 / fps.max(1.0));
        let extract = |option, time| {
            self.extract_at(
                video_path,
                option,
                time,
                max_height,
                metadata.preview_color_filter,
                cancelled,
            )
        };
        match extract("-ss", timestamp).await {
            Ok(bytes) if !bytes.is_empty() => return Ok(bytes),
            Err(error) if duration > 0.0 && timestamp + retry_distance < duration => {
                return Err(error)
            }
            _ => {}
        }
        let previous = (timestamp - retry_distance).max(0.0);
        if let Ok(bytes) = extract("-ss", previous).await {
            if !bytes.is_empty() {
                return Ok(bytes);
            }
        }
        let bytes = extract("-sseof", -0.25).await?;
        if bytes.is_empty() {
            return Err(InfraError::Invalid(format!(
                "no video frame at {timestamp_secs}s"
            )));
        }
        Ok(bytes)
    }

    async fn extract_at(
        &self,
        video_path: &Path,
        seek_option: &str,
        timestamp: f64,
        max_height: Option<u32>,
        color_filter: &str,
        cancelled: &watch::Receiver<bool>,
    ) -> Result<Vec<u8>, InfraError> {
        let (mut cmd, _runtime) = self.ffmpeg()?;
        cmd.arg(seek_option)
            .arg(format!("{timestamp:.6}"))
            .arg("-i")
            .arg(normalized_input(video_path)?)
            .args(["-map", "0:V:0", "-frames:v", "1"]);
        let mut filters = Vec::new();
        if !color_filter.is_empty() {
            filters.push(color_filter.to_owned());
        }
        if let Some(height) = max_height {
            filters.push(format!("scale=-1:'min(ih,{height})'"));
        }
        if seek_option == "-sseof" {
            // Decode the last quarter-second and output its final frame.
            filters.push("reverse".into());
            cmd.args(["-update", "1"]);
        }
        if !filters.is_empty() {
            cmd.arg("-vf").arg(filters.join(","));
        }
        cmd.args([
            "-c:v",
            "png",
            "-compression_level",
            "1",
            "-f",
            "image2pipe",
            "pipe:1",
        ]);
        self.run(&mut cmd, Duration::from_secs(60), cancelled).await
    }

    /// Keep request order, including repeated timestamps.
    pub async fn generate_filmstrip(
        &self,
        video_path: &Path,
        timestamps: &[f64],
        thumb_height: u32,
    ) -> Result<Vec<(f64, Vec<u8>)>, InfraError> {
        let (_cancel, cancelled) = watch::channel(false);
        self.generate_filmstrip_cancelable(video_path, timestamps, thumb_height, &cancelled)
            .await
    }

    pub async fn generate_filmstrip_cancelable(
        &self,
        video_path: &Path,
        timestamps: &[f64],
        thumb_height: u32,
        cancelled: &watch::Receiver<bool>,
    ) -> Result<Vec<(f64, Vec<u8>)>, InfraError> {
        if thumb_height == 0 {
            return Err(InfraError::Invalid(
                "thumbnail height must be positive".into(),
            ));
        }
        if timestamps.is_empty() {
            return Ok(Vec::new());
        }
        let metadata = self
            .probe_metadata_cancelable(video_path, cancelled)
            .await?;
        self.generate_filmstrip_with_metadata_cancelable(
            video_path,
            timestamps,
            thumb_height,
            &metadata,
            cancelled,
        )
        .await
    }

    /// Extract up to four frames concurrently using already-probed metadata.
    pub async fn generate_filmstrip_with_metadata(
        &self,
        video_path: &Path,
        timestamps: &[f64],
        thumb_height: u32,
        metadata: &VideoMetadata,
    ) -> Result<Vec<(f64, Vec<u8>)>, InfraError> {
        let (_cancel, cancelled) = watch::channel(false);
        self.generate_filmstrip_with_metadata_cancelable(
            video_path,
            timestamps,
            thumb_height,
            metadata,
            &cancelled,
        )
        .await
    }

    pub async fn generate_filmstrip_with_metadata_cancelable(
        &self,
        video_path: &Path,
        timestamps: &[f64],
        thumb_height: u32,
        metadata: &VideoMetadata,
        cancelled: &watch::Receiver<bool>,
    ) -> Result<Vec<(f64, Vec<u8>)>, InfraError> {
        if thumb_height == 0 {
            return Err(InfraError::Invalid(
                "thumbnail height must be positive".into(),
            ));
        }
        // Every decoder observes cancellation and reaps its process. Await all
        // four even when one fails before releasing the caller's media lease.
        let extract = |offset| async move {
            let mut frames = Vec::new();
            for (index, &timestamp) in timestamps.iter().enumerate().skip(offset).step_by(4) {
                let png = self
                    .extract_frame_with_metadata_cancelable(
                        video_path,
                        timestamp,
                        Some(thumb_height),
                        metadata,
                        cancelled,
                    )
                    .await?;
                frames.push((index, (timestamp, png)));
            }
            Ok::<_, InfraError>(frames)
        };
        let (first, second, third, fourth) = tokio::join!(
            Box::pin(extract(0)),
            Box::pin(extract(1)),
            Box::pin(extract(2)),
            Box::pin(extract(3)),
        );
        let mut strip = first?;
        strip.extend(second?);
        strip.extend(third?);
        strip.extend(fourth?);
        strip.sort_unstable_by_key(|(index, _)| *index);
        let strip = strip.into_iter().map(|(_, frame)| frame).collect();
        Ok(strip)
    }

    /// Encode a video-only all-intra H.264/MP4 proxy. Publish it only after
    /// FFmpeg completes so readers and retries never observe a partial proxy.
    pub async fn build_scrub_proxy(
        &self,
        video_path: &Path,
        output_path: &Path,
        max_height: u32,
    ) -> Result<(), InfraError> {
        let (_cancel, cancelled) = watch::channel(false);
        self.build_scrub_proxy_cancelable(video_path, output_path, max_height, &cancelled)
            .await
    }

    pub async fn build_scrub_proxy_cancelable(
        &self,
        video_path: &Path,
        output_path: &Path,
        max_height: u32,
        cancelled: &watch::Receiver<bool>,
    ) -> Result<(), InfraError> {
        if max_height < 2 {
            return Err(InfraError::Invalid(
                "proxy height must be at least two pixels".into(),
            ));
        }
        let video_canonical = fs::canonicalize(video_path)?;
        let video = strip_verbatim_prefix(video_canonical.clone());
        let output = normalized_input(output_path)?;
        if output
            .canonicalize()
            .is_ok_and(|dest| dest == video_canonical)
        {
            return Err(InfraError::Invalid(
                "proxy destination is the input video".into(),
            ));
        }
        let parent = output
            .parent()
            .ok_or_else(|| InfraError::Invalid("missing proxy directory".into()))?;
        let metadata = self.probe_metadata_cancelable(&video, cancelled).await?;
        let scale = format!("scale=-2:'max(2,trunc(min(ih,{max_height})/2)*2)'");
        let filters = if metadata.preview_color_filter.is_empty() {
            scale
        } else {
            format!("{},{scale}", metadata.preview_color_filter)
        };
        let temp = tempfile::NamedTempFile::new_in(parent)?.into_temp_path();
        let (mut cmd, _runtime) = self.ffmpeg()?;
        cmd.args(["-abort_on", "empty_output", "-i"])
            .arg(video)
            .args(["-map", "0:V:0", "-vf"])
            .arg(filters)
            .args([
                "-c:v",
                "libx264",
                "-preset",
                "ultrafast",
                "-threads",
                "2",
                "-crf",
                "24",
                "-g",
                "1",
                "-pix_fmt",
                "yuv420p",
                "-fps_mode",
                "passthrough",
                "-movflags",
                "+faststart",
                "-f",
                "mp4",
                "-y",
            ])
            .arg(&*temp);
        self.run(&mut cmd, Duration::from_secs(3600), cancelled)
            .await?;
        if fs::metadata(&temp)?.len() == 0 {
            return Err(InfraError::Invalid("FFmpeg produced an empty proxy".into()));
        }
        temp.persist(output).map_err(|err| err.error)?;
        Ok(())
    }

    fn ffmpeg(&self) -> Result<(Command, MediaRuntimeLease), InfraError> {
        let runtime = self.runtime.acquire()?;
        let mut cmd = Command::new(&runtime.runtime.ffmpeg);
        cmd.args(["-nostdin", "-v", "error"]);
        Ok((cmd, runtime))
    }

    async fn run(
        &self,
        cmd: &mut Command,
        limit: Duration,
        cancelled: &watch::Receiver<bool>,
    ) -> Result<Vec<u8>, InfraError> {
        if *cancelled.borrow() {
            return Err(
                std::io::Error::new(std::io::ErrorKind::Interrupted, "process stopped").into(),
            );
        }
        let stdout = Mutex::new(Vec::new());
        let stderr = Mutex::new(Vec::new());
        let status = self
            .runner
            .spawn(cmd)?
            .wait_until(
                limit,
                |stream, chunk| match stream {
                    OutputStream::Stdout => stdout
                        .lock()
                        .unwrap_or_else(|err| err.into_inner())
                        .extend_from_slice(chunk),
                    OutputStream::Stderr => {
                        let mut log = stderr.lock().unwrap_or_else(|err| err.into_inner());
                        let remaining = (16 * 1024usize).saturating_sub(log.len());
                        log.extend_from_slice(&chunk[..remaining.min(chunk.len())]);
                    }
                },
                async {
                    let mut cancelled = cancelled.clone();
                    // A dropped sender is not cancellation for compatibility callers.
                    if cancelled.wait_for(|cancelled| *cancelled).await.is_err() {
                        std::future::pending::<()>().await;
                    }
                },
            )
            .await?;
        if !status.success() {
            let log = stderr.into_inner().unwrap_or_else(|err| err.into_inner());
            return Err(InfraError::Invalid(format!(
                "{} exited with {status}: {}",
                cmd.as_std().get_program().to_string_lossy(),
                String::from_utf8_lossy(&log).trim()
            )));
        }
        Ok(stdout.into_inner().unwrap_or_else(|err| err.into_inner()))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use fastcmd_platform::create_platform_integration;

    const CANCELLATION_FIXTURE: &str = "media::video_engine::tests::cancellation_process_fixture";

    // Run only as a child of the cancellation test. Its descendant holds a real
    // Windows file handle, so returning before the tree exits fails cleanup.
    #[test]
    #[ignore = "child-process fixture for cancelling_process_reaps_descendants"]
    fn cancellation_process_fixture() -> Result<(), Box<dyn std::error::Error>> {
        let Some(file) = std::env::var_os("FASTCMD_MEDIA_CANCEL_FILE") else {
            return Ok(());
        };
        if std::env::var_os("FASTCMD_MEDIA_CANCEL_DESCENDANT").is_none() {
            let mut command = std::process::Command::new(std::env::current_exe()?);
            command.args(["--ignored", "--exact", CANCELLATION_FIXTURE]);
            command.env("FASTCMD_MEDIA_CANCEL_DESCENDANT", "1");
            #[cfg(windows)]
            {
                use std::os::windows::process::CommandExt;
                command.creation_flags(0x0800_0000);
            }
            command.spawn()?.wait()?;
        } else {
            let mut options = fs::OpenOptions::new();
            options.write(true).create_new(true);
            #[cfg(windows)]
            {
                use std::os::windows::fs::OpenOptionsExt;
                options.share_mode(0);
            }
            let _held_file = options.open(&file)?;
            fs::write(Path::new(&file).with_extension("ready"), [])?;
            std::thread::sleep(Duration::from_secs(10));
        }
        Ok(())
    }

    #[tokio::test]
    async fn cancelling_process_reaps_descendants() -> Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        let held_file = dir.path().join("held.bin");
        let engine = VideoEngine::new(
            Arc::new(MediaRuntimeResolver::managed(
                fastcmd_domain::AppPaths::new(dir.path()),
            )),
            BackgroundProcess::new(create_platform_integration().process_terminator()),
        );
        let mut command = Command::new(std::env::current_exe()?);
        command.args(["--ignored", "--exact", CANCELLATION_FIXTURE]);
        command.env("FASTCMD_MEDIA_CANCEL_FILE", &held_file);
        let (cancel, cancelled) = watch::channel(false);
        let task = tokio::spawn(async move {
            engine
                .run(&mut command, Duration::from_secs(60), &cancelled)
                .await
        });
        tokio::time::timeout(Duration::from_secs(5), async {
            while !held_file.with_extension("ready").exists() {
                tokio::time::sleep(Duration::from_millis(10)).await;
            }
        })
        .await?;
        #[cfg(windows)]
        assert!(fs::remove_file(&held_file).is_err());
        cancel.send_replace(true);
        let result = tokio::time::timeout(Duration::from_secs(5), task).await??;
        assert!(
            matches!(result, Err(InfraError::Io(ref error)) if error.kind() == std::io::ErrorKind::Interrupted),
            "{result:?}"
        );
        fs::remove_file(held_file)?;
        Ok(())
    }

    #[cfg(windows)]
    #[test]
    fn local_video_paths_strip_verbatim_prefix() -> Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        let video = dir.path().join("source.mp4");
        fs::write(&video, [])?;
        let canonical = video.canonicalize()?;
        let paths = local_video_paths(&[video, canonical.clone()]);
        assert_eq!(paths, [strip_verbatim_prefix(canonical)]);
        assert!(!paths[0].to_string_lossy().starts_with(r"\\?\"));
        Ok(())
    }

    #[tokio::test]
    async fn ycgco_frames_filmstrips_and_proxies() -> Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        let runtime = Arc::new(MediaRuntimeResolver::development(
            fastcmd_domain::AppPaths::new(dir.path().join("data")),
            &Path::new(env!("CARGO_MANIFEST_DIR")).join("../../resources"),
        ));
        let Ok(resolved) = runtime.resolve() else {
            return Ok(());
        };
        let engine = VideoEngine::new(
            runtime,
            BackgroundProcess::new(create_platform_integration().process_terminator()),
        );
        let (_cancel, cancelled) = watch::channel(false);
        for comment in ["Recorded by scrcpy 4.0", "Other encoder"] {
            let source = dir.path().join(format!("{comment}.mp4"));
            let mut command = Command::new(&resolved.ffmpeg);
            command.args([
                "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=64x48:rate=8:duration=1",
                "-c:v", "libx264", "-bsf:v",
                "h264_metadata=colour_primaries=2:transfer_characteristics=6:matrix_coefficients=8",
                "-metadata", &format!("comment={comment}"),
            ]).arg(&source);
            engine
                .run(&mut command, Duration::from_secs(30), &cancelled)
                .await?;
            let meta = engine.probe_metadata(&source).await?;
            assert!(!meta.preview_color_filter.is_empty());
            let png = engine
                .extract_frame_with_metadata(&source, 0.0, None, &meta)
                .await?;
            assert!(png.starts_with(b"\x89PNG\r\n\x1a\n"));
            let strip = engine
                .generate_filmstrip(&source, &[0.0, 0.5, 1.0], 12)
                .await?;
            assert_eq!(strip.len(), 3);
            let proxy = dir.path().join(format!("proxy-{comment}.mp4"));
            engine.build_scrub_proxy(&source, &proxy, 24).await?;
            let proxy_meta = engine.probe_metadata(&proxy).await?;
            assert_eq!(proxy_meta.preview_color_filter, "");
            assert_eq!(proxy_meta.height, 24);
            assert!(!engine.extract_frame(&proxy, 0.0, None).await?.is_empty());
        }
        Ok(())
    }

    #[tokio::test]
    async fn extracts_frames_through_eof() -> Result<(), Box<dyn std::error::Error>> {
        let dir = tempfile::tempdir()?;
        let runtime = Arc::new(MediaRuntimeResolver::development(
            fastcmd_domain::AppPaths::new(dir.path().join("data")),
            &Path::new(env!("CARGO_MANIFEST_DIR")).join("../../resources"),
        ));
        let Ok(resolved) = runtime.resolve() else {
            return Ok(());
        };
        let video = dir.path().join("eof.mp4");
        let engine = VideoEngine::new(
            runtime,
            BackgroundProcess::new(create_platform_integration().process_terminator()),
        );
        let mut command = Command::new(resolved.ffmpeg);
        command
            .args([
                "-hide_banner",
                "-loglevel",
                "error",
                "-f",
                "lavfi",
                "-i",
                "testsrc2=size=64x48:rate=24:duration=3",
                "-f",
                "lavfi",
                "-i",
                "sine=frequency=440:duration=3",
                "-c:v",
                "libx264",
                "-c:a",
                "aac",
                "-t",
                "3",
            ])
            .arg(&video);
        let (_cancel, cancelled) = watch::channel(false);
        engine
            .run(&mut command, Duration::from_secs(30), &cancelled)
            .await?;
        let last = engine.extract_frame(&video, 2.958333, None).await?;
        for time in [0.0, 1.5, 2.958333, 2.9791666667, 3.0] {
            let png = engine.extract_frame(&video, time, None).await?;
            assert!(png.starts_with(b"\x89PNG\r\n\x1a\n"), "timestamp {time}");
            if time >= 2.958333 {
                assert_eq!(png, last, "final frame at {time}");
            }
        }
        let fallback = engine
            .extract_at(&video, "-sseof", -0.25, None, "", &cancelled)
            .await?;
        assert_eq!(fallback, last, "fallback returns the final frame");
        let timestamps = [3.0, 0.0, 1.5, 0.0, 2.0, 3.0];
        let strip = engine.generate_filmstrip(&video, &timestamps, 24).await?;
        assert_eq!(
            strip.iter().map(|(time, _)| *time).collect::<Vec<_>>(),
            timestamps
        );
        for (_, png) in &strip {
            assert!(png.starts_with(b"\x89PNG\r\n\x1a\n"));
            assert_eq!(&png[16..24], &[0, 0, 0, 32, 0, 0, 0, 24]);
        }
        assert_eq!(strip[0].1, strip[5].1);
        assert_eq!(strip[1].1, strip[3].1);
        assert_ne!(strip[0].1, strip[1].1);
        Ok(())
    }
}
