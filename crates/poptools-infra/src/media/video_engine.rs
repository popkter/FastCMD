use std::{
    collections::HashSet,
    env, fs,
    path::{Path, PathBuf},
    sync::Mutex,
    time::Duration,
};

use serde_json::Value;
use tokio::process::Command;

use crate::{
    runtime::{
        background_process::{BackgroundProcess, OutputStream},
        runtime_environment::{resolve_shim_target, strip_verbatim_prefix},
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
    })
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

fn resolve_media_binary(configured: &Path) -> Result<PathBuf, InfraError> {
    if configured.components().count() > 1 {
        return Ok(strip_verbatim_prefix(configured.to_path_buf()));
    }
    let stem = configured
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or("ffmpeg");
    let exe_name = format!("{stem}{}", env::consts::EXE_SUFFIX);
    let mut dirs: Vec<PathBuf> = Vec::new();
    if let Ok(exe) = env::current_exe() {
        if let Some(exe_dir) = exe.parent() {
            dirs.push(exe_dir.join("runtime").join("ffmpeg"));
            dirs.push(exe_dir.join("resources").join("ffmpeg"));
            dirs.push(exe_dir.to_path_buf());
        }
    }
    if let Some(path_env) = env::var_os("PATH") {
        dirs.extend(env::split_paths(&path_env).filter(|d| d.is_absolute()));
    }
    #[cfg(windows)]
    {
        if let Some(home) = env::var_os("USERPROFILE").map(PathBuf::from) {
            dirs.push(
                home.join("scoop")
                    .join("apps")
                    .join("ffmpeg")
                    .join("current")
                    .join("bin"),
            );
            dirs.push(home.join("scoop").join("shims"));
        }
        if let Some(local) = env::var_os("LOCALAPPDATA").map(PathBuf::from) {
            dirs.push(local.join("Microsoft").join("WinGet").join("Links"));
        }
        if let Some(pf) = env::var_os("ProgramFiles").map(PathBuf::from) {
            dirs.push(pf.join("ffmpeg").join("bin"));
            dirs.push(pf.join("FFmpeg").join("bin"));
        }
        dirs.push(PathBuf::from(r"C:\ffmpeg\bin"));
    }
    for dir in dirs {
        let candidate = dir.join(&exe_name);
        if candidate.is_file() {
            return Ok(resolve_shim_target(&candidate));
        }
    }
    Err(InfraError::Invalid(format!(
        "未找到 {exe_name}，请安装 FFmpeg 并加入系统 PATH 后重试"
    )))
}

fn normalized_input(path: &Path) -> Result<PathBuf, InfraError> {
    let abs = std::path::absolute(path)?;
    Ok(strip_verbatim_prefix(abs))
}

pub struct VideoEngine {
    ffprobe: PathBuf,
    ffmpeg: PathBuf,
    runner: BackgroundProcess,
}

impl VideoEngine {
    pub fn new(
        ffprobe: impl Into<PathBuf>,
        ffmpeg: impl Into<PathBuf>,
        runner: BackgroundProcess,
    ) -> Self {
        Self {
            ffprobe: ffprobe.into(),
            ffmpeg: ffmpeg.into(),
            runner,
        }
    }

    pub async fn probe_metadata(&self, video_path: &Path) -> Result<VideoMetadata, InfraError> {
        let ffprobe = resolve_media_binary(&self.ffprobe)?;
        let mut cmd = Command::new(&ffprobe);
        cmd.args([
            "-v",
            "error",
            "-show_entries",
            concat!(
                "format=duration:stream=codec_type,codec_name,width,height,duration,avg_frame_rate,r_frame_rate",
                ":stream_disposition=attached_pic,timed_thumbnails:stream_tags=rotate:stream_side_data=rotation"
            ),
            "-of",
            "json",
            "-i",
        ])
        .arg(normalized_input(video_path)?);
        let bytes = self.run(&mut cmd, Duration::from_secs(30)).await?;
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
        if !timestamp_secs.is_finite() || timestamp_secs < 0.0 || max_height == Some(0) {
            return Err(InfraError::Invalid(
                "invalid frame timestamp or height".into(),
            ));
        }
        let metadata = self.probe_metadata(video_path).await?;
        self.extract_frame_with_metadata(
            video_path,
            timestamp_secs,
            max_height,
            metadata.duration_secs,
            metadata.fps,
        )
        .await
    }

    /// Extract using already-probed timing information during interactive playback.
    pub async fn extract_frame_with_metadata(
        &self,
        video_path: &Path,
        timestamp_secs: f64,
        max_height: Option<u32>,
        duration: f64,
        fps: f64,
    ) -> Result<Vec<u8>, InfraError> {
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
        match self
            .extract_at(video_path, "-ss", timestamp, max_height)
            .await
        {
            Ok(bytes) if !bytes.is_empty() => return Ok(bytes),
            Err(error) if duration > 0.0 && timestamp + retry_distance < duration => {
                return Err(error)
            }
            _ => {}
        }
        let previous = (timestamp - retry_distance).max(0.0);
        if let Ok(bytes) = self
            .extract_at(video_path, "-ss", previous, max_height)
            .await
        {
            if !bytes.is_empty() {
                return Ok(bytes);
            }
        }
        let bytes = self
            .extract_at(video_path, "-sseof", -0.25, max_height)
            .await?;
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
    ) -> Result<Vec<u8>, InfraError> {
        let mut cmd = self.ffmpeg()?;
        cmd.arg(seek_option)
            .arg(format!("{timestamp:.6}"))
            .arg("-i")
            .arg(normalized_input(video_path)?)
            .args(["-map", "0:V:0", "-frames:v", "1"]);
        let mut filters = Vec::new();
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
        self.run(&mut cmd, Duration::from_secs(60)).await
    }

