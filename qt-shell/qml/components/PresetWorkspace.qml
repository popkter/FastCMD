import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

ColumnLayout {
    id: root

    required property var toolController
    required property var utilities
    required property var androidBackend
    property var videoBackend: null
    property bool shortcutsEnabled: true
    property bool compact: false
    property bool actionsInTitleBar: false
    property Item videoPlaylistAnchor: null
    property string pinnedPresetId: ""
    readonly property string workspaceCommand: {
        switch (pinnedPresetId) {
        case "preset.android.recording": return "recording"
        case "preset.video_preview": return "video_preview"
        case "preset.colors": return "colors"
        case "": return toolController.selectedTool.executor?.command || ""
        default: return ""
        }
    }

    function openRecordingFolderDialog() {
        recordingWorkspace.openSaveDialog()
    }

    spacing: Theme.sectionSpacing

    StackLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        currentIndex: root.workspaceCommand === "recording" ? 1
                      : root.workspaceCommand === "video_preview" ? 2
                      : 0

        InteractiveColorPicker {
            Layout.fillWidth: true
            Layout.fillHeight: true
            utilities: root.utilities
        }

        RecordingWorkspace {
            id: recordingWorkspace
            actionsInTitleBar: root.actionsInTitleBar
            Layout.fillWidth: true
            Layout.fillHeight: true
            controller: root.utilities
            androidController: root.androidBackend
            toolId: root.pinnedPresetId || root.toolController.selectedTool.id || ""
        }

        VideoPreviewWorkspace {
            Layout.fillWidth: true
            Layout.fillHeight: true
            controller: root.videoBackend
            playlistAnchor: root.videoPlaylistAnchor
            actionsInTitleBar: root.actionsInTitleBar
            shortcutsEnabled: root.shortcutsEnabled
        }
    }
}
