import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import "../theme"

Item {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root
    required property var hostWindow
    property var androidBackend: null
    property var selectedScript: ({})
    readonly property bool deviceSelectorVisible: (scriptActionsVisible || presetActionsVisible) && androidBackend !== null
    property var terminalController: null
    property TerminalTabLayoutTransition tabLayoutTransition: null
    property var createVerticalTab: null
    property bool terminalTabsVisible: false
    property bool terminalTabsEnabled: true
    property bool workspaceCastActionsVisible: false
    property bool workspaceCastRunning: false
    property bool workspaceOrientationLocked: false
    property real workspaceSplitX: 0
    property real workspaceCastBarWidth: 0
    property bool altHeld: !!hostWindow?.chromeController?.altHeld
    signal terminalFocusRequested()
    signal toastRequested(string message, bool error)
    signal workspaceToggleOrientationRequested()
    signal workspaceToggleOrientationLockRequested()
    signal workspaceToggleCastRequested()
    readonly property real terminalBarLeft: root.workspaceSplitX > 0
        ? (root.hostWindow.titleBarHeight + root.workspaceSplitX)
        : root.hostWindow.titleBarHeight
    readonly property real maxTerminalBarWidth: Math.max(0, controls.x - terminalBarLeft - 16)
    function createHorizontalTab(pointer) {
        if (terminalTabsLoader.item)
            terminalTabsLoader.item.createTab(pointer)
        else {
            terminalController.createTerminalTab()
            terminalFocusRequested()
        }
    }
    property bool scriptActionsVisible: false
    property bool scriptActionsEnabled: true
    property bool scriptSelected: false
    property bool scriptEditable: false
    property bool scriptRunning: false
    property bool presetActionsVisible: false
    property bool presetActionsEnabled: true
    property bool recordingSelected: false
    property var presetToolController: null
    property var recordingController: null
    property var videoController: null
    property bool videoActionsVisible: false
    readonly property Item videoPlaylistButton: videoActions.playlistButton
    readonly property bool devicePopupVisible: titleDevicePicker.popupVisible || presetDisplayPicker.popupVisible
        || workspaceDevicePicker.popupVisible
    // Popups and the in-app device name tooltip all live inside the overlay.
    readonly property bool deviceOverlayVisible: titleDevicePicker.overlayVisible || presetDisplayPicker.popupVisible
        || workspaceDevicePicker.overlayVisible
    readonly property bool terminalOverlayVisible: terminalTabsLoader.item?.overlayVisible ?? false
    function closeDevicePopups() {
        titleDevicePicker.closeDeviceMenu()
        presetDisplayPicker.closeMenu()
        workspaceDevicePicker.closeDeviceMenu()
    }
    readonly property bool presetRunning: recordingSelected
        ? !!(recordingController && recordingController.recording)
        : !!(presetToolController && presetToolController.running)
    readonly property bool recordingExporting:
        recordingSelected && !!(recordingController && recordingController.exporting)
    signal importRequested()
    signal createRequested()
    signal shareRequested()
    signal editRequested()
    signal deleteRequested()
    signal runRequested()
    readonly property bool dark: _visualPalette.darkMode
    readonly property bool active: hostWindow.active
    readonly property real contentLeftInset: hostWindow.titleBarHeight
    // The three window controls use the native hit-test width.
    readonly property int controlWidth: hostWindow.captionControlWidth
    readonly property bool modern: hostWindow.modernCaptionControls
    readonly property bool systemMenuVisible: windowMenu.visible
    WindowSystemMenu {
        id: windowMenu
        parent: Overlay.overlay
        hostWindow: root.hostWindow
    }
    Connections {
        target: root.hostWindow.chromeController
        function onSystemMenuRequested(x, y, fromPointer) { windowMenu.showAt(x, y, fromPointer) }
    }

    Binding {
        target: root.hostWindow
        property: "titleBarActionsRect"
        value: root.terminalTabsVisible && terminalTitleBar.visible
            ? Qt.rect(terminalTitleBar.x + terminalTitleBar.hitLeft, terminalTitleBar.y,
                terminalTitleBar.hitRight - terminalTitleBar.hitLeft,
                terminalTitleBar.height)
            : root.videoActionsVisible
            ? Qt.rect(videoActions.x, videoActions.y, videoActions.width, videoActions.height)
            : root.scriptActionsVisible
            ? Qt.rect(scriptActions.x, scriptActions.y, scriptActions.width, scriptActions.height)
            : root.presetActionsVisible
            ? Qt.rect(presetActions.x, presetActions.y, presetActions.width, presetActions.height)
            : Qt.rect(0, 0, 0, 0)
    }

    Binding {
        target: root.hostWindow
        property: "titleBarDeviceRect"
        value: root.workspaceCastActionsVisible
            ? Qt.rect(workspaceCastActions.x, workspaceCastActions.y, workspaceCastActions.width, workspaceCastActions.height)
            : titleDevicePicker.visible
            ? Qt.rect(titleDevicePicker.x, titleDevicePicker.y, titleDevicePicker.width, titleDevicePicker.height)
            : Qt.rect(0, 0, 0, 0)
    }

    component ChromeAction: PrimaryButton {
        captionAction: true
        implicitHeight: Theme.captionActionHeight
        compact: false
        showHoverTips: false
        color: (hovered || pressed) && !captionHighlight ? _visualPalette.navigationHover : "transparent"
        foregroundColor: captionHighlight ? _visualPalette.primaryText : _visualPalette.chromeForeground
        border.width: 0
        radius: Theme.radiusTiny
        labelFontSize: Theme.fontSupporting
        labelFontWeight: Font.Normal
        glyphSize: Theme.captionGlyphSize
        contentSpacing: 6
        disabledOpacity: 0.4
        Accessible.role: Accessible.Button
        Accessible.name: text
        Accessible.onPressAction: if (enabled) clicked()
    }

    component TerminalChromeAction: ChromeAction {
        implicitHeight: Theme.captionActionHeight
        height: Theme.captionActionHeight
        radius: Theme.radiusSmall
        horizontalPadding: 8
        contentSpacing: 6
        showHoverTips: compact
        Layout.preferredWidth: compact ? Theme.captionActionHeight : implicitWidth
    }

    Image {
        anchors.left: parent.left
        anchors.leftMargin: (Theme.navigationRailWidth - width) / 2
        anchors.verticalCenter: parent.verticalCenter
        width: 20
        height: 20
        source: "../../../resources/icons/app-icon-ui.png"
        sourceSize: Qt.size(width * Screen.devicePixelRatio, height * Screen.devicePixelRatio)
        smooth: true
        opacity: root.active ? 1 : 0.6
    }

    // Workspace cast controls aligned directly above the cast pane
    RowLayout {
        id: workspaceCastActions
        objectName: "titleBarWorkspaceCastActions"
        x: root.contentLeftInset
        width: root.workspaceCastBarWidth > 0
            ? Math.min(root.workspaceCastBarWidth, Math.max(0, controls.x - x - Theme.space12))
            : Math.min(implicitWidth, Math.max(0, controls.x - x - 48))
        anchors.verticalCenter: parent.verticalCenter
        height: Theme.captionActionHeight
        spacing: Theme.space4
        visible: root.workspaceCastActionsVisible
        enabled: root.presetActionsEnabled
        clip: true

        ChromeAction {
            objectName: "titleBarWorkspaceCastToggle"
            horizontalPadding: Theme.space4
            text: root.workspaceCastRunning ? "结束投屏" : "开始投屏"
            iconName: root.workspaceCastRunning ? "stop" : "cast_connected"
            foregroundColor: root.workspaceCastRunning ? _visualPalette.errorColor : _visualPalette.success
            enabled: root.workspaceCastRunning || !root.androidBackend || workspaceDevicePicker.deviceState.available
            onClicked: root.workspaceToggleCastRequested()
        }

        DeviceSelector {
            id: workspaceDevicePicker
            objectName: "titleBarWorkspaceDeviceSelector"
            visible: root.androidBackend !== null
            controlHeight: Theme.captionActionHeight
            Layout.preferredHeight: Theme.captionActionHeight
            Layout.fillWidth: true
            Layout.minimumWidth: 120
            Layout.preferredWidth: root.workspaceCastBarWidth > 0
                ? Math.max(120, Math.min(180, workspaceCastActions.width - 172))
                : 180
            Layout.maximumWidth: 210
            compact: true
            captionAction: true
            controller: root.androidBackend
            toolId: "preset.android.scrcpy"
            requiredDevice: true
            explicitTarget: false
            enabled: root.presetActionsEnabled
            selectionController: root.workspaceCastRunning && root.presetToolController
                ? root.presetToolController.scrcpyDisplays : root.androidBackend
        }

        Item {
            visible: root.workspaceCastBarWidth > 0
            Layout.fillWidth: true
        }

        ChromeAction {
            id: wsRotateAction
            objectName: "titleBarWorkspaceRotate"
            Layout.preferredWidth: Theme.captionActionHeight
            compact: true
            showHoverTips: false
            text: root.workspaceOrientationLocked ? "方向已锁定" : "切换横竖屏"
            iconName: "screen_rotation"
            foregroundColor: root.workspaceOrientationLocked ? _visualPalette.textSecondary : _visualPalette.chromeForeground
            onClicked: root.workspaceToggleOrientationRequested()

            AppToolTip {
                requested: wsRotateAction.hovered
                delay: Theme.tooltipDelay
                text: root.workspaceOrientationLocked ? "方向已锁定" : "切换横竖屏 (Ctrl+Shift+R)"
            }
        }

        ChromeAction {
            id: wsLockAction
            objectName: "titleBarWorkspaceLock"
            Layout.preferredWidth: Theme.captionActionHeight
            compact: true
            showHoverTips: false
            text: root.workspaceOrientationLocked ? "解除方向锁定" : "锁定方向"
            iconName: root.workspaceOrientationLocked ? "lock" : "lock_open"
            foregroundColor: root.workspaceOrientationLocked
                ? Theme.terminalGroupColor("amber", _visualPalette.darkMode)
                : _visualPalette.chromeForeground
            onClicked: root.workspaceToggleOrientationLockRequested()

            AppToolTip {
                requested: wsLockAction.hovered
                delay: Theme.tooltipDelay
                text: root.workspaceOrientationLocked ? "已锁定方向（点击解锁）" : "锁定方向"
            }
        }
    }

    Item {
        id: terminalTitleBar
        objectName: "titleBarTerminalActions"
        anchors.left: parent.left
        anchors.leftMargin: root.terminalBarLeft
        anchors.verticalCenter: parent.verticalCenter
        height: Theme.captionActionHeight
        width: isVertical && !layoutMoving
            ? Math.min(terminalActionButtons.implicitWidth, root.maxTerminalBarWidth)
            : root.maxTerminalBarWidth
        clip: isVertical && !layoutMoving && terminalActionButtons.implicitWidth > root.maxTerminalBarWidth
        visible: root.terminalTabsVisible && root.terminalController !== null
        enabled: root.terminalTabsEnabled
        readonly property bool isVertical: root.terminalController !== null && root.terminalController.terminalTabLayout === "vertical"
        readonly property bool layoutMoving: root.tabLayoutTransition?.switching ?? false
        readonly property real layoutProgress: root.tabLayoutTransition?.progress ?? (isVertical ? 1 : 0)
        readonly property real secondaryActionsOpacity: layoutMoving
            ? Math.max(0, (layoutProgress - 0.4) / 0.6) : 1
        readonly property real horizontalSwitchX: terminalTabsLoader.item?.layoutSwitchX ?? switchTerminalLayout.x
        readonly property real verticalArrivalX: Math.max(0, Math.min(
            controls.x - x - terminalActionButtons.width, horizontalSwitchX - switchTerminalLayout.x))
        readonly property real toolbarLeft: isVertical ? terminalActionButtons.x : 0
        readonly property real toolbarRight: isVertical
            ? Math.min(root.maxTerminalBarWidth, toolbarLeft + terminalActionButtons.width)
            : Math.min(root.maxTerminalBarWidth, terminalTabsLoader.item?.interactiveWidth ?? 0)
        readonly property real hitLeft: switchDuringMotion.enabled
            ? Math.min(toolbarLeft, switchDuringMotion.x) : toolbarLeft
        readonly property real hitRight: switchDuringMotion.enabled
            ? Math.max(toolbarRight, switchDuringMotion.x + switchDuringMotion.width) : toolbarRight
        readonly property bool sidebarCollapsed: !!root.terminalController?.terminalSidebarCollapsed
        readonly property string activePath: root.terminalController?.activeTerminalDirectory || ""
        readonly property bool compactActions: root.hostWindow.width < 1020
            || root.maxTerminalBarWidth < 410

        RowLayout {
            id: terminalActionButtons
            objectName: "terminalActionButtons"
            visible: terminalTitleBar.isVertical
            // During the handoff, both switch buttons use the same path.
            x: terminalTitleBar.layoutMoving ? terminalTitleBar.verticalArrivalX * (1 - terminalTitleBar.layoutProgress) : 0
            anchors.verticalCenter: parent.verticalCenter
            width: implicitWidth
            height: Theme.captionActionHeight
            spacing: 4

            TerminalChromeAction {
                id: sidebarToggle
                objectName: "titleBarToggleTerminalSidebar"
                opacity: terminalTitleBar.secondaryActionsOpacity
                enabled: terminalTitleBar.secondaryActionsOpacity > 0
                compact: terminalTitleBar.compactActions
                text: terminalTitleBar.sidebarCollapsed ? "展开侧栏" : "收起侧栏"
                Accessible.name: text + " (Ctrl+B)"
                iconName: "keyboard_double_arrow_right"
                iconComponent: Component {
                    MaterialIcon {
                        icon: "keyboard_double_arrow_right"
                        iconSize: sidebarToggle.glyphSize
                        color: sidebarToggle.contentColor
                        rotation: terminalTitleBar.sidebarCollapsed ? 0 : 180
                        Behavior on rotation { NumberAnimation { duration: Theme.motionStandard; easing.type: Easing.InOutCubic } }
                    }
                }
                onClicked: { root.terminalController.toggleTerminalSidebar(); root.terminalFocusRequested() }
            }
            TerminalChromeAction {
                objectName: "titleBarNewTerminal"
                opacity: terminalTitleBar.secondaryActionsOpacity * (enabled ? 1 : disabledOpacity)
                compact: terminalTitleBar.compactActions
                iconName: "add"
                text: "新建终端"
                Accessible.name: "新建终端 (Ctrl+Shift+T)"
                enabled: terminalTitleBar.secondaryActionsOpacity > 0 && !!root.terminalController?.canCreateTerminalTab
                onClicked: {
                    if (root.createVerticalTab)
                        root.createVerticalTab(pointerActivating)
                    else {
                        root.terminalController.createTerminalTab()
                        root.terminalFocusRequested()
                    }
                }
            }
            TerminalChromeAction {
                id: switchTerminalLayout
                objectName: "titleBarSwitchTerminalLayout"
                compact: terminalTitleBar.compactActions
                iconName: ""
                iconComponent: Component {
                    Item {
                        width: switchTerminalLayout.glyphSize
                        height: width
                        Rectangle {
                            anchors.centerIn: parent
                            width: parent.width - 3
                            height: parent.height - 6
                            radius: 2.5
                            color: "transparent"
                            border.width: 1.5
                            border.color: switchTerminalLayout.contentColor
                            Rectangle {
                                x: 1.5
                                y: 1.5
                                width: parent.width - 3
                                height: 4
                                radius: 1
                                color: Qt.alpha(switchTerminalLayout.contentColor, 0.35)
                            }
                            Rectangle {
                                objectName: "layoutIconHorizontalBar"
                                x: 1
                                y: 5.5
                                width: parent.width - 2
                                height: 1.5
                                color: switchTerminalLayout.contentColor
                            }
                        }
                    }
                }
                text: "水平标签"
                Accessible.name: "切换为水平标签栏"
                onClicked: terminalTitleBar.changeLayout("horizontal", pointerActivating)
            }
            TerminalChromeAction {
                objectName: "titleBarOpenTerminalExplorer"
                opacity: terminalTitleBar.secondaryActionsOpacity * (enabled ? 1 : disabledOpacity)
                compact: terminalTitleBar.compactActions
                iconName: "open_in_new"
                text: "打开目录"
                Accessible.name: "在文件管理器中打开当前路径"
                enabled: terminalTitleBar.secondaryActionsOpacity > 0 && terminalTitleBar.activePath.length > 0
                onClicked: {
                    const path = terminalTitleBar.activePath
                    if (!root.terminalController.openDirectoryInExplorer(path))
                        root.toastRequested("无法打开目录：" + path, true)
                    root.terminalFocusRequested()
                }
            }
        }
        Rectangle {
            id: terminalTabsDivider
            objectName: "terminalTabsDivider"
            visible: false
            width: 1
            height: 16
            color: _visualPalette.navigationBorder
        }
        Loader {
            id: terminalTabsLoader
            objectName: "titleBarTerminalTabs"
            active: root.terminalTabsVisible && root.terminalController !== null
                && (!terminalTitleBar.isVertical || !!root.tabLayoutTransition)
            visible: active && (!terminalTitleBar.isVertical || terminalTitleBar.layoutProgress < 1)
            enabled: !terminalTitleBar.isVertical
            width: root.maxTerminalBarWidth
            height: Theme.captionActionHeight
            sourceComponent: TerminalTabBar {
                controller: root.terminalController
                tabLayoutTransition: root.tabLayoutTransition
                retainTabItems: !!root.tabLayoutTransition
                inTitleBar: true
                showStripControls: true
                altHeld: root.altHeld
                shortcutsAllowed: root.terminalTabsEnabled
                captionControlsVisible: !terminalTitleBar.isVertical
                captionLayoutProgress: terminalTitleBar.layoutProgress
                captionTabOpacity: root.tabLayoutTransition?.horizontalReveal ?? 1
                captionActionOffset: terminalTitleBar.layoutMoving
                    ? (switchTerminalLayout.x - layoutSwitchX) * terminalTitleBar.layoutProgress : 0
                onTerminalFocusRequested: root.terminalFocusRequested()
                onToastRequested: function(msg, err) { root.toastRequested(msg, err) }
            }
        }

        function changeLayout(layout, fromPointer) {
            if (root.tabLayoutTransition)
                root.tabLayoutTransition.requestLayout(layout, fromPointer)
            else
                root.terminalController.setTerminalTabLayout(layout)
            root.terminalFocusRequested()
        }

        MouseArea {
            id: switchDuringMotion
            // Keep one frame's worth of pointer tolerance behind the sliding button.
            // This matters when an overflowing strip moves it across the caption.
            readonly property Item button: terminalTitleBar.isVertical ? switchTerminalLayout
                : terminalTabsLoader.item?.layoutSwitchButton ?? null
            readonly property real buttonLeft: terminalTitleBar.isVertical
                ? terminalActionButtons.x + switchTerminalLayout.x
                : terminalTabsLoader.item?.displayedLayoutSwitchX ?? 0
            readonly property real pointerTolerance: Math.max(Theme.space32, terminalTitleBar.verticalArrivalX * 0.05)
            readonly property real leadingTolerance: terminalTitleBar.isVertical ? 0 : pointerTolerance
            readonly property real trailingTolerance: terminalTitleBar.isVertical ? pointerTolerance : 0
            enabled: terminalTitleBar.layoutMoving && !!button
            z: 1
            x: Math.max(0, buttonLeft - leadingTolerance)
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(0, Math.min(controls.x - terminalTitleBar.x,
                buttonLeft + (button?.width ?? 0) + trailingTolerance) - x)
            height: button?.height ?? 0
            cursorShape: Qt.PointingHandCursor
            onClicked: terminalTitleBar.changeLayout(terminalTitleBar.isVertical ? "horizontal" : "vertical", true)
        }
    }

    RowLayout {
        id: scriptActions
        objectName: "titleBarScriptActions"
        anchors.left: parent.left
        anchors.leftMargin: root.hostWindow.titleBarHeight
        anchors.verticalCenter: parent.verticalCenter
        height: Theme.captionActionHeight
        spacing: Theme.space4
        visible: root.scriptActionsVisible
        enabled: root.scriptActionsEnabled

        ChromeAction {
            objectName: "titleBarImportScript"
            text: "导入"
            iconName: "file_download"
            onClicked: root.importRequested()
        }
        ChromeAction {
            objectName: "titleBarCreateScript"
            text: "新建"
            Accessible.name: "新建脚本"
            iconName: "add"
            onClicked: root.createRequested()
        }
        Rectangle {
            Layout.preferredWidth: 1
            Layout.preferredHeight: 16
            Layout.leftMargin: Theme.space8
            Layout.rightMargin: Theme.space8
            color: _visualPalette.navigationBorder
            visible: !_visualPalette.glassMode
        }
        ChromeAction {
            objectName: "titleBarShareScript"
            text: "分享"
            iconName: "file_upload"
            enabled: root.scriptSelected
            onClicked: root.shareRequested()
        }
        ChromeAction {
            objectName: "titleBarEditScript"
            text: "编辑"
            Accessible.name: "编辑脚本"
            iconName: "edit"
            enabled: root.scriptSelected && root.scriptEditable && !root.scriptRunning
            onClicked: root.editRequested()
        }
        ChromeAction {
            objectName: "titleBarDeleteScript"
            text: "删除"
            Accessible.name: "删除脚本"
            iconName: "delete_outline"
            enabled: root.scriptSelected && !root.scriptRunning
            foregroundColor: hovered ? _visualPalette.errorColor : _visualPalette.chromeForeground
            onClicked: root.deleteRequested()
        }
        ChromeAction {
            objectName: "titleBarRunScript"
            text: root.scriptRunning ? "停止" : "运行"
            Accessible.name: root.scriptRunning ? "停止运行" : "运行脚本"
            iconName: root.scriptRunning ? "stop" : "play_arrow"
            enabled: root.scriptSelected
            foregroundColor: root.scriptRunning ? _visualPalette.errorColor : _visualPalette.success
            onClicked: root.runRequested()
        }
    }

    // Keep the script toolbar as the alignment reference even when it is hidden.
    DeviceSelector {
        id: titleDevicePicker
        objectName: "titleBarDeviceSelector"
        visible: root.deviceSelectorVisible
        x: scriptActions.x + scriptActions.implicitWidth + Theme.space12
        width: Math.max(110, Math.min(210, controls.x - x - 32))
        height: Theme.captionActionHeight
        anchors.verticalCenter: parent.verticalCenter
        compact: true
        captionAction: true
        controller: root.androidBackend
        toolId: root.selectedScript.id || ""
        requiredDevice: root.presetActionsVisible || !!root.selectedScript.requires_android_device
        explicitTarget: root.scriptActionsVisible && !!root.selectedScript.android_explicit_target
        enabled: root.scriptActionsVisible ? root.scriptActionsEnabled
            : root.presetActionsEnabled && (!root.recordingSelected || (!root.presetRunning && !root.recordingExporting))
        selectionController: root.presetActionsVisible && !root.recordingSelected && root.presetRunning
            ? root.presetToolController.scrcpyDisplays : root.androidBackend
    }

    RowLayout {
        id: presetActions
        objectName: "titleBarPresetActions"
        anchors.left: parent.left
        anchors.leftMargin: root.contentLeftInset
        anchors.verticalCenter: parent.verticalCenter
        height: Theme.captionActionHeight
        spacing: Theme.space12
        visible: root.presetActionsVisible
        enabled: root.presetActionsEnabled

        ChromeAction {
            objectName: "titleBarStartPreset"
            text: root.recordingExporting ? "正在导出"
                : root.recordingSelected
                  ? (root.presetRunning ? "结束记录" : "开始记录")
                  : (root.presetRunning ? "结束投屏" : "开始投屏")
            iconName: root.recordingExporting ? "hourglass_top"
                : root.presetRunning ? "stop"
                : root.recordingSelected ? "fiber_manual_record" : "cast_connected"
            foregroundColor: root.presetRunning ? _visualPalette.errorColor : _visualPalette.success
            enabled: !root.recordingExporting && (root.presetRunning
                || (titleDevicePicker.deviceState.available
                    && (!root.recordingSelected || !!(root.recordingController
                        && root.recordingController.recordingOutputDirectory.length > 0))))
            onClicked: {
                if (root.recordingSelected) {
                    if (root.presetRunning)
                        root.recordingController.stopRecording()
                    else
                        root.recordingController.startRecording(titleDevicePicker.deviceState.serial)
                } else if (root.presetToolController) {
                    if (root.presetRunning)
                        root.presetToolController.stopExecution()
                    else
                        root.presetToolController.runSelected({})
                }
            }
        }
        DisplaySelector {
            id: presetDisplayPicker
            objectName: "titleBarDisplaySelector"
            Layout.preferredWidth: 190
            Layout.preferredHeight: Theme.captionActionHeight
            visible: root.presetActionsVisible && !root.recordingSelected
            captionAction: true
            backend: root.presetToolController ? root.presetToolController.scrcpyDisplays : null
        }
    }

    VideoToolbar {
        id: videoActions
        objectName: "titleBarVideoActions"
        // Leave room for both the window controls and a caption drag area.
        width: Math.min(implicitWidth, Math.max(0, controls.x - x - 48))
        anchors.left: parent.left
        anchors.leftMargin: root.contentLeftInset
        anchors.verticalCenter: parent.verticalCenter
        visible: root.videoActionsVisible
        enabled: root.presetActionsEnabled
        controller: root.videoController
        chrome: true
    }

    Row {
        id: controls
        objectName: "captionControls"
        anchors.right: parent.right
        height: parent.height
        Repeater {
            model: ["最小化", "最大化", "关闭"]
            delegate: Item {
                id: button
                required property int index
                required property string modelData
                objectName: "captionButton" + index
                width: root.controlWidth
                height: controls.height
                enabled: !!(root.hostWindow.flags & (index === 0 ? Qt.WindowMinimizeButtonHint
                    : index === 1 ? Qt.WindowMaximizeButtonHint : Qt.WindowCloseButtonHint))
                readonly property bool hovered: root.hostWindow.captionHovered === index
                readonly property bool pressed: hovered && root.hostWindow.captionPressed === index
                readonly property bool restored: root.hostWindow.visibility !== Window.Maximized
                readonly property color foreground: !enabled ? _visualPalette.captionForegroundDisabled
                    : index === 2 && hovered ? _visualPalette.captionCloseForeground
                    : !root.active && !hovered ? _visualPalette.captionForegroundInactive
                    : _visualPalette.captionForeground
                Accessible.role: Accessible.Button
                Accessible.name: index === 1 && !restored ? "还原" : modelData
                Accessible.onPressAction: root.hostWindow.chromeController.captionCommand(index)

                Rectangle {
                    objectName: "captionBackground"
                    anchors.fill: parent
                    color: !button.enabled || !button.hovered ? "transparent"
                        : button.index === 2 ? (root.modern
                            ? (button.pressed ? _visualPalette.captionClosePressed : _visualPalette.captionCloseHover)
                            : (button.pressed ? _visualPalette.captionClosePressedClassic : _visualPalette.captionCloseHoverClassic))
                        : root.modern ? (button.pressed ? _visualPalette.captionPressed : _visualPalette.captionHover)
                        : button.pressed ? _visualPalette.captionPressedClassic : _visualPalette.captionHoverClassic
                }
                Canvas {
                    id: glyph
                    objectName: "captionGlyph"
                    anchors.centerIn: parent
                    width: Theme.windowControlGlyphSize
                    height: Theme.windowControlGlyphSize
                    onPaint: {
                        const ctx = getContext("2d")
                        ctx.reset()
                        ctx.strokeStyle = button.foreground
                        ctx.lineWidth = 1
                        ctx.lineJoin = "round"
                        ctx.beginPath()
                        if (button.index === 0) {
                            ctx.moveTo(0, 5.5)
                            ctx.lineTo(10, 5.5)
                        } else if (button.index === 1) {
                            if (button.restored) {
                                if (root.modern)
                                    ctx.roundedRect(0.5, 0.5, 9, 9, 0.6, 0.6)
                                else
                                    ctx.rect(0.5, 0.5, 9, 9)
                            } else {
                                ctx.moveTo(2.5, 2.5)
                                ctx.lineTo(2.5, 0.5)
                                ctx.lineTo(9.5, 0.5)
                                ctx.lineTo(9.5, 7.5)
                                ctx.lineTo(7.5, 7.5)
                                ctx.rect(0.5, 2.5, 7, 7)
                            }
                        } else {
                            ctx.moveTo(0.5, 0.5)
                            ctx.lineTo(9.5, 9.5)
                            ctx.moveTo(9.5, 0.5)
                            ctx.lineTo(0.5, 9.5)
                        }
                        ctx.stroke()
                    }
                    Connections {
                        target: button
                        function onForegroundChanged() { glyph.requestPaint() }
                        function onRestoredChanged() { glyph.requestPaint() }
                    }
                }
            }
        }
    }
}