    /// Keep request order, including repeated timestamps.
    pub async fn generate_filmstrip(
        &self,
        video_path: &Path,
        timestamps: &[f64],
        thumb_height: u32,
    ) -> Result<Vec<(f64, Vec<u8>)>, InfraError> {
        if thumb_height == 0 {
            return Err(InfraError::Invalid(
                "thumbnail height must be positive".into(),
            ));
        }
        if timestamps.is_empty() {
            return Ok(Vec::new());
        }
        let metadata = self.probe_metadata(video_path).await?;
        self.generate_filmstrip_with_metadata(
            video_path,
            timestamps,
            thumb_height,
            metadata.duration_secs,
            metadata.fps,
        )
        .await
    }

    /// Extract up to four frames concurrently using already-probed timing.
    pub async fn generate_filmstrip_with_metadata(
        &self,
        video_path: &Path,
        timestamps: &[f64],
        thumb_height: u32,
        duration: f64,
        fps: f64,
    ) -> Result<Vec<(f64, Vec<u8>)>, InfraError> {
        if thumb_height == 0 {
            return Err(InfraError::Invalid(
                "thumbnail height must be positive".into(),
            ));
        }
        // Borrow the engine directly so cancelling the request also drops all
        // active decoders. Retain indices to restore order after extraction.
        let extract = |offset| async move {
            let mut frames = Vec::new();
            for (index, &timestamp) in timestamps.iter().enumerate().skip(offset).step_by(4) {
                let png = self
                    .extract_frame_with_metadata(
                        video_path,
                        timestamp,
                        Some(thumb_height),
                        duration,
                        fps,
                    )
                    .await?;
                frames.push((index, (timestamp, png)));
            }
            Ok::<_, InfraError>(frames)
        };
        let (mut strip, second, third, fourth) = tokio::try_join!(
            Box::pin(extract(0)),
            Box::pin(extract(1)),
            Box::pin(extract(2)),
            Box::pin(extract(3)),
        )?;
        strip.extend(second);
        strip.extend(third);
        strip.extend(fourth);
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
        let temp = tempfile::NamedTempFile::new_in(parent)?.into_temp_path();
        let mut cmd = self.ffmpeg()?;
        cmd.args(["-abort_on", "empty_output", "-i"])
            .arg(video)
            .args(["-map", "0:V:0", "-vf"])
            .arg(format!("scale=-2:'max(2,trunc(min(ih,{max_height})/2)*2)'"))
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
        self.run(&mut cmd, Duration::from_secs(3600)).await?;
        if fs::metadata(&temp)?.len() == 0 {
            return Err(InfraError::Invalid("FFmpeg produced an empty proxy".into()));
        }
        temp.persist(output).map_err(|err| err.error)?;
        Ok(())
    }

    fn ffmpeg(&self) -> Result<Command, InfraError> {
        let ffmpeg = resolve_media_binary(&self.ffmpeg)?;
        let mut cmd = Command::new(&ffmpeg);
        cmd.args(["-nostdin", "-v", "error"]);
        Ok(cmd)
    }

    async fn run(&self, cmd: &mut Command, limit: Duration) -> Result<Vec<u8>, InfraError> {
        let stdout = Mutex::new(Vec::new());
        let stderr = Mutex::new(Vec::new());
        let status = self
            .runner
            .run(cmd, limit, |stream, chunk| match stream {
                OutputStream::Stdout => stdout
                    .lock()
                    .unwrap_or_else(|err| err.into_inner())
                    .extend_from_slice(chunk),
                OutputStream::Stderr => {
                    let mut log = stderr.lock().unwrap_or_else(|err| err.into_inner());
                    let remaining = (16 * 1024usize).saturating_sub(log.len());
                    log.extend_from_slice(&chunk[..remaining.min(chunk.len())]);
                }
            })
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
    use poptools_platform::create_platform_integration;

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
    async fn extracts_frames_through_eof() -> Result<(), Box<dyn std::error::Error>> {
        let Ok(ffmpeg) = resolve_media_binary(Path::new("ffmpeg")) else {
            return Ok(());
        };
        let dir = tempfile::tempdir()?;
        let video = dir.path().join("eof.mp4");
        let engine = VideoEngine::new(
            "ffprobe",
            &ffmpeg,
            BackgroundProcess::new(create_platform_integration().process_terminator()),
        );
        let mut command = Command::new(ffmpeg);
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
        engine.run(&mut command, Duration::from_secs(30)).await?;
        let last = engine.extract_frame(&video, 2.958333, None).await?;
        for time in [0.0, 1.5, 2.958333, 2.9791666667, 3.0] {
            let png = engine.extract_frame(&video, time, None).await?;
            assert!(png.starts_with(b"\x89PNG\r\n\x1a\n"), "timestamp {time}");
            if time >= 2.958333 {
                assert_eq!(png, last, "final frame at {time}");
            }
        }
        let fallback = engine.extract_at(&video, "-sseof", -0.25, None).await?;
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
