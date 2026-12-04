use crate::state::{AppState, CommandResult};
use poptools_app::features::terminal::TerminalGroupState;
use poptools_domain::TerminalTabSpec;
use tauri::State;

#[tauri::command]
pub async fn terminal_list_tabs(
    state: State<'_, AppState>,
) -> CommandResult<Vec<TerminalGroupState>> {
    Ok(state.container.terminal.groups())
}

#[tauri::command]
pub async fn terminal_create_tab(
    state: State<'_, AppState>,
    group_id: String,
    spec: TerminalTabSpec,
) -> CommandResult<String> {
    let terminal = state.container.terminal.clone();
    tokio::task::spawn_blocking(move || terminal.open_tab(&group_id, spec))
        .await
        .map_err(std::io::Error::other)?
        .map_err(Into::into)
}

#[tauri::command]
pub async fn terminal_close_tab(state: State<'_, AppState>, tab_id: String) -> CommandResult<()> {
    let terminal = state.container.terminal.clone();
    tokio::task::spawn_blocking(move || terminal.close_tab(&tab_id))
        .await
        .map_err(std::io::Error::other)?
        .map_err(Into::into)
}

#[tauri::command]
pub async fn terminal_activate_tab(
    state: State<'_, AppState>,
    tab_id: String,
) -> CommandResult<()> {
    let terminal = state.container.terminal.clone();
    tokio::task::spawn_blocking(move || {
        terminal.activate_tab(&tab_id)?;
        terminal.ensure_tab_started(&tab_id)
    })
    .await
    .map_err(std::io::Error::other)?
    .map_err(Into::into)
}

#[tauri::command]
pub async fn terminal_rename_tab(
    state: State<'_, AppState>,
    tab_id: String,
    title: String,
) -> CommandResult<()> {
    state
        .container
        .terminal
        .rename_tab(&tab_id, title)
        .map_err(Into::into)
}

#[tauri::command]
pub async fn terminal_write_input(
    state: State<'_, AppState>,
    tab_id: String,
    data: String,
) -> CommandResult<()> {
    let terminal = state.container.terminal.clone();
    tokio::task::spawn_blocking(move || terminal.write(&tab_id, data.as_bytes()))
        .await
        .map_err(std::io::Error::other)?
        .map_err(Into::into)
}

#[tauri::command]
pub async fn terminal_resize(
    state: State<'_, AppState>,
    tab_id: String,
    cols: u16,
    rows: u16,
) -> CommandResult<()> {
    let terminal = state.container.terminal.clone();
    tokio::task::spawn_blocking(move || terminal.resize(&tab_id, cols, rows))
        .await
        .map_err(std::io::Error::other)?
        .map_err(Into::into)
}

#[tauri::command]
pub async fn terminal_restart_tab(state: State<'_, AppState>, tab_id: String) -> CommandResult<()> {
    let terminal = state.container.terminal.clone();
    tokio::task::spawn_blocking(move || terminal.restart_tab(&tab_id))
        .await
        .map_err(std::io::Error::other)?
        .map_err(Into::into)
}

#[tauri::command]
pub async fn terminal_create_group(
    state: State<'_, AppState>,
    title: String,
    color: String,
) -> CommandResult<String> {
    state
        .container
        .terminal
        .create_group(title, color)
        .map_err(Into::into)
}

#[tauri::command]
pub async fn terminal_update_group(
    state: State<'_, AppState>,
    group_id: String,
    title: String,
    color: String,
    collapsed: bool,
) -> CommandResult<()> {
    state
        .container
        .terminal
        .update_group(&group_id, title, color, collapsed)
        .map_err(Into::into)
}

#[tauri::command]
pub async fn terminal_move_tab_to_group(
    state: State<'_, AppState>,
    tab_id: String,
    group_id: String,
    index: usize,
) -> CommandResult<()> {
    state
        .container
        .terminal
        .move_tab(&tab_id, &group_id, index)
        .map_err(Into::into)
}
