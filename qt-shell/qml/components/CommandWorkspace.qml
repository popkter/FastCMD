import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

ColumnLayout {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root

    required property var controller
    required property var parentWindow
    required property var parameterValues
    property var androidController: null
    property bool scrcpySelected: false
    property bool actionsInTitleBar: false
    property bool overlaysVisible: false
    property bool projectionPickerVisible: false
    readonly property bool projectionRunning: root.scrcpySelected
        && root.controller && root.controller.scrcpyRunning !== undefined
        ? !!root.controller.scrcpyRunning
        : !!root.controller.running
    readonly property string projectionStatusText: root.scrcpySelected
        && root.controller && root.controller.selectedTool
        && root.controller.selectedTool.workspace !== "scrcpy"
        ? ""
        : (root.controller.statusText || "")
    readonly property int parameterCount:
        (root.controller.selectedTool.parameters || []).length
    readonly property bool hasParameters: parameterCount > 0
    readonly property real parameterLabelHeight: 20
    readonly property real parameterInputHeight: 54
    readonly property real parameterLabelSpacing: 6
    readonly property real parameterItemSpacing: 13
    readonly property real parameterItemHeight:
        parameterLabelHeight + parameterLabelSpacing + parameterInputHeight
    readonly property real parameterFieldsHeight: parameterFlow.implicitHeight
    readonly property real parameterContentHeight: parameterFieldsHeight
        + (deviceSelector.visible ? deviceSelector.implicitHeight + spacing : 0)

    spacing: Theme.sectionSpacing

    DeviceSelector {
        id: deviceSelector
        Layout.fillWidth: true
        visible: !!root.controller.selectedTool.uses_android_device
            && !(root.scrcpySelected && root.actionsInTitleBar)
        controller: root.androidController
        selectionController: root.scrcpySelected && root.projectionRunning
            ? root.controller.scrcpyDisplays : root.androidController
        toolId: root.controller.selectedTool.id || ""
        requiredDevice: !!root.controller.selectedTool.requires_android_device
        explicitTarget: !!root.controller.selectedTool.android_explicit_target
    }

    Loader {
        id: workspaceDisplayPicker
        Layout.preferredWidth: 190
        active: root.scrcpySelected && !root.actionsInTitleBar
        visible: active
        readonly property bool popupVisible: item ? item.popupVisible : false
        sourceComponent: DisplaySelector {
            backend: root.controller.scrcpyDisplays
        }
    }

    // Keep status outside the native video surface so it remains legible.
    Text {
        Layout.alignment: Qt.AlignHCenter
        visible: restoreNotice.running
        text: "切换失败，已恢复原投屏"
        color: _visualPalette.textPrimary
        font.pixelSize: Theme.fontSupporting
        Timer { id: restoreNotice; interval: 3000 }
        Connections {
            target: root.scrcpySelected && root.visible ? root.controller.scrcpyDisplays : null
            function onProjectionRestored() { restoreNotice.restart() }
        }
    }

    Rectangle {
        id: scrcpyHost
        objectName: "projectionSurface"
        property bool hidePending: false
        property bool geometryReady: false
        property int stableGeometryFrames: 0
        property string lastGeometryKey: ""
        readonly property bool pickerOpen: root.projectionPickerVisible
            || deviceSelector.overlayVisible || workspaceDisplayPicker.popupVisible
        onPickerOpenChanged: if (visible && geometryReady) syncGeometry()
        readonly property real nativeContentInset: 0
        visible: root.scrcpySelected
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumHeight: 180
        radius: Theme.radiusMedium
        color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainerLow
        GlassSurface {
            anchors.fill: parent
            cornerRadius: parent.radius
            visible: _visualPalette.glassMode
            z: -0.5
        }
        clip: true

        MouseArea {
            anchors.fill: parent
            // A native popup press is also delivered to the host window. Let
            // the picker keep the grab while the native child input is blocked.
            enabled: !scrcpyHost.pickerOpen
            acceptedButtons: Qt.AllButtons
            preventStealing: true
            onPressed: function(mouse) { mouse.accepted = true }
            onReleased: function(mouse) { mouse.accepted = true }
            onDoubleClicked: function(mouse) { mouse.accepted = true }
        }

        onXChanged: if (visible && geometryReady) syncGeometry()
        onYChanged: if (visible && geometryReady) syncGeometry()
        onWidthChanged: if (visible && geometryReady) syncGeometry()
        onHeightChanged: if (visible && geometryReady) syncGeometry()

        function geometrySnapshot() {
            const inset = nativeContentInset
            const point = mapToItem(null, inset, inset)
            return {
                x: Math.round(point.x),
                y: Math.round(point.y),
                width: Math.round(Math.max(0, width - inset * 2)),
                height: Math.round(Math.max(0, height - inset * 2))
            }
        }

        function syncGeometry() {
            const geometry = geometrySnapshot()
            const geometryKey = geometry.x + ":" + geometry.y + ":"
                              + geometry.width + ":" + geometry.height
            const validGeometry = geometry.width > 1 && geometry.height > 1

            if (!geometryReady) {
                if (validGeometry && geometryKey === lastGeometryKey)
                    stableGeometryFrames += 1
                else
                    stableGeometryFrames = 0
                lastGeometryKey = geometryKey
                geometryReady = validGeometry && stableGeometryFrames >= 2
            }

            // In-app pickers render in the shared overlay. While one is open the
            // native video is lowered behind a backing frame, so consume the
            // click that dismisses a picker before it reaches Android.
            const canShow = geometryReady && validGeometry && visible
                         && root.parentWindow.visible && !root.overlaysVisible
            root.controller.updateScrcpyGeometry(
                        geometry.x, geometry.y,
                        geometry.width, geometry.height, canShow, pickerOpen)
        }

        // The controller hands off the last native frame while the overlay is
        // active, so the lowered projection keeps its picture behind popups.
        Image {
            objectName: "projectionBackingFrame"
            property var backingRect: root.controller.scrcpyBackingRect
            readonly property bool hasExactBackingGeometry:
                backingRect !== undefined && backingRect.width > 0 && backingRect.height > 0
            // scrcpyHost.x/y/width/height are read explicitly so the scene
            // mapping re-runs on every layout change, not just on rect updates.
            readonly property point backingOrigin: {
                const rect = backingRect
                const host = scrcpyHost
                const hostGeometry = [host.x, host.y, host.width, host.height]
                if (rect === undefined || hostGeometry[2] <= 0 || hostGeometry[3] <= 0)
                    return Qt.point(host.nativeContentInset, host.nativeContentInset)
                return host.mapFromItem(null, rect.x, rect.y)
            }
            x: hasExactBackingGeometry ? backingOrigin.x : scrcpyHost.nativeContentInset
            y: hasExactBackingGeometry ? backingOrigin.y : scrcpyHost.nativeContentInset
            width: hasExactBackingGeometry ? backingRect.width
                : Math.max(0, scrcpyHost.width - scrcpyHost.nativeContentInset * 2)
            height: hasExactBackingGeometry ? backingRect.height
                : Math.max(0, scrcpyHost.height - scrcpyHost.nativeContentInset * 2)
            fillMode: Image.PreserveAspectFit
            asynchronous: false
            cache: false
            smooth: true
            visible: !!root.controller.scrcpyBackingActive && source.toString().length > 0
            source: root.controller.scrcpyBackingImageUrl || ""
        }

        Column {
            objectName: "projectionPlaceholder"
            readonly property string phase: root.controller.scrcpyDisplays?.projectionState || ""
            visible: phase !== "live"
            anchors.centerIn: parent
            spacing: Theme.space12
            MaterialIcon {
                anchors.horizontalCenter: parent.horizontalCenter
                icon: root.projectionRunning ? "cast_connected" : "cast"
                iconSize: 54
                color: _visualPalette.textSecondary
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.min(implicitWidth, Math.max(0, scrcpyHost.width - Theme.space32))
                wrapMode: Text.Wrap
                horizontalAlignment: Text.AlignHCenter
                text: parent.phase === "restoring" ? "切换失败，正在恢复原投屏…"
                      : parent.phase === "switching" ? "正在切换投屏…"
                      : root.projectionRunning
                      ? "正在连接设备并准备投屏…"
                      : "点击“开始投屏”，设备画面将在此处显示"
                color: _visualPalette.textPrimary
                font.pixelSize: Theme.fontBody
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.projectionStatusText
                visible: text.trim().length > 0 && text !== "就绪" && text !== "运行中"
                width: Math.min(implicitWidth, Math.max(0, scrcpyHost.width - Theme.space32))
                wrapMode: Text.Wrap
                horizontalAlignment: Text.AlignHCenter
                color: _visualPalette.textSecondary
                font.pixelSize: Theme.fontCaption
            }
        }

        Timer {
            interval: 16
            repeat: true
            running: scrcpyHost.visible
            onTriggered: scrcpyHost.syncGeometry()
        }
        // Hide the native child only once the destination page has painted behind it.
        // A quick return cancels the pending hide and reuses the settled geometry.
        Connections {
            target: scrcpyHost.hidePending ? root.parentWindow : null
            function onFrameSwapped() {
                if (!scrcpyHost.hidePending || scrcpyHost.visible) return
                scrcpyHost.hidePending = false
                root.controller.updateScrcpyGeometry(0, 0, 0, 0, false, scrcpyHost.pickerOpen)
            }
        }
        onVisibleChanged: {
            if (!visible) restoreNotice.stop()
            hidePending = !visible && geometryReady && root.parentWindow.visible
            if (visible && geometryReady) syncGeometry()
        }
    }

    PrimaryButton {
        visible: root.scrcpySelected && !root.actionsInTitleBar
        Layout.alignment: Qt.AlignRight
        Layout.preferredWidth: 168
        Layout.preferredHeight: 40
        enabled: root.projectionRunning
                 || deviceSelector.deviceState.available
        text: root.projectionRunning ? "结束投屏" : "开始投屏"
        iconName: root.projectionRunning ? "stop" : "cast_connected"
        dangerStyle: root.projectionRunning
        onClicked: {
            if (root.projectionRunning) {
                if (typeof root.controller.stopTool === "function")
                    root.controller.stopTool("preset.android.scrcpy")
                else if (typeof root.controller.stopExecution === "function")
                    root.controller.stopExecution()
            } else {
                if (typeof root.controller.runTool === "function")
                    root.controller.runTool("preset.android.scrcpy", ({}))
                else if (typeof root.controller.runSelected === "function")
                    root.controller.runSelected({})
            }
        }
    }

    DesktopScrollView {
        id: commandParameterScroll
        visible: !root.scrcpySelected
        Layout.fillWidth: true
        Layout.fillHeight: true
        contentWidth: availableWidth
        clip: true
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

        ParameterForm {
            id: parameterFlow
            width: commandParameterScroll.availableWidth
            parameters: root.controller.selectedTool.parameters || []
            controller: root.controller
            parameterValues: root.parameterValues
            inlineLabels: false
        }
    }
}
