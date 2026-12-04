mod commands;
mod event_bridge;
mod state;
mod tray;
mod windows;

use poptools_app::ApplicationContainer;
use poptools_domain::{AppPaths, TrayCommandPort};
use state::AppState;
use std::{
    io,
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc,
    },
};
use tauri::{AppHandle, Manager, RunEvent, WindowEvent};
use tray::DesktopTray;

#[derive(Default)]
struct ExitState {
    started: AtomicBool,
    finished: AtomicBool,
}

impl ExitState {
    fn request(app: &AppHandle, code: i32) {
        if app.state::<Self>().started.swap(true, Ordering::AcqRel) {
            return;
        }
        let app = app.clone();
        tauri::async_runtime::spawn(async move {
            app.state::<AppState>()
                .container
                .lifecycle
                .shutdown_all()
                .await;
            app.state::<Self>().finished.store(true, Ordering::Release);
            app.exit(code);
        });
    }
}

fn resource_root(bundle: &Path) -> io::Result<PathBuf> {
    // Tauri installer bundles preserve parent segments in resource globs as "_up_",
    // while portable distributions place "resources/" directly next to the executable.
    for candidate in [
        bundle.join("_up_").join("resources"),
        bundle.join("resources"),
    ] {
        if candidate.join("tools/builtin-tools.json").is_file() {
            return Ok(candidate);
        }
    }
    #[cfg(debug_assertions)]
    {
        let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../resources");
        if source.join("tools/builtin-tools.json").is_file() {
            return Ok(source);
        }
    }
    Err(io::Error::new(
        io::ErrorKind::NotFound,
        format!("missing bundled resources in {}", bundle.display()),
    ))
}

fn setup(app: &mut tauri::App) -> Result<(), Box<dyn std::error::Error>> {
    let resources = resource_root(&app.path().resource_dir()?)?;
    let container = Arc::new(ApplicationContainer::new(
        AppPaths::from_environment()?,
        &resources,
    )?);
    let events = container.events.subscribe();
    app.manage(AppState {
        container: container.clone(),
    });
    app.manage(DesktopTray::install(app.handle(), &container)?);
    windows::launcher_window(app.handle(), container.launcher.state().visible)?;
    tauri::async_runtime::spawn(event_bridge::run(app.handle().clone(), events));
    Ok(())
}

