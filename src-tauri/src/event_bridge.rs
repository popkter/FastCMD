use poptools_app::AppEvent;
use tauri::{AppHandle, Emitter};
use tokio::sync::broadcast::{error::RecvError, Receiver};

fn channel(event: &AppEvent) -> &'static str {
    match event {
        AppEvent::ConsoleDelta(_) => "console://delta",
        AppEvent::ExecutionStateChanged { .. } => "execution://state",
        AppEvent::ExecutionCapacityRequested { .. } => "execution://capacity",
        AppEvent::TerminalData { .. } => "terminal://data",
        AppEvent::TerminalTabsChanged => "terminal://tabs",
        AppEvent::LauncherStateChanged => "launcher://state",
        AppEvent::RecordingStateChanged { .. } => "recording://state",
        AppEvent::PluginStateChanged { .. } => "plugin://state",
        AppEvent::VideoStateChanged => "video://state",
        AppEvent::UpdateStateChanged { .. } => "updater://state",
    }
}

fn forward(app: &AppHandle, event: &AppEvent) -> tauri::Result<()> {
    app.emit("poptools://event", event)?;
    match event {
        AppEvent::ConsoleDelta(delta) => app.emit(channel(event), delta),
        AppEvent::TerminalTabsChanged
        | AppEvent::LauncherStateChanged
        | AppEvent::VideoStateChanged => app.emit(channel(event), ()),
        _ => {
            let envelope = serde_json::to_value(event)?;
            app.emit(channel(event), &envelope["payload"])
        }
    }
}

pub async fn run(app: AppHandle, mut events: Receiver<AppEvent>) {
    loop {
        let result = match events.recv().await {
            Ok(event) => forward(&app, &event),
            Err(RecvError::Lagged(count)) => app.emit("poptools://lagged", count),
            Err(RecvError::Closed) => break,
        };
        if let Err(error) = result {
            tracing::warn!(%error, "event delivery failed");
        }
    }
}
