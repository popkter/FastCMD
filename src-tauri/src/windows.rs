use crate::state::{AppState, CommandResult};
use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine};
use poptools_app::{AppError, ApplicationContainer};
use tauri::{AppHandle, Manager, WebviewUrl, WebviewWindow, WebviewWindowBuilder, WindowEvent};
use tokio::sync::Mutex;

// WebView2 creation dispatches to the UI thread. Serialize native operations on
// the async command threads, leaving the UI thread free to process that dispatch.
#[derive(Default)]
pub struct WindowOperations(Mutex<()>);

fn focus(window: &WebviewWindow) -> tauri::Result<()> {
    window.unminimize()?;
    window.show()?;
    window.set_focus()
}

pub fn show_main(app: &AppHandle) -> tauri::Result<()> {
    focus(
        &app.get_webview_window("main")
            .ok_or(tauri::Error::WindowNotFound)?,
    )
}

pub fn hide_main(app: &AppHandle) -> tauri::Result<()> {
    app.get_webview_window("main")
        .ok_or(tauri::Error::WindowNotFound)?
        .hide()
}

// Tauri prohibits dots in labels, including the dots in built-in tool IDs.
// Reserve ':' as the prefix for a collision-free encoding of nonportable IDs.
fn card_label(id: &str) -> String {
    if id
        .bytes()
        .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_'))
    {
        format!("card-{id}")
    } else {
        format!("card-:{}", URL_SAFE_NO_PAD.encode(id))
    }
}

fn card_url(id: &str) -> WebviewUrl {
    let query = url::form_urlencoded::Serializer::new(String::new())
        .append_pair("mode", "card")
        .append_pair("toolId", id)
        .finish();
    WebviewUrl::App(format!("index.html?{query}").into())
}

pub async fn open_card(
    app: &AppHandle,
    container: &ApplicationContainer,
    id: &str,
) -> CommandResult<()> {
    let ops = app.state::<WindowOperations>();
    let _guard = ops.0.lock().await;
    let tool = container.scripts.resolve(id)?;
    let label = card_label(id);
    if let Some(window) = app.get_webview_window(&label) {
        focus(&window)?;
    } else {
        let window = WebviewWindowBuilder::new(app, label, card_url(id))
            .title(tool.title)
            .inner_size(520.0, 620.0)
            .build()?;
        let app = app.clone();
        let id = id.to_owned();
        window.on_window_event(move |event| {
            if let WindowEvent::CloseRequested { api, .. } = event {
                api.prevent_close();
                let app = app.clone();
                let id = id.clone();
                tauri::async_runtime::spawn(async move {
                    if let Err(error) =
                        close_card(&app, &app.state::<AppState>().container, &id).await
                    {
                        tracing::error!(?error, "could not close card");
                    }
                });
            }
        });
    }
    container.launcher.open_card(id).map_err(Into::into)
}

pub async fn return_card(
    app: &AppHandle,
    container: &ApplicationContainer,
    id: &str,
) -> CommandResult<()> {
    let ops = app.state::<WindowOperations>();
    let _guard = ops.0.lock().await;
    let window = app
        .get_webview_window(&card_label(id))
        .ok_or_else(|| AppError::NotFound(id.into()))?;
    window.destroy()?;
    container.launcher.return_card(id).map_err(Into::into)
}

pub async fn close_card(
    app: &AppHandle,
    container: &ApplicationContainer,
    id: &str,
) -> CommandResult<()> {
    let ops = app.state::<WindowOperations>();
    let _guard = ops.0.lock().await;
    if let Some(window) = app.get_webview_window(&card_label(id)) {
        window.destroy()?;
    }
    container.launcher.close_card(id).map_err(Into::into)
}

pub fn launcher_window(app: &AppHandle, visible: bool) -> tauri::Result<()> {
    match (app.get_webview_window("launcher"), visible) {
        (Some(window), true) => window.show(),
        (Some(window), false) => window.hide(),
        (None, true) => {
            WebviewWindowBuilder::new(
                app,
                "launcher",
                WebviewUrl::App("index.html?mode=launcher".into()),
            )
            .title("悬浮启动器")
            .inner_size(320.0, 480.0)
            .decorations(false)
            .always_on_top(true)
            .skip_taskbar(true)
            .focused(false)
            .build()?;
            Ok(())
        }
        (None, false) => Ok(()),
    }
}

pub async fn set_launcher_visible(
    app: &AppHandle,
    container: &ApplicationContainer,
    visible: bool,
) -> CommandResult<()> {
    let ops = app.state::<WindowOperations>();
    let _guard = ops.0.lock().await;
    launcher_window(app, visible)?;
    if let Err(error) = container.launcher.set_visible(visible) {
        launcher_window(app, container.launcher.state().visible)?;
        return Err(error.into());
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn card_identity_and_url_preserve_the_tool_id() {
        assert_eq!(card_label("custom-tool_1"), "card-custom-tool_1");
        assert_ne!(card_label("a.b"), card_label("a_b"));
        let WebviewUrl::App(path) = card_url("preset.a & b#c") else {
            panic!("expected local URL")
        };
        assert_eq!(
            path.to_str(),
            Some("index.html?mode=card&toolId=preset.a+%26+b%23c")
        );
    }
}