pub fn run() -> tauri::Result<()> {
    let _ = tracing_subscriber::fmt::try_init();
    let app = tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _, _| {
            if let Err(error) = windows::show_main(app) {
                tracing::warn!(%error, "could not activate workbench");
            }
        }))
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_opener::init())
        .manage(ExitState::default())
        .manage(windows::WindowOperations::default())
        .setup(setup)
        .on_window_event(|window, event| {
            if let WindowEvent::CloseRequested { api, .. } = event {
                let app = window.app_handle();
                match window.label() {
                    "main" => {
                        api.prevent_close();
                        if let Err(error) = windows::hide_main(app) {
                            tracing::error!(%error, "could not hide main window");
                        } else if let Err(error) = app.state::<DesktopTray>().notify_hidden() {
                            tracing::warn!(%error, "could not update tray tooltip");
                        }
                    }
                    "launcher" => {
                        api.prevent_close();
                        let app = app.clone();
                        tauri::async_runtime::spawn(async move {
                            if let Err(error) = windows::set_launcher_visible(
                                &app,
                                &app.state::<AppState>().container,
                                false,
                            )
                            .await
                            {
                                tracing::warn!(?error, "could not hide launcher");
                            }
                        });
                    }
                    _ => (),
                }
            }
        })
        .invoke_handler(tauri::generate_handler![
            commands::scripts::list_tools,
            commands::scripts::get_tool,
            commands::scripts::create_custom_tool,
            commands::scripts::update_custom_tool,
            commands::scripts::delete_custom_tool,
            commands::scripts::reorder_custom_tools,
            commands::scripts::set_tool_sort_mode,
            commands::scripts::analyze_tool_adb,
            commands::scripts::export_script_clipboard,
            commands::scripts::import_script_clipboard,
            commands::scripts::run_tool,
            commands::scripts::stop_tool,
            commands::scripts::confirm_replacement,
            commands::scripts::cancel_replacement,
            commands::scripts::get_console_snapshot,
            commands::scripts::clear_console,
            commands::scripts::open_tool_card_window,
            commands::terminal::terminal_list_tabs,
            commands::terminal::terminal_create_tab,
            commands::terminal::terminal_close_tab,
            commands::terminal::terminal_activate_tab,
            commands::terminal::terminal_rename_tab,
            commands::terminal::terminal_write_input,
            commands::terminal::terminal_resize,
            commands::terminal::terminal_restart_tab,
            commands::terminal::terminal_create_group,
            commands::terminal::terminal_update_group,
            commands::terminal::terminal_move_tab_to_group,
            commands::presets::list_presets,
            commands::presets::android_list_devices,
            commands::presets::android_list_displays,
            commands::presets::recording_start,
            commands::presets::recording_stop,
            commands::presets::recording_export,
            commands::presets::recording_status,
            commands::presets::video_get_state,
            commands::presets::video_open_source,
            commands::presets::video_probe,
            commands::presets::video_add_files,
            commands::presets::video_select,
            commands::presets::video_remove,
            commands::presets::video_seek,
            commands::presets::video_scrub,
            commands::presets::video_step,
            commands::presets::video_request_filmstrip,
            commands::presets::video_prepare_proxy,
            commands::presets::video_set_playback,
            commands::presets::video_extract_frame,
            commands::launcher::launcher_get_state,
            commands::launcher::launcher_set_visible,
            commands::launcher::launcher_set_expanded,
            commands::launcher::launcher_set_pinned,
            commands::launcher::launcher_set_style,
            commands::launcher::launcher_open_card,
            commands::launcher::launcher_return_card,
            commands::launcher::launcher_close_card,
            commands::launcher::launcher_compute_geometry,
            commands::settings::get_config,
            commands::settings::save_config,
            commands::settings::list_themes,
            commands::settings::get_theme_config,
            commands::settings::list_plugins,
            commands::settings::install_plugin,
            commands::settings::uninstall_plugin,
            commands::settings::probe_runtime,
            commands::settings::inspect_python_script,
            commands::settings::export_workspace_backup,
            commands::settings::import_workspace_backup,
            commands::settings::check_for_updates,
            commands::settings::get_app_info,
            commands::settings::get_user_guide,
        ])
        .build(tauri::generate_context!())?;
    app.run(|app, event| match event {
        RunEvent::ExitRequested { api, code, .. }
            if !app.state::<ExitState>().finished.load(Ordering::Acquire) =>
        {
            api.prevent_exit();
            ExitState::request(app, code.unwrap_or_default());
        }
        RunEvent::Exit => {
            if let Some(state) = app.try_state::<AppState>() {
                tauri::async_runtime::block_on(state.container.lifecycle.shutdown_all());
            }
        }
        _ => (),
    });
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use poptools_app::AppError;
    use serde_json::{json, Value};
    #[test]
    fn command_errors_have_stable_fields() -> Result<(), serde_json::Error> {
        let error = state::CommandError::from(AppError::NotFound("tool-id".into()));
        assert_eq!(
            serde_json::to_value(error)?,
            json!({"code":"not_found","message":"not found: tool-id"})
        );
        Ok(())
    }

    #[test]
    fn configuration_and_resources_match_bundle_layout() -> Result<(), Box<dyn std::error::Error>> {
        let dir = Path::new(env!("CARGO_MANIFEST_DIR"));
        let config: tauri::Config = serde_json::from_str(include_str!("../tauri.conf.json"))?;
        assert_eq!(config.identifier, "com.poptools.workbench");
        assert_eq!(config.app.windows[0].label, "main");
        for icon in config.bundle.icon {
            assert!(dir.join(icon).is_file());
        }
        let bundle = tempfile::tempdir()?;
        let expected = bundle.path().join("_up_/resources");
        std::fs::create_dir_all(expected.join("tools"))?;
        std::fs::write(expected.join("tools/builtin-tools.json"), "[]")?;
        assert_eq!(resource_root(bundle.path())?, expected);
        let portable = tempfile::tempdir()?;
        let portable_resources = portable.path().join("resources");
        std::fs::create_dir_all(portable_resources.join("tools"))?;
        std::fs::write(portable_resources.join("tools/builtin-tools.json"), "[]")?;
        assert_eq!(resource_root(portable.path())?, portable_resources);
        let resources = dir.join("../resources");
        for resource in [
            "tools/builtin-tools.json",
            "themes/material3.json",
            "help/guide.json",
        ] {
            let _: Value = serde_json::from_reader(std::fs::File::open(resources.join(resource))?)?;
        }
        Ok(())
    }
}
