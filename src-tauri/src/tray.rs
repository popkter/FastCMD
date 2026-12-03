use crate::{state::AppState, windows, ExitState};
use poptools_app::ApplicationContainer;
use poptools_domain::{ConfigRepository, DomainError, TrayCommandPort, TrayMenuItem};
use tauri::{
    menu::{Menu, MenuItem, Submenu},
    tray::TrayIconBuilder,
    AppHandle, Emitter, Manager, Wry,
};

const TRAY_ID: &str = "workbench";

pub struct DesktopTray(AppHandle);

fn domain_error(error: tauri::Error) -> DomainError {
    DomainError::Io(std::io::Error::other(error))
}

fn submenu(
    app: &AppHandle,
    title: &str,
    prefix: &str,
    items: &[TrayMenuItem],
) -> tauri::Result<Submenu<Wry>> {
    let menu = Submenu::new(app, title, !items.is_empty())?;
    for item in items {
        menu.append(&MenuItem::with_id(
            app,
            format!("{prefix}{}", item.tool_id),
            &item.title,
            true,
            None::<&str>,
        )?)?;
    }
    Ok(menu)
}

impl TrayCommandPort for DesktopTray {
    fn set_tool_menus(
        &self,
        presets: &[TrayMenuItem],
        recent: &[TrayMenuItem],
    ) -> Result<(), DomainError> {
        let app = &self.0;
        let menu = (|| -> tauri::Result<_> {
            Menu::with_items(
                app,
                &[
                    &MenuItem::with_id(app, "show", "显示主界面", true, None::<&str>)?,
                    &submenu(app, "预置功能", "preset:", presets)?,
                    &submenu(app, "最近使用", "recent:", recent)?,
                    &MenuItem::with_id(app, "quit", "退出", true, None::<&str>)?,
                ],
            )
        })()
        .map_err(domain_error)?;
        let tray = app
            .tray_by_id(TRAY_ID)
            .ok_or_else(|| DomainError::Validation("missing desktop tray".into()))?;
        tray.set_menu(Some(menu)).map_err(domain_error)
    }

    fn show_main_window(&self) -> Result<(), DomainError> {
        windows::show_main(&self.0).map_err(domain_error)?;
        if let Some(tray) = self.0.tray_by_id(TRAY_ID) {
            tray.set_tooltip(Some("泡泡的工作台"))
                .map_err(domain_error)?;
        }
        Ok(())
    }

    fn notify_hidden(&self) -> Result<(), DomainError> {
        if let Some(tray) = self.0.tray_by_id(TRAY_ID) {
            tray.set_tooltip(Some("泡泡的工作台 · 已隐藏到托盘"))
                .map_err(domain_error)?;
        }
        Ok(())
    }
}

impl DesktopTray {
    pub fn install(
        app: &AppHandle,
        container: &ApplicationContainer,
    ) -> Result<Self, Box<dyn std::error::Error>> {
        let mut builder = TrayIconBuilder::with_id(TRAY_ID)
            .tooltip("泡泡的工作台")
            .on_menu_event(|app, event| {
                let app = app.clone();
                tauri::async_runtime::spawn(async move {
                    if let Err(error) = dispatch(&app, event.id().as_ref()).await {
                        tracing::error!(?error, "tray command failed");
                    }
                });
            });
        if let Some(icon) = app.default_window_icon() {
            builder = builder.icon(icon.clone());
        }
        builder.build(app)?;
        let tray = Self(app.clone());
        tray.refresh(container)?;
        Ok(tray)
    }

    // Re-read persisted metadata on the UI queue after a successful mutation.
    // A tray failure must not turn a successful edit or execution into a retry.
    pub fn refresh_soon(&self) {
        let app = self.0.clone();
        if let Err(error) = self.0.run_on_main_thread(move || {
            if let Err(error) = app
                .state::<DesktopTray>()
                .refresh(&app.state::<AppState>().container)
            {
                tracing::warn!(%error, "could not refresh tray menus");
            }
        }) {
            tracing::warn!(%error, "could not schedule tray refresh");
        }
    }

    fn refresh(&self, container: &ApplicationContainer) -> Result<(), DomainError> {
        let presets: Vec<_> = container
            .preset_registry
            .tray_presets()
            .into_iter()
            .map(|preset| {
                let title = container
                    .tool_registry
                    .get(&preset.tool_id)
                    .map_or(preset.component_key, |tool| tool.title);
                TrayMenuItem {
                    tool_id: preset.tool_id,
                    title,
                }
            })
            .collect();
        let recent: Vec<_> = container
            .config_repo
            .load()?
            .custom_tools
            .recent_tools
            .iter()
            .filter_map(|id| container.tool_registry.get(id))
            .map(|tool| TrayMenuItem {
                tool_id: tool.id,
                title: tool.title,
            })
            .collect();
        self.set_tool_menus(&presets, &recent)
    }
}

async fn dispatch(app: &AppHandle, id: &str) -> crate::state::CommandResult<()> {
    let tray = app.state::<DesktopTray>();
    let state = app.state::<AppState>();
    match id {
        "show" => tray.show_main_window()?,
        "quit" => ExitState::request(app, 0),
        _ => {
            let Some(tool_id) = id
                .strip_prefix("preset:")
                .or_else(|| id.strip_prefix("recent:"))
            else {
                return Ok(());
            };
            if let Some(preset) = state.container.preset_registry.get(tool_id) {
                tray.show_main_window()?;
                app.emit_to("main", "tray://preset", &preset)?;
            } else {
                windows::open_card(app, &state.container, tool_id).await?;
            }
        }
    }
    Ok(())
}
