use crate::state::{AppState, CommandResult};
use crate::tray::DesktopTray;
use poptools_app::{ConsoleDelta, ConsoleLine};
use poptools_domain::{AdbAnalysis, CapacityDecision, ToolDefinition, ToolSortMode};
use serde_json::Value;
use std::{collections::HashMap, sync::Arc};
use tauri::AppHandle;
use tauri::State;

#[tauri::command]
pub async fn list_tools(
    state: State<'_, AppState>,
    query: Option<String>,
    mode: Option<ToolSortMode>,
) -> CommandResult<Vec<ToolDefinition>> {
    state
        .container
        .scripts
        .list_tools(query.as_deref().unwrap_or_default(), mode)
        .map_err(Into::into)
}

#[tauri::command]
pub async fn get_tool(
    state: State<'_, AppState>,
    tool_id: String,
) -> CommandResult<ToolDefinition> {
    state
        .container
        .scripts
        .resolve(&tool_id)
        .map_err(Into::into)
}

#[tauri::command]
pub async fn create_custom_tool(
    state: State<'_, AppState>,
    tool: ToolDefinition,
) -> CommandResult<ToolDefinition> {
    state.container.scripts.create(tool).map_err(Into::into)
}

#[tauri::command]
pub async fn update_custom_tool(
    tray: State<'_, DesktopTray>,
    state: State<'_, AppState>,
    tool: ToolDefinition,
) -> CommandResult<ToolDefinition> {
    state
        .container
        .scripts
        .update(tool)
        .inspect(|_| tray.refresh_soon())
        .map_err(Into::into)
}

#[tauri::command]
pub async fn delete_custom_tool(
    tray: State<'_, DesktopTray>,
    state: State<'_, AppState>,
    tool_id: String,
) -> CommandResult<()> {
    state
        .container
        .scripts
        .delete(&tool_id)
        .inspect(|_| tray.refresh_soon())
        .map_err(Into::into)
}

#[tauri::command]
pub async fn reorder_custom_tools(
    state: State<'_, AppState>,
    ids: Vec<String>,
) -> CommandResult<()> {
    state.container.scripts.reorder(ids).map_err(Into::into)
}

#[tauri::command]
pub async fn set_tool_sort_mode(
    state: State<'_, AppState>,
    mode: ToolSortMode,
) -> CommandResult<()> {
    state
        .container
        .scripts
        .set_sort_mode(mode)
        .map_err(Into::into)
}

#[tauri::command]
pub async fn analyze_tool_adb(
    state: State<'_, AppState>,
    tool_id: String,
) -> CommandResult<Arc<AdbAnalysis>> {
    let tool = state.container.scripts.resolve(&tool_id)?;
    Ok(state.container.scripts.analysis.analyze(&tool))
}

#[tauri::command]
pub async fn export_script_clipboard(
    state: State<'_, AppState>,
    tool_id: String,
) -> CommandResult<String> {
    state.container.scripts.share(&tool_id).map_err(Into::into)
}

#[tauri::command]
pub async fn import_script_clipboard(
    state: State<'_, AppState>,
    text: String,
) -> CommandResult<ToolDefinition> {
    state.container.scripts.import(&text).map_err(Into::into)
}

#[tauri::command]
pub async fn run_tool(
    tray: State<'_, DesktopTray>,
    state: State<'_, AppState>,
    tool_id: String,
    values: HashMap<String, Value>,
) -> CommandResult<CapacityDecision> {
    state
        .container
        .execution
        .start_tool(&tool_id, values)
        .await
        .inspect(|_| tray.refresh_soon())
        .map_err(Into::into)
}

#[tauri::command]
pub async fn stop_tool(state: State<'_, AppState>, tool_id: String) -> CommandResult<bool> {
    Ok(state.container.execution.stop(&tool_id).await)
}

#[tauri::command]
pub async fn confirm_replacement(
    tray: State<'_, DesktopTray>,
    state: State<'_, AppState>,
) -> CommandResult<CapacityDecision> {
    state
        .container
        .execution
        .confirm_replacement()
        .await
        .inspect(|_| tray.refresh_soon())
        .map_err(Into::into)
}

#[tauri::command]
pub async fn cancel_replacement(state: State<'_, AppState>) -> CommandResult<bool> {
    Ok(state.container.execution.cancel_replacement().await)
}

#[tauri::command]
pub async fn get_console_snapshot(
    state: State<'_, AppState>,
    tool_id: String,
) -> CommandResult<Vec<ConsoleLine>> {
    Ok(state.container.console.snapshot(&tool_id))
}

#[tauri::command]
pub async fn clear_console(
    state: State<'_, AppState>,
    tool_id: String,
) -> CommandResult<ConsoleDelta> {
    Ok(state.container.console.clear(&tool_id))
}

#[tauri::command]
pub async fn open_tool_card_window(
    state: State<'_, AppState>,
    app: AppHandle,
    tool_id: String,
) -> CommandResult<()> {
    crate::windows::open_card(&app, &state.container, &tool_id).await
}
