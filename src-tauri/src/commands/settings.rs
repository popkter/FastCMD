use crate::state::{AppState, CommandResult};
use crate::tray::DesktopTray;
use poptools_domain::{
    AppConfigSchema, ConfigRepository, PluginInstallRecord, PluginKind, PluginPackage,
    ThemeCatalogPort, ThemeSummary,
};
use poptools_infra::{
    runtime::runtime_environment::Executable, updating::app_updater::UpdateRelease,
};
use serde::Serialize;
use serde_json::Value;
use std::path::PathBuf;
use tauri::State;

#[derive(Serialize)]
pub struct PluginStatus {
    kind: PluginKind,
    record: Option<PluginInstallRecord>,
}

#[derive(Serialize)]
pub struct AppInfo {
    product_name: String,
    version: String,
    data_dir: PathBuf,
}
#[tauri::command]
pub async fn get_config(state: State<'_, AppState>) -> CommandResult<AppConfigSchema> {
    state.container.config_repo.load().map_err(Into::into)
}

#[tauri::command]
pub async fn save_config(
    tray: State<'_, DesktopTray>,
    state: State<'_, AppState>,
    config: AppConfigSchema,
) -> CommandResult<()> {
    state
        .container
        .config_repo
        .save(&config)
        .inspect(|_| tray.refresh_soon())
        .map_err(Into::into)
}

#[tauri::command]
pub async fn list_themes(state: State<'_, AppState>) -> CommandResult<Vec<ThemeSummary>> {
    state
        .container
        .theme_catalog
        .list_themes()
        .map_err(Into::into)
}

#[tauri::command]
pub async fn get_theme_config(
    state: State<'_, AppState>,
    theme_id: String,
) -> CommandResult<Option<Value>> {
    state
        .container
        .theme_catalog
        .theme_config(&theme_id)
        .map_err(Into::into)
}

#[tauri::command]
pub async fn list_plugins(state: State<'_, AppState>) -> CommandResult<Vec<PluginStatus>> {
    [
        PluginKind::Python,
        PluginKind::Android,
        PluginKind::Powershell,
    ]
    .into_iter()
    .map(|kind| {
        Ok(PluginStatus {
            kind,
            record: state.container.plugin_service.record(kind)?,
        })
    })
    .collect()
}

#[tauri::command]
pub async fn install_plugin(
    state: State<'_, AppState>,
    kind: PluginKind,
    package: PluginPackage,
    archive: Option<PathBuf>,
) -> CommandResult<PluginInstallRecord> {
    match archive {
        Some(path) => state
            .container
            .plugin_service
            .install(kind, &package, &path),
        None => {
            state
                .container
                .plugin_service
                .install_from_url(kind, package)
                .await
        }
    }
    .map_err(Into::into)
}

#[tauri::command]
pub async fn uninstall_plugin(state: State<'_, AppState>, kind: PluginKind) -> CommandResult<()> {
    state
        .container
        .plugin_service
        .uninstall(kind)
        .map_err(Into::into)
}

#[tauri::command]
pub async fn probe_runtime(state: State<'_, AppState>, kind: Executable) -> CommandResult<String> {
    state
        .container
        .runtime_env
        .probe(kind, &state.container.config_repo.load()?)
        .await
        .map_err(Into::into)
}

#[tauri::command]
pub async fn inspect_python_script(
    state: State<'_, AppState>,
    path: PathBuf,
) -> CommandResult<Vec<String>> {
    state
        .container
        .scripts
        .analysis
        .inspect_python_script(&path)
        .map_err(Into::into)
}

#[tauri::command]
pub async fn export_workspace_backup(
    state: State<'_, AppState>,
    target: PathBuf,
) -> CommandResult<()> {
    state.container.backup.export(&target).map_err(Into::into)
}

#[tauri::command]
pub async fn import_workspace_backup(
    tray: State<'_, DesktopTray>,
    state: State<'_, AppState>,
    source: PathBuf,
) -> CommandResult<PathBuf> {
    state
        .container
        .backup
        .import(&source)
        .inspect(|_| tray.refresh_soon())
        .map_err(Into::into)
}

#[tauri::command]
pub async fn check_for_updates(
    state: State<'_, AppState>,
    prereleases: Option<bool>,
) -> CommandResult<Option<UpdateRelease>> {
    let prereleases = match prereleases {
        Some(value) => value,
        None => {
            state
                .container
                .config_repo
                .load()?
                .update
                .prerelease_updates_enabled
        }
    };
    state
        .container
        .updater
        .check(env!("CARGO_PKG_VERSION"), prereleases)
        .await
        .map_err(Into::into)
}

#[tauri::command]
pub async fn get_app_info(
    state: State<'_, AppState>,
    app: tauri::AppHandle,
) -> CommandResult<AppInfo> {
    Ok(AppInfo {
        product_name: app.package_info().name.clone(),
        version: app.package_info().version.to_string(),
        data_dir: state.container.paths.data_dir().into(),
    })
}

#[tauri::command]
pub async fn get_user_guide(state: State<'_, AppState>) -> CommandResult<Value> {
    state.container.user_guide().map_err(Into::into)
}
