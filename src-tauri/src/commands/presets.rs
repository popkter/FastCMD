use crate::state::{AppState, CommandResult};
use poptools_app::{
    features::{recording::RecordingStatus, video_preview::VideoState},
    AppError, PresetDescriptor,
};
use poptools_domain::ConfigRepository;
use poptools_infra::{
    android::{AdbDevice, AndroidDisplay},
    media::CachedFrame,
    runtime::runtime_environment::strip_verbatim_prefix,
};
use serde::Deserialize;
use std::{path::PathBuf, sync::Arc};
use tauri::{AppHandle, Manager, State};

#[derive(Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PlaybackSetting {
    Playing(bool),
    Rate(f64),
    Volume(f64),
    Resolution(Option<u32>),
}

#[tauri::command]
pub async fn list_presets(state: State<'_, AppState>) -> CommandResult<Vec<PresetDescriptor>> {
    Ok(state.container.preset_registry.all())
}

#[tauri::command]
pub async fn android_list_devices(state: State<'_, AppState>) -> CommandResult<Vec<AdbDevice>> {
    state
        .container
        .android
        .list_devices(&state.container.config_repo.load()?)
        .await
        .map_err(Into::into)
}

#[tauri::command]
pub async fn android_list_displays(
    state: State<'_, AppState>,
    serial: String,
) -> CommandResult<Vec<AndroidDisplay>> {
    state
        .container
        .android
        .list_displays(&state.container.config_repo.load()?, &serial)
        .await
        .map_err(Into::into)
}

#[tauri::command]
pub async fn recording_start(state: State<'_, AppState>, serial: String) -> CommandResult<()> {
    state.container.recording.start(&serial).map_err(Into::into)
}

#[tauri::command]
pub async fn recording_stop(state: State<'_, AppState>) -> CommandResult<PathBuf> {
    state.container.recording.stop().await.map_err(Into::into)
}

#[tauri::command]
pub async fn recording_export(
    state: State<'_, AppState>,
    parent: PathBuf,
) -> CommandResult<PathBuf> {
    state
        .container
        .recording
        .export(&parent)
        .map_err(Into::into)
}

#[tauri::command]
pub async fn recording_status(state: State<'_, AppState>) -> CommandResult<RecordingStatus> {
    Ok(state.container.recording.status())
}

#[tauri::command]
pub async fn video_get_state(state: State<'_, AppState>) -> CommandResult<VideoState> {
    Ok(state.container.video_preview.snapshot())
}

#[tauri::command]
pub async fn video_open_source(
    state: State<'_, AppState>,
    app: AppHandle,
) -> CommandResult<PathBuf> {
    let path = state
        .container
        .video_preview
        .playlist()
        .selected
        .ok_or_else(|| AppError::NotFound("selected video".into()))?;
    let media = poptools_infra::media::local_video_paths(&[path])
        .pop()
        .map(strip_verbatim_prefix)
        .ok_or_else(|| AppError::Invalid("expected a local video".into()))?;
    app.asset_protocol_scope().allow_file(&media)?;
    Ok(media)
}

#[tauri::command]
pub async fn video_probe(state: State<'_, AppState>) -> CommandResult<()> {
    state.container.video_preview.probe().await?;
    Ok(())
}

#[tauri::command]
pub async fn video_add_files(state: State<'_, AppState>, files: Vec<PathBuf>) -> CommandResult<()> {
    state
        .container
        .video_preview
        .add(&files)
        .map_err(Into::into)
}

#[tauri::command]
pub async fn video_select(state: State<'_, AppState>, index: usize) -> CommandResult<()> {
    state
        .container
        .video_preview
        .select(index)
        .map_err(Into::into)
}

#[tauri::command]
pub async fn video_remove(state: State<'_, AppState>, index: usize) -> CommandResult<()> {
    state
        .container
        .video_preview
        .remove(index)
        .map_err(Into::into)
}

#[tauri::command]
pub async fn video_seek(state: State<'_, AppState>, seconds: f64) -> CommandResult<()> {
    state
        .container
        .video_preview
        .seek(seconds)
        .map_err(Into::into)
}

#[tauri::command]
pub async fn video_scrub(state: State<'_, AppState>, position: f64) -> CommandResult<String> {
    state
        .container
        .video_preview
        .scrub(position)
        .await
        .map_err(Into::into)
}

#[tauri::command]
pub async fn video_step(state: State<'_, AppState>, frames: i32) -> CommandResult<()> {
    state
        .container
        .video_preview
        .step(frames)
        .map_err(Into::into)
}

#[tauri::command]
pub async fn video_request_filmstrip(
    state: State<'_, AppState>,
    times: Vec<f64>,
    height: u32,
) -> CommandResult<Vec<(f64, Vec<u8>)>> {
    state
        .container
        .video_preview
        .filmstrip(&times, height)
        .await
        .map_err(Into::into)
}

#[tauri::command]
pub async fn video_prepare_proxy(
    state: State<'_, AppState>,
    app: AppHandle,
    height: u32,
) -> CommandResult<PathBuf> {
    let path = strip_verbatim_prefix(state.container.video_preview.build_proxy(height).await?);
    app.asset_protocol_scope().allow_file(&path)?;
    Ok(path)
}

#[tauri::command]
pub async fn video_set_playback(
    state: State<'_, AppState>,
    setting: PlaybackSetting,
) -> CommandResult<()> {
    let video = &state.container.video_preview;
    match setting {
        PlaybackSetting::Playing(value) => video.set_playing(value),
        PlaybackSetting::Rate(value) => video.set_rate(value),
        PlaybackSetting::Volume(value) => video.set_volume(value),
        PlaybackSetting::Resolution(value) => video.set_resolution(value),
    }
    .map_err(Into::into)
}

#[tauri::command]
pub async fn video_extract_frame(
    state: State<'_, AppState>,
    frame_id: String,
) -> CommandResult<Arc<CachedFrame>> {
    state
        .container
        .video_preview
        .frame(&frame_id)
        .ok_or_else(|| AppError::NotFound(frame_id).into())
}
