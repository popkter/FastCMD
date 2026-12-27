pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

Item {
    id: root
    readonly property var _visualPalette: Theme.paletteFor(this)

    required property var appBackend
    required property var androidBackend
    required property var terminalBackend
    required property var settingsBackend
    required property var parentWindow
    required property var parameterValues
    property TerminalTabLayoutTransition tabLayoutTransition: null
    property var createTitleBarTab: null
    property bool tabsInTitleBar: false
    property bool actionsInTitleBar: false
    property bool altHeld: false
    property bool overlaysVisible: false
    property bool projectionPickerVisible: false
    property bool shortcutsEnabled: true
    property bool paletteOpen: false

    // "workspace" | "terminal" | "scrcpy" | ""
    property string mode: "workspace"
    readonly property bool isWorkspace: mode === "workspace"
    readonly property bool isTerminalOnly: mode === "terminal"
    readonly property bool isScrcpyOnly: mode === "scrcpy"
    readonly property bool showScrcpy: isWorkspace || isScrcpyOnly
    readonly property bool showTerminal: isWorkspace || isTerminalOnly
    // Track which pane in workspace last received focus / interaction
    property string lastFocusedPane: "terminal"

    function activeFocusTarget() {
        if (paletteOpen)
            return "custom"
        return lastFocusedPane === "scrcpy" ? "scrcpy" : "terminal"
    }

    function _isDescendantOf(item, ancestor) {
        let cur = item
        while (cur) {
            if (cur === ancestor) return true
            cur = cur.parent
        }
        return false
    }

    Connections {
        target: root.parentWindow || null
        function onActiveFocusItemChanged() {
            if (!root.isWorkspace || root.paletteOpen)
                return
            const focused = root.parentWindow ? root.parentWindow.activeFocusItem : null
            if (!focused) {
                if (root.scrcpyRunning)
                    root.lastFocusedPane = "scrcpy"
            } else if (root._isDescendantOf(focused, terminalPane)) {
                root.lastFocusedPane = "terminal"
            } else if (root._isDescendantOf(focused, castPane)) {
                root.lastFocusedPane = "scrcpy"
            }
        }
    }

    readonly property string orientation: settingsBackend ? settingsBackend.workspaceOrientation : "portrait"
    readonly property bool isPortrait: orientation !== "landscape"
    readonly property bool orientationLocked: settingsBackend ? settingsBackend.workspaceOrientationLocked : false
    readonly property bool scrcpyRunning: root.appBackend ? !!root.appBackend.scrcpyRunning : false
    readonly property size scrcpyVideoSize: root.appBackend ? root.appBackend.scrcpyVideoSize : Qt.size(0, 0)
    readonly property real minPortraitCastWidth: 300
    readonly property real savedPortraitRatio: settingsBackend ? settingsBackend.workspacePortraitRatio : 0.0
    readonly property real savedLandscapeRatio: settingsBackend ? settingsBackend.workspaceLandscapeRatio : 0.0

    function autoSyncOrientation() {
        if (!root.isWorkspace || root.orientationLocked || !settingsBackend)
            return
        const w = root.scrcpyVideoSize.width
        const h = root.scrcpyVideoSize.height
        if (w <= 0 || h <= 0)
            return
        const detected = w > h ? "landscape" : "portrait"
        if (detected !== root.orientation) {
            settingsBackend.saveWorkspaceOrientation(detected)
        }
    }

    Connections {
        target: root.appBackend
        function onScrcpyVideoSizeChanged() { root.autoSyncOrientation() }
    }
    property string _lastOrientation: ""
    onOrientationChanged: {
        if (_lastOrientation.length > 0 && _lastOrientation !== orientation) {
            orientationAnimating = true
            orientationAnimTimer.restart()
        }
        _lastOrientation = orientation
    }
    Component.onCompleted: {
        _lastOrientation = orientation
        autoSyncOrientation()
    }
    Timer {
        id: orientationAnimTimer
        interval: Theme.motionDialog + Theme.motionFast
        onTriggered: root.orientationAnimating = false
    }
    onOrientationLockedChanged: if (!orientationLocked) autoSyncOrientation()
    onIsWorkspaceChanged: if (isWorkspace) autoSyncOrientation()

    property bool dragging: false
    property bool orientationAnimating: false
    property real dragCastSize: 0
    property string dragTipText: ""
    property point dragTipPos: Qt.point(0, 0)

    signal createScriptRequested(string command, string kind)
    signal toastRequested(string message, bool error)
    signal openCommandPaletteRequested()

    function focusTerminal() {
        lastFocusedPane = "terminal"
        Qt.callLater(function() { terminalPane.focusTerminal() })
    }

    function createTab(pointer) {
        terminalPane.createTab(pointer)
    }

    function toggleOrientation() {
        if (orientationLocked) {
            toastRequested("方向已锁定，请先解除锁定", false)
            return
        }
        const next = isPortrait ? "landscape" : "portrait"
        if (settingsBackend)
            settingsBackend.saveWorkspaceOrientation(next)
    }

    function toggleOrientationLock() {
        if (settingsBackend)
            settingsBackend.saveWorkspaceOrientationLocked(!orientationLocked)
    }

    function resetSplitRatio() {
        if (!settingsBackend)
            return
        if (isPortrait)
            settingsBackend.saveWorkspacePortraitRatio(0.0)
        else
            settingsBackend.saveWorkspaceLandscapeRatio(0.0)
        toastRequested("已复位最佳投屏比例", false)
    }

    function clampPortraitWidth(rawWidth, totalW) {
        const minW = Math.max(minPortraitCastWidth, totalW * 0.20)
        const maxW = Math.max(minW, Math.min(totalW * 0.58, totalW - 320))
        return Math.round(Math.max(minW, Math.min(maxW, rawWidth)))
    }

    function clampLandscapeHeight(rawHeight, totalH) {
        const minH = Math.max(180, totalH * 0.24)
        const maxH = Math.max(minH, Math.min(totalH * 0.58, totalH - 220))
        return Math.round(Math.max(minH, Math.min(maxH, rawHeight)))
    }

    function defaultPortraitWidth(totalW, totalH) {
        const innerH = Math.max(200, totalH)
        const aspect = (root.scrcpyVideoSize.width > 0 && root.scrcpyVideoSize.height > 0)
            ? (root.scrcpyVideoSize.width / root.scrcpyVideoSize.height)
            : (9 / 19)
        return clampPortraitWidth(Math.round(innerH * aspect), totalW)
    }

    function defaultLandscapeHeight(totalH) {
        if (root.scrcpyVideoSize.width > 0 && root.scrcpyVideoSize.height > 0 && root.width > 0) {
            const aspect = root.scrcpyVideoSize.width / root.scrcpyVideoSize.height
            return clampLandscapeHeight(Math.round(root.width / aspect), totalH)
        }
        return clampLandscapeHeight(Math.round(totalH * 0.44), totalH)
    }

    readonly property real effectiveCastWidth: {
        if (isScrcpyOnly) return width
        if (!isWorkspace || !isPortrait) return width
        if (dragging) return clampPortraitWidth(dragCastSize, width)
        if (savedPortraitRatio > 0.0) return clampPortraitWidth(width * savedPortraitRatio, width)
        return defaultPortraitWidth(width, height)
    }

    readonly property real effectiveCastHeight: {
        if (isScrcpyOnly) return height
        if (!isWorkspace || isPortrait) return height
        if (dragging) return clampLandscapeHeight(dragCastSize, height)
        if (savedLandscapeRatio > 0.0) return clampLandscapeHeight(height * savedLandscapeRatio, height)
        return defaultLandscapeHeight(height)
    }

    readonly property real splitterThickness: 10
    readonly property real castPaneWidth: castPane.width
    readonly property real terminalStageOffsetX: isWorkspace && isPortrait ? (castPane.width + splitterThickness) : 0

    function toggleCast() {
        lastFocusedPane = "scrcpy"
        if (scrcpyRunning)
            appBackend.stopTool("preset.android.scrcpy")
        else
            appBackend.runTool("preset.android.scrcpy", ({}))
    }

    // Cast Pane (hosts the single live CommandWorkspace / scrcpyHost instance)
    Item {
        id: castPane
        objectName: "fusionCastPane"
        visible: root.showScrcpy
        x: 0
        y: 0
        width: root.isWorkspace && root.isPortrait ? root.effectiveCastWidth : root.width
        height: root.isWorkspace && !root.isPortrait ? root.effectiveCastHeight : root.height

        Behavior on width {
            enabled: root.isWorkspace && root.orientationAnimating && !root.dragging && !Theme.reducedMotion
            NumberAnimation {
                duration: Theme.motionDialog
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.motionEaseOut
            }
        }
        Behavior on height {
            enabled: root.isWorkspace && root.orientationAnimating && !root.dragging && !Theme.reducedMotion
            NumberAnimation {
                duration: Theme.motionDialog
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.motionEaseOut
            }
        }

        Rectangle {
            id: castCard
            anchors.fill: parent
            radius: Theme.radiusMedium
            color: "transparent"
            clip: true

            ColumnLayout {
                anchors.fill: parent
                spacing: 0

                TapHandler {
                    acceptedButtons: Qt.AllButtons
                    gesturePolicy: TapHandler.ReleaseWithinBounds
                    onPressedChanged: if (pressed) root.lastFocusedPane = "scrcpy"
                }

                // Native scrcpy projection workspace (never reparented; controls live in WindowTitleBar)
                CommandWorkspace {
                    id: scrcpyWorkspace
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.margins: 0
                    controller: root.appBackend
                    parentWindow: root.parentWindow
                    parameterValues: root.parameterValues
                    androidController: root.androidBackend
                    scrcpySelected: root.showScrcpy
                    actionsInTitleBar: root.actionsInTitleBar || root.isWorkspace
                    overlaysVisible: root.overlaysVisible || !root.showScrcpy
                    projectionPickerVisible: root.projectionPickerVisible || root.dragging
                        || terminalPane.overlayVisible
                }
            }
        }
    }

    // Shared 10px Splitter (workspace mode only, aligned with DeveloperConsole divider interaction)
    Item {
        id: splitter
        objectName: "fusionSplitter"
        visible: root.isWorkspace
        z: 10
        x: root.isPortrait ? castPane.width : 0
        y: root.isPortrait ? 0 : castPane.height
        width: root.isPortrait ? root.splitterThickness : root.width
        height: root.isPortrait ? root.height : root.splitterThickness

        Rectangle {
            id: splitterGrip
            objectName: "fusionSplitterGrip"
            anchors.centerIn: parent
            readonly property bool engaged: splitterMouse.containsMouse || splitterMouse.pressed || root.dragging
            width: root.isPortrait ? (engaged ? 4 : 2) : (engaged ? 56 : 40)
            height: root.isPortrait ? (engaged ? 56 : 40) : (engaged ? 4 : 2)
            radius: Math.min(width, height) / 2
            opacity: engaged ? 1 : 0.8
            color: (splitterMouse.pressed || root.dragging)
                ? _visualPalette.primary
                : engaged ? _visualPalette.primaryText : _visualPalette.outline
            Behavior on width {
                enabled: !Theme.reducedMotion
                NumberAnimation { duration: Theme.motionFast; easing.type: Easing.OutCubic }
            }
            Behavior on height {
                enabled: !Theme.reducedMotion
                NumberAnimation { duration: Theme.motionFast; easing.type: Easing.OutCubic }
            }
            Behavior on opacity {
                enabled: !Theme.reducedMotion
                NumberAnimation { duration: Theme.motionFast; easing.type: Easing.OutCubic }
            }
            Behavior on color {
                enabled: !Theme.reducedMotion
                ColorAnimation { duration: Theme.motionFast; easing.type: Easing.OutCubic }
            }
        }

        MouseArea {
            id: splitterMouse
            objectName: "fusionSplitterHandle"
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton
            hoverEnabled: true
            preventStealing: true
            cursorShape: root.isPortrait ? Qt.SplitHCursor : Qt.SplitVCursor
            property real startCoord: 0
            property real startSize: 0
            property bool resetOnRelease: false

            function currentCoord(mouse) {
                const pos = mapToItem(root, mouse.x, mouse.y)
                return root.isPortrait ? pos.x : pos.y
            }

            onPressed: function(mouse) {
                orientationAnimTimer.stop()
                root.orientationAnimating = false
                startCoord = currentCoord(mouse)
                startSize = root.isPortrait ? castPane.width : castPane.height
                resetOnRelease = false
            }

            onPositionChanged: function(mouse) {
                if (!pressed || resetOnRelease)
                    return
                const delta = currentCoord(mouse) - startCoord
                if (!root.dragging) {
                    if (Math.abs(delta) < Math.max(2, Qt.styleHints.startDragDistance / 2))
                        return
                    root.dragging = true
                }
                if (root.isPortrait) {
                    root.dragCastSize = root.clampPortraitWidth(startSize + delta, root.width)
                } else {
                    root.dragCastSize = root.clampLandscapeHeight(startSize + delta, root.height)
                }
                updateTip(mouse)
            }

            onReleased: finishDrag()
            onCanceled: {
                root.dragging = false
                root.dragTipText = ""
                resetOnRelease = false
            }

            onDoubleClicked: {
                resetOnRelease = true
                root.dragging = false
                root.dragTipText = ""
                root.resetSplitRatio()
            }

            function updateTip(mouse) {
                const pos = mapToItem(root, mouse.x, mouse.y)
                if (root.isPortrait) {
                    const pct = root.width > 0 ? Math.round((root.dragCastSize / root.width) * 100) : 0
                    root.dragTipText = "投屏宽度 " + root.dragCastSize + "px (" + pct + "%) · 双击复位"
                } else {
                    const pct = root.height > 0 ? Math.round((root.dragCastSize / root.height) * 100) : 0
                    root.dragTipText = "投屏高度 " + root.dragCastSize + "px (" + pct + "%) · 双击复位"
                }
                const tipW = dragTipPill.implicitWidth > 0 ? dragTipPill.implicitWidth : 200
                const tipH = dragTipPill.implicitHeight > 0 ? dragTipPill.implicitHeight : 28
                root.dragTipPos = Qt.point(
                    Math.max(Theme.space8, Math.min(root.width - tipW - Theme.space8, pos.x + Theme.space12)),
                    Math.max(Theme.space8, Math.min(root.height - tipH - Theme.space8, pos.y + Theme.space12))
                )
            }

            function finishDrag() {
                if (!root.dragging || resetOnRelease) {
                    root.dragging = false
                    root.dragTipText = ""
                    return
                }
                if (root.settingsBackend) {
                    if (root.isPortrait && root.width > 0) {
                        root.settingsBackend.saveWorkspacePortraitRatio(root.dragCastSize / root.width)
                    } else if (!root.isPortrait && root.height > 0) {
                        root.settingsBackend.saveWorkspaceLandscapeRatio(root.dragCastSize / root.height)
                    }
                }
                root.dragging = false
                root.dragTipText = ""
            }
        }
    }

    // Drag resize tooltip pill
    Item {
        id: dragTipPill
        objectName: "fusionSplitterTip"
        visible: root.dragging && root.dragTipText.length > 0
        z: 60
        x: root.dragTipPos.x
        y: root.dragTipPos.y
        implicitWidth: dragTipLabel.implicitWidth + Theme.space16
        implicitHeight: dragTipLabel.implicitHeight + Theme.space8

        AppPopupSurface {
            anchors.fill: parent
            tooltipSurface: true
            cornerRadius: Theme.radiusSmall
        }

        Text {
            id: dragTipLabel
            anchors.centerIn: parent
            text: root.dragTipText
            color: _visualPalette.textPrimary
            font.pixelSize: Theme.fontCaption
        }
    }

    // Terminal Stage
    Rectangle {
        id: terminalStage
        objectName: "fusionTerminalStage"
        visible: root.showTerminal
        x: root.isWorkspace && root.isPortrait ? castPane.width + root.splitterThickness : 0
        y: root.isWorkspace && !root.isPortrait ? castPane.height + root.splitterThickness : 0
        width: root.isWorkspace && root.isPortrait
            ? Math.max(0, root.width - castPane.width - root.splitterThickness)
            : root.width
        height: root.isWorkspace && !root.isPortrait
            ? Math.max(0, root.height - castPane.height - root.splitterThickness)
            : root.height
        radius: Theme.radiusMedium
        color: "transparent"
        clip: true

        TerminalPage {
            id: terminalPane
            anchors.fill: parent
            controller: root.terminalBackend
            tabLayoutTransition: root.tabLayoutTransition
            parentWindow: root.parentWindow
            tabsInTitleBar: root.tabsInTitleBar && (!root.isWorkspace || root.isPortrait)
            onToastRequested: function(msg, err) { root.toastRequested(msg, err) }
            altHeld: root.altHeld
            shortcutsEnabled: root.shortcutsEnabled && !root.paletteOpen
            createTitleBarTab: root.createTitleBarTab
            onCreateScriptRequested: function(command, kind) {
                root.createScriptRequested(command, kind)
            }
        }

        TapHandler {
            acceptedButtons: Qt.AllButtons
            gesturePolicy: TapHandler.ReleaseWithinBounds
            onPressedChanged: if (pressed) root.lastFocusedPane = "terminal"
        }

        // Bottom-right floating trigger pill: 自定义脚本 + Ctrl+K
        Item {
            id: cmdkTriggerPill
            objectName: "cmdkTriggerPill"
            visible: root.showTerminal && !root.paletteOpen
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.rightMargin: Theme.space16
            anchors.bottomMargin: Theme.space16
            z: 20
            implicitWidth: pillContent.implicitWidth + Theme.space24
            implicitHeight: Theme.controlHeightSmall
            scale: pillPressFeedback.scale

            PressFeedback {
                id: pillPressFeedback
                pressed: pillMouse.pressed
            }

            AppPopupSurface {
                anchors.fill: parent
                cornerRadius: Theme.radiusFull
                fillColor: pillMouse.containsMouse ? _visualPalette.popupHover : _visualPalette.popupSurface
                outlineColor: pillMouse.containsMouse ? _visualPalette.primary : _visualPalette.outlineVariant
            }

            Row {
                id: pillContent
                anchors.centerIn: parent
                spacing: Theme.space8
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "自定义脚本"
                    color: _visualPalette.textPrimary
                    font.pixelSize: Theme.fontSupporting
                    font.weight: Font.DemiBold
                }
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    radius: Theme.radiusTiny
                    color: _visualPalette.surfaceContainer
                    border.width: Theme.borderWidthThin
                    border.color: _visualPalette.outlineVariant
                    implicitWidth: pillKeyText.implicitWidth + Theme.space8
                    implicitHeight: 20
                    Text {
                        id: pillKeyText
                        anchors.centerIn: parent
                        text: "Ctrl+K"
                        color: _visualPalette.textSecondary
                        font.pixelSize: Theme.fontSmall
                    }
                }
            }

            MouseArea {
                id: pillMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.openCommandPaletteRequested()
            }
        }
    }
}
