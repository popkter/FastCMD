import QtQuick

Item {
    id: root

    required property var controller
    required property var parentWindow
    required property var parameterValues
    required property var presetUtilities
    required property var androidBackend
    property var videoBackend: null
    property bool compact: false
    property bool overlaysVisible: false
    property bool projectionPickerVisible: false
    property bool actionsInTitleBar: false
    property Item videoPlaylistAnchor: null
    readonly property bool projectionSelected: controller.selectedTool.workspace === "scrcpy"

    // Keep both workspaces alive across navigation, including the native projection host.
    CommandWorkspace {
        anchors.fill: parent
        visible: root.projectionSelected
        controller: root.controller
        parentWindow: root.parentWindow
        parameterValues: root.parameterValues
        androidController: root.androidBackend
        scrcpySelected: true
        actionsInTitleBar: root.actionsInTitleBar
        overlaysVisible: root.overlaysVisible
        projectionPickerVisible: root.projectionPickerVisible
    }

    PresetWorkspace {
        anchors.fill: parent
        visible: !root.projectionSelected
        toolController: root.controller
        utilities: root.presetUtilities
        androidBackend: root.androidBackend
        videoBackend: root.videoBackend
        videoPlaylistAnchor: root.videoPlaylistAnchor
        shortcutsEnabled: !root.overlaysVisible
        compact: root.compact
        actionsInTitleBar: root.actionsInTitleBar
    }
}
