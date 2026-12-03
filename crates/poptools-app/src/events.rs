use crate::ConsoleDelta;
use poptools_domain::PluginKind;
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(tag = "type", content = "payload", rename_all = "snake_case")]
pub enum AppEvent {
    ConsoleDelta(ConsoleDelta),
    ExecutionStateChanged {
        tool_id: String,
        running: bool,
        exit_code: Option<i32>,
        status: String,
    },
    ExecutionCapacityRequested {
        requested_tool_id: String,
        victim_tool_id: String,
        victim_title: String,
    },
    TerminalData {
        tab_id: String,
        data_base64_or_utf8: String,
    },
    TerminalTabsChanged,
    LauncherStateChanged,
    RecordingStateChanged {
        recording: bool,
        exporting: bool,
        message: String,
    },
    PluginStateChanged {
        plugin: PluginKind,
        busy: bool,
        status: String,
    },
    VideoStateChanged,
    UpdateStateChanged {
        state: String,
        version: Option<String>,
        progress: Option<f64>,
    },
}
pub type EventSender = tokio::sync::broadcast::Sender<AppEvent>;
