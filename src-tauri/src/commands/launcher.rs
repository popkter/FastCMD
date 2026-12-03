use crate::state::{AppState, CommandResult};
use crate::windows;
use poptools_app::features::floating_launcher::LauncherState;
use poptools_domain::LauncherStyle;
use poptools_platform::geometry::{Rect, Size, WorkArea};
use tauri::AppHandle;
use tauri::State;
#[tauri::command]
pub async fn launcher_get_state(state: State<'_, AppState>) -> CommandResult<LauncherState> {
    Ok(state.container.launcher.state())
}

#[tauri::command]
pub async fn launcher_set_visible(
    state: State<'_, AppState>,
    app: AppHandle,
    visible: bool,
) -> CommandResult<()> {
    windows::set_launcher_visible(&app, &state.container, visible).await
}

#[tauri::command]
pub async fn launcher_set_expanded(
    state: State<'_, AppState>,
    expanded: bool,
) -> CommandResult<()> {
    state
        .container
        .launcher
        .set_expanded(expanded)
        .map_err(Into::into)
}

#[tauri::command]
pub async fn launcher_set_pinned(state: State<'_, AppState>, pinned: bool) -> CommandResult<()> {
    state
        .container
        .launcher
        .set_pinned(pinned)
        .map_err(Into::into)
}

#[tauri::command]
pub async fn launcher_set_style(
    state: State<'_, AppState>,
    style: LauncherStyle,
) -> CommandResult<()> {
    state
        .container
        .launcher
        .set_strategy(style)
        .map_err(Into::into)
}

#[tauri::command]
pub async fn launcher_open_card(
    state: State<'_, AppState>,
    app: AppHandle,
    tool_id: String,
) -> CommandResult<()> {
    windows::open_card(&app, &state.container, &tool_id).await
}

#[tauri::command]
pub async fn launcher_return_card(
    state: State<'_, AppState>,
    app: AppHandle,
    tool_id: String,
) -> CommandResult<()> {
    windows::return_card(&app, &state.container, &tool_id).await
}

#[tauri::command]
pub async fn launcher_close_card(
    state: State<'_, AppState>,
    app: AppHandle,
    tool_id: String,
) -> CommandResult<()> {
    windows::close_card(&app, &state.container, &tool_id).await
}

#[tauri::command]
pub async fn launcher_compute_geometry(
    state: State<'_, AppState>,
    area: WorkArea,
    closed: Size,
    expanded: Size,
    ratio: f64,
) -> CommandResult<(Rect, Rect)> {
    Ok(state
        .container
        .launcher
        .geometry(area, closed, expanded, ratio))
}
