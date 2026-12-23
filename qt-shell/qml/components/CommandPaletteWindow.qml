pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Window
import "../theme"

// Independent top-level command palette window. The left pane reuses
// CustomScriptList and the right pane reuses CustomToolDetailPanel, both bound
// to the decoupled CommandPaletteController instead of the main selection.
ApplicationWindow {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root
    objectName: "commandPaletteWindow"
    required property var controller
    property var androidBackend: null
    property bool terminalPluginInstalled: true
    property bool secondaryDialogOpen: false
    property var parameterValues: ({})
    property bool quitting: false

    readonly property var selectedTool: controller && controller.selectedTool
        ? controller.selectedTool : ({})
    readonly property string selectedToolId: selectedTool && selectedTool.id
        ? String(selectedTool.id) : ""
    readonly property bool hasSelectedTool: selectedToolId.length > 0
        && (!controller || typeof controller.isCustomScript !== "function"
            || controller.isCustomScript(selectedToolId))
    readonly property var selectedParameters: hasSelectedTool && selectedTool.parameters
        ? selectedTool.parameters : []
    // Observes CommandPaletteController::running (NOTIFY runningChanged) so the
    // run/stop button reactively follows the selected tool's execution state.
    readonly property bool selectedRunning: hasSelectedTool && !!controller.running
    readonly property bool selectedEditable: hasSelectedTool && !!selectedTool.editable
    readonly property bool canRunSelectedInTerminal: hasSelectedTool
        && canRunInTerminal(selectedTool, _commandPreviewText(selectedTool))
    readonly property bool compactHeaderActions: width < 740

    // Management signals carry the exact toolId they were requested for; the
    // palette is hidden before they fire so main-window modals are never
    // occluded by this always-on-top window.
    signal importRequested()
    signal createRequested()
    signal editRequested(string toolId)
    signal deleteRequested(string toolId)
    signal sendToTerminalRequested(var tool, var values, string renderedCommand)

    transientParent: null
    title: "自定义脚本"
    width: 840
    height: 620
    minimumWidth: 680
    minimumHeight: 480
    visible: false
    readonly property bool glassBackgroundReady: desktopBackground.ready
    readonly property bool systemBackdropTinted: desktopBackground.drawBackground
    property var backdropBackend: typeof systemBackdropController !== "undefined"
        ? systemBackdropController : null
    readonly property bool nativeCardFrame: !!backdropBackend
        && backdropBackend.cardFramesSupported === true
    function prepareNativeCardFrame() {
        if (backdropBackend && backdropBackend.prepareCardWindow)
            backdropBackend.prepareCardWindow(root)
    }
    flags: Qt.Tool | (nativeCardFrame ? Qt.CustomizeWindowHint : Qt.FramelessWindowHint)
        | Qt.NoDropShadowWindowHint | Qt.WindowStaysOnTopHint
    color: "transparent"
    palette.window: "transparent"
    palette.windowText: _visualPalette.textPrimary
    palette.base: _visualPalette.surfaceContainerLow
    palette.text: _visualPalette.textPrimary
    palette.button: _visualPalette.surfaceContainer
    palette.buttonText: _visualPalette.textPrimary
    palette.highlight: _visualPalette.primary
    palette.highlightedText: _visualPalette.primaryForeground
    palette.placeholderText: _visualPalette.textSecondary
    palette.toolTipBase: Qt.alpha(_visualPalette.popupSurface, 1)
    palette.toolTipText: _visualPalette.textPrimary

    Component.onCompleted: {
        prepareNativeCardFrame()
        controller.attachWindow(root)
    }
    onNativeCardFrameChanged: Qt.callLater(prepareNativeCardFrame)
    onVisibleChanged: {
        if (!visible) {
            pendingRunToolId = ""
            if (localConfirmRunDialog.visible)
                localConfirmRunDialog.close()
            if (localCapacityDialog.visible)
                localCapacityDialog.close()
        }
    }
    onSecondaryDialogOpenChanged: {
        // A modal opening in the main window must never be occluded by this
        // always-on-top foreground palette — hide it before the modal shows.
        if (secondaryDialogOpen && root.visible && root.controller
                && !root.controller.backgroundMode)
            root.controller.closePalette(false)
    }
    DesktopBackground {
        id: desktopBackground; hostWindow: root
        enabledForWindow: root.nativeCardFrame
        anchors.fill: parent; z: -10
    }
    onClosing: function(close) {
        // Route OS close (caption button / Alt+F4) through the controller so
        // focus is restored exactly like the Esc shortcut.
        if (!quitting) {
            close.accepted = false
            controller.closePalette(true)
        }
    }

    Binding {
        target: root.controller
        property: "mainDialogOpen"
        value: root.secondaryDialogOpen
    }
    Binding {
        target: root.controller
        property: "suspendAutoDismiss"
        value: root.secondaryDialogOpen || localConfirmRunDialog.visible
            || localCapacityDialog.visible
            || scriptList.menuOpen || detailPanel.devicePopupOpen
    }

    function syncParameterValues() {
        if (controller && typeof controller.selectedParameterValues === "function")
            parameterValues = controller.selectedParameterValues()
    }
    Connections {
        target: root.controller
        function onSelectedToolChanged() {
            root.syncParameterValues()
            // The selection moved externally (tray recent tool, search filter
            // clearing): auto-cancel the stale run confirmation.
            if (localConfirmRunDialog.visible)
                localConfirmRunDialog.close()
        }
        function onToolParameterValuesChanged(toolId) {
            if (toolId === root.selectedToolId) root.syncParameterValues()
        }
        function onOpened() {
            root.syncParameterValues()
            Qt.callLater(function() {
                if (root.controller.visible)
                    scriptList.focusSearch()
            })
        }
        function onExecutionCapacityRequested(victimTitle, requestedTitle) {
            // The palette hosts the replacement confirmation itself while it
            // is the visible foreground surface.
            if (root.visible)
                localCapacityDialog.openForCapacity(victimTitle, requestedTitle)
        }
        function onToastRequested(message, error) {
            paletteToast.showMessage(message, error)
        }
    }

    function _kindOf(tool) {
        if (!tool)
            return ""
        if (tool.executor && tool.executor.kind)
            return String(tool.executor.kind).toLowerCase()
        if (tool.executorKind)
            return String(tool.executorKind).toLowerCase()
        return ""
    }

    function _commandPreviewText(tool) {
        if (!tool || !tool.executor)
            return ""
        const cmd = String(tool.executor.command || "")
        const args = tool.executor.args && tool.executor.args.length
            ? (" " + tool.executor.args.join(" ")) : ""
        return cmd + args
    }

    function canRunInTerminal(tool, command) {
        const kind = _kindOf(tool)
        return terminalPluginInstalled && (kind === "powershell" || kind === "batch" || kind === "process")
            && command.trim().length > 0 && !/[\r\n]/.test(command)
    }

    function _cloneValues(source) {
        const copy = {}
        if (source && typeof source === "object") {
            const keys = Object.keys(source)
            for (let i = 0; i < keys.length; ++i)
                copy[keys[i]] = source[keys[i]]
        }
        return copy
    }

    property string pendingRunToolId: ""
    function dispatchQuickRun() {
        const id = pendingRunToolId
        pendingRunToolId = ""
        // Let the freshly selected form/defaults settle first. A double click
        // on a running script must never act as the Stop button.
        if (id && selectedToolId === id && !selectedRunning)
            detailPanel.runSelectedTool()
    }

    function sendSelectedToTerminal() {
        if (!hasSelectedTool || secondaryDialogOpen)
            return
        const params = selectedParameters || []
        const missingLabels = []
        for (let i = 0; i < params.length; ++i) {
            const p = params[i]
            if (!p || !p.required || p.kind === "boolean")
                continue
            const rawVal = parameterValues && parameterValues[p.id] !== undefined
                ? parameterValues[p.id] : p.default
            if (String(rawVal ?? "").trim().length === 0)
                missingLabels.push(p.label || p.id)
        }
        if (missingLabels.length > 0) {
            paletteToast.showMessage("请先填写必填参数：" + missingLabels.join("、"), true)
            return
        }
        if (selectedTool.requires_android_device && androidBackend
                && !androidBackend.availableDeviceForTool(selectedToolId)) {
            paletteToast.showMessage("请先连接并选择目标 Android 设备", true)
            return
        }
        const valuesCopy = _cloneValues(parameterValues)
        for (let i = 0; i < params.length; ++i) {
            const p = params[i]
            if (p && valuesCopy[p.id] === undefined)
                valuesCopy[p.id] = p.default !== undefined ? p.default : ""
        }
        const targetTool = selectedTool
        const rendered = controller && typeof controller.renderToolCommand === "function"
            ? controller.renderToolCommand(selectedToolId, valuesCopy)
            : _commandPreviewText(targetTool)
        if (targetTool.presentation && targetTool.presentation.confirm_before_run) {
            localConfirmRunDialog.openForRun(valuesCopy, function() {
                // Main.qml is about to show and focus the main window's
                // terminal — restoring a foreign previous window would fight
                // trayController.show_window(), so do not restore focus here.
                root.controller.closePalette(false)
                root.sendToTerminalRequested(targetTool, valuesCopy, rendered)
            }, targetTool.id, targetTool.title, targetTool.revision)
            return
        }
        controller.closePalette(false)
        sendToTerminalRequested(targetTool, valuesCopy, rendered)
    }

    component ToolbarActionButton: PrimaryButton {
        captionAction: true
        implicitHeight: Theme.captionActionHeight
        Layout.preferredWidth: compact ? Theme.captionActionHeight : implicitWidth
        color: captionSelected ? _visualPalette.primaryContainer
            : (hovered || pressed) && !captionHighlight ? _visualPalette.navigationHover : "transparent"
        foregroundColor: captionSelected || captionHighlight ? _visualPalette.primaryText : _visualPalette.textPrimary
        border.width: 0
        radius: Theme.radiusSmall
        horizontalPadding: Theme.space8
        contentSpacing: 6
        glyphSize: 18
        labelFontSize: Theme.fontSupporting
        labelFontWeight: Font.Normal
        disabledOpacity: 0.4
        showHoverTips: compact
    }

    component EdgeResizeArea: MouseArea {
        id: resizeArea
        property int edges: 0
        width: (edges & (Qt.LeftEdge | Qt.RightEdge)) ? Theme.space8 : parent.width
        height: (edges & (Qt.TopEdge | Qt.BottomEdge)) ? Theme.space8 : parent.height
        z: 40
        hoverEnabled: false
        cursorShape: {
            if (edges === Qt.LeftEdge || edges === Qt.RightEdge)
                return Qt.SizeHorCursor
            if (edges === Qt.TopEdge || edges === Qt.BottomEdge)
                return Qt.SizeVerCursor
            if ((edges === (Qt.LeftEdge | Qt.TopEdge))
                    || (edges === (Qt.RightEdge | Qt.BottomEdge)))
                return Qt.SizeFDiagCursor
            return Qt.SizeBDiagCursor
        }
        onPressed: function(mouse) {
            mouse.accepted = true
            root.startSystemResize(resizeArea.edges)
        }
    }

    // ── Surface ─────────────────────────────────────────────
    Item {
        id: paletteBody
        anchors.fill: parent

        Rectangle {
            id: cardSurface
            objectName: "commandPaletteSurface"
            anchors.fill: parent
            radius: root.nativeCardFrame ? 0 : Theme.radiusLarge
            color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainerLow
            border.width: root.nativeCardFrame ? 0 : 1
            border.color: _visualPalette.outlineVariant
            clip: true
            GlassSurface {
                anchors.fill: parent; cornerRadius: parent.radius
                variant: "prominent"
                elevated: false
                tintColor: _visualPalette.surfaceContainerLow
                z: -0.5
            }

            ColumnLayout {
                anchors.fill: parent
                spacing: 0

                // ── Header ───────────────────────────────
                Item {
                    objectName: "commandPaletteHeader"
                    Layout.fillWidth: true
                    Layout.preferredHeight: 52

                    MouseArea {
                        // Header background drag moves the window.
                        objectName: "commandPaletteHeaderDragArea"
                        anchors.fill: parent
                        anchors.rightMargin: headerActions.implicitWidth + Theme.space16
                        property point pressPosition: Qt.point(0, 0)
                        property bool systemDragging: false
                        onPressed: function(mouse) {
                            pressPosition = Qt.point(mouse.x, mouse.y)
                            systemDragging = false
                        }
                        onPositionChanged: function(mouse) {
                            if (pressed && !systemDragging
                                    && Math.max(Math.abs(mouse.x - pressPosition.x),
                                                Math.abs(mouse.y - pressPosition.y))
                                        >= Qt.styleHints.startDragDistance) {
                                systemDragging = true
                                root.startSystemMove()
                            }
                        }
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Theme.space20
                        anchors.rightMargin: Theme.space16
                        spacing: Theme.space4

                        Rectangle {
                            Layout.preferredWidth: Theme.captionActionHeight
                            Layout.preferredHeight: Theme.captionActionHeight
                            radius: Theme.radiusSmall
                            color: _visualPalette.primaryContainer
                            MaterialIcon {
                                anchors.centerIn: parent
                                icon: "code"
                                iconSize: 18
                                color: _visualPalette.primaryText
                            }
                        }

                        Text {
                            objectName: "commandPaletteTitle"
                            Layout.leftMargin: Theme.space8
                            text: "自定义脚本"
                            color: _visualPalette.textPrimary
                            font.pixelSize: Theme.fontComponentTitle
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }

                        Item { Layout.fillWidth: true }

                        RowLayout {
                            id: headerActions
                            spacing: Theme.space4

                            // Foreground mode: full management actions.
                            ToolbarActionButton {
                                objectName: "paletteImportScriptButton"
                                visible: !root.controller.backgroundMode
                                compact: root.compactHeaderActions
                                text: "导入"
                                iconName: "file_download"
                                onClicked: {
                                    if (root.controller.prepareManagement())
                                        root.importRequested()
                                }
                            }
                            ToolbarActionButton {
                                objectName: "paletteCreateScriptButton"
                                visible: !root.controller.backgroundMode
                                compact: root.compactHeaderActions
                                text: "新建"
                                iconName: "add"
                                onClicked: {
                                    if (root.controller.prepareManagement())
                                        root.createRequested()
                                }
                            }
                            Rectangle {
                                visible: !root.controller.backgroundMode
                                Layout.preferredWidth: Theme.borderWidthThin
                                Layout.preferredHeight: 16
                                Layout.leftMargin: Theme.space4
                                Layout.rightMargin: Theme.space4
                                color: _visualPalette.outlineVariant
                            }
                            ToolbarActionButton {
                                objectName: "paletteShareScriptButton"
                                visible: !root.controller.backgroundMode
                                compact: root.compactHeaderActions
                                text: "分享"
                                iconName: "file_upload"
                                enabled: root.hasSelectedTool
                                // Share acts on the palette's own selection and
                                // reports through toastRequested — no selection
                                // sync into the main app, no window closing.
                                onClicked: {
                                    if (root.controller
                                            && typeof root.controller.exportSelectedScriptToClipboard === "function")
                                        root.controller.exportSelectedScriptToClipboard()
                                }
                            }
                            ToolbarActionButton {
                                objectName: "paletteEditScriptButton"
                                visible: !root.controller.backgroundMode
                                compact: root.compactHeaderActions
                                text: "编辑"
                                iconName: "edit"
                                enabled: root.selectedEditable && !root.selectedRunning
                                onClicked: {
                                    const tid = root.selectedToolId
                                    if (root.controller.prepareManagement())
                                        root.editRequested(tid)
                                }
                            }
                            ToolbarActionButton {
                                objectName: "paletteDeleteScriptButton"
                                visible: !root.controller.backgroundMode
                                compact: root.compactHeaderActions
                                text: "删除"
                                iconName: "delete_outline"
                                enabled: root.hasSelectedTool && !root.selectedRunning
                                foregroundColor: hovered ? _visualPalette.errorColor
                                    : captionHighlight ? _visualPalette.primaryText : _visualPalette.textPrimary
                                onClicked: {
                                    const tid = root.selectedToolId
                                    if (root.controller.prepareManagement())
                                        root.deleteRequested(tid)
                                }
                            }
                            Rectangle {
                                visible: !root.controller.backgroundMode
                                Layout.preferredWidth: Theme.borderWidthThin
                                Layout.preferredHeight: 16
                                Layout.leftMargin: Theme.space4
                                Layout.rightMargin: Theme.space4
                                color: _visualPalette.outlineVariant
                            }

                            // Background mode: only a clean escape hatch.
                            ToolbarActionButton {
                                objectName: "paletteOpenMainWindowButton"
                                visible: root.controller.backgroundMode
                                compact: root.compactHeaderActions
                                text: "打开主窗口"
                                iconName: "open_in_new"
                                onClicked: root.controller.openMainWindow()
                            }
                            Rectangle {
                                visible: root.controller.backgroundMode
                                Layout.preferredWidth: Theme.borderWidthThin
                                Layout.preferredHeight: 16
                                Layout.leftMargin: Theme.space4
                                Layout.rightMargin: Theme.space4
                                color: _visualPalette.outlineVariant
                            }

                            // Always available: pin + close.
                            ToolbarActionButton {
                                id: palettePinButton
                                objectName: "palettePinButton"
                                compact: root.compactHeaderActions
                                // Always two characters so the label never
                                // crowds the close button when toggled.
                                text: "置顶"
                                iconName: "push_pin"
                                captionSelected: root.controller.pinned
                                Accessible.name: root.controller.pinned ? "取消置顶" : "置顶弹窗"
                                onClicked: root.controller.togglePinned()

                                // ToolbarActionButton's built-in HoverTips only
                                // covers compact mode; supplement the full state
                                // tooltip for the roomy header.
                                AppToolTip {
                                    requested: palettePinButton.hovered && !palettePinButton.compact
                                    delay: Theme.tooltipDelay
                                    text: root.controller.pinned ? "取消置顶" : "置顶弹窗"
                                }
                            }
                            DialogActionButton {
                                id: closePaletteButton
                                objectName: "closeCommandPaletteButton"
                                Layout.preferredWidth: Theme.captionActionHeight
                                Layout.preferredHeight: Theme.captionActionHeight
                                compact: true
                                captionAction: true
                                text: "关闭"
                                iconName: "close"
                                glyphSize: 18
                                foregroundColor: _visualPalette.textSecondary
                                border.width: 0
                                radius: Theme.radiusSmall
                                color: hovered ? _visualPalette.navigationHover : "transparent"
                                Accessible.name: "关闭自定义脚本"
                                onClicked: root.controller.closePalette(true)

                                AppToolTip {
                                    requested: closePaletteButton.hovered
                                    delay: Theme.tooltipDelay
                                    text: "关闭 (Esc)"
                                }
                            }
                        }
                    }

                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: Theme.borderWidthThin
                        color: _visualPalette.outlineVariant
                    }
                }

                // ── Body: two-pane layout ─────────────────
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 0

                    Item {
                        Layout.preferredWidth: Math.min(310, Math.max(256, Math.round(root.width * 0.34)))
                        Layout.minimumWidth: 248
                        Layout.fillHeight: true

                        CustomScriptList {
                            id: scriptList
                            objectName: "paletteScriptList"
                            anchors.fill: parent
                            controller: root.controller
                            listModel: root.controller ? root.controller.toolsModel : null
                            showSearchAndFilters: true
                            searchQuery: root.controller ? (root.controller.customScriptSearchQuery || "") : ""
                            onSearchEdited: function(query) {
                                if (root.controller && typeof root.controller.setToolSearchQuery === "function")
                                    root.controller.setToolSearchQuery(query)
                            }
                            onToolActivated: function(toolId) { root.controller.selectTool(toolId) }
                            onToolRunRequested: function(toolId) {
                                root.controller.selectTool(toolId)
                                root.pendingRunToolId = toolId
                                Qt.callLater(root.dispatchQuickRun)
                            }
                            onSearchSubmitRequested: {
                                if (root.hasSelectedTool && !root.selectedRunning)
                                    detailPanel.runSelectedTool()
                            }
                            onReorderFailed: paletteToast.showMessage("脚本排序保存失败，请重试。", true)
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: Theme.borderWidthThin
                        Layout.fillHeight: true
                        color: _visualPalette.outlineVariant
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        // Empty state
                        Column {
                            anchors.centerIn: parent
                            visible: !root.hasSelectedTool
                            spacing: Theme.space8

                            MaterialIcon {
                                anchors.horizontalCenter: parent.horizontalCenter
                                icon: "code"
                                iconSize: 32
                                color: _visualPalette.textSecondary
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "暂无选中的自定义脚本"
                                color: _visualPalette.textPrimary
                                font.pixelSize: Theme.fontBody
                                font.weight: Font.DemiBold
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "从左侧选择脚本，或点击右上角“新建”快速添加"
                                color: _visualPalette.textSecondary
                                font.pixelSize: Theme.fontCaption
                            }
                        }

                        CustomToolDetailPanel {
                            id: detailPanel
                            objectName: "paletteDetailPanel"
                            anchors.fill: parent
                            anchors.margins: Theme.space12
                            visible: root.hasSelectedTool
                            controller: root.controller
                            androidBackend: root.androidBackend
                            parentWindow: root
                            parameterValues: root.parameterValues
                            displayedTool: root.selectedTool
                            splitConsole: true
                            // The palette footer already owns the run action;
                            // suppress the duplicate header button here.
                            showHeaderRunButton: false
                            actionsInTitleBar: true
                            deviceInTitleBar: false
                            submitParametersOnEnter: true
                            allowManagement: false
                            onConfirmRunRequested: function(values) {
                                localConfirmRunDialog.openForRun(values, null,
                                    root.selectedToolId, root.selectedTool.title, root.selectedTool.revision)
                            }
                            onToastRequested: function(message, error) {
                                paletteToast.showMessage(message, error)
                            }
                        }
                    }
                }

                // ── Footer ──────────────────────────────────
                Item {
                    objectName: "commandPaletteFooter"
                    Layout.fillWidth: true
                    Layout.preferredHeight: Theme.controlHeight + Theme.space24

                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        height: Theme.borderWidthThin
                        color: _visualPalette.outlineVariant
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: Theme.space20
                        anchors.rightMargin: Theme.space20
                        spacing: Theme.space8

                        Text {
                            objectName: "commandPaletteHint"
                            text: "↑↓ 选择 · Enter 运行 · Esc 关闭"
                            color: _visualPalette.textSecondary
                            font.pixelSize: Theme.fontCaption
                        }

                        Item { Layout.fillWidth: true }

                        DialogActionButton {
                            objectName: "paletteSendToTerminalButton"
                            // Unified across foreground and background modes:
                            // eligible whenever the terminal plugin is installed
                            // and the selection is a single-line shell command.
                            visible: root.canRunSelectedInTerminal
                            text: "发送到终端"
                            iconName: "terminal"
                            enabled: root.hasSelectedTool && !root.selectedRunning
                            onClicked: root.sendSelectedToTerminal()
                        }

                        DialogActionButton {
                            objectName: "paletteCloseButton"
                            text: "关闭"
                            onClicked: root.controller.closePalette(true)
                        }

                        DialogActionButton {
                            objectName: "paletteRunScriptButton"
                            primaryAction: !root.selectedRunning
                            destructive: root.selectedRunning
                            iconName: root.selectedRunning ? "stop" : "play_arrow"
                            text: root.selectedRunning ? "停止运行" : "运行"
                            enabled: root.hasSelectedTool
                            onClicked: detailPanel.runSelectedTool()
                        }
                    }
                }
            }
        }

        // ── Resize handles (frameless / custom-caption windows) ──
        EdgeResizeArea {
            anchors.left: parent.left; anchors.top: parent.top
            edges: Qt.LeftEdge | Qt.TopEdge
        }
        EdgeResizeArea {
            anchors.right: parent.right; anchors.top: parent.top
            edges: Qt.RightEdge | Qt.TopEdge
        }
        EdgeResizeArea {
            anchors.left: parent.left; anchors.bottom: parent.bottom
            edges: Qt.LeftEdge | Qt.BottomEdge
        }
        EdgeResizeArea {
            anchors.right: parent.right; anchors.bottom: parent.bottom
            edges: Qt.RightEdge | Qt.BottomEdge
        }
        EdgeResizeArea {
            anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter
            edges: Qt.LeftEdge
        }
        EdgeResizeArea {
            anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
            edges: Qt.RightEdge
        }
        EdgeResizeArea {
            anchors.top: parent.top; anchors.horizontalCenter: parent.horizontalCenter
            edges: Qt.TopEdge
        }
        EdgeResizeArea {
            anchors.bottom: parent.bottom; anchors.horizontalCenter: parent.horizontalCenter
            edges: Qt.BottomEdge
        }

        // Soft shadow for the frameless presentation without a native frame.
        MultiEffect {
            id: cardShadow
            visible: !root.nativeCardFrame
            anchors.fill: cardSurface
            source: cardSurface
            z: -1
            shadowEnabled: visible
            shadowBlur: 0.7
            blurMax: 32
            shadowOpacity: _visualPalette.darkMode ? 0.72 : 0.42
            shadowColor: _visualPalette.dialogShadow
            shadowHorizontalOffset: 0
            shadowVerticalOffset: 6
        }
    }

    ConfirmRunDialog {
        id: localConfirmRunDialog
        objectName: "paletteConfirmRunDialog"
        controller: root.controller
        parentWindow: root
        onTargetInvalidated: paletteToast.showMessage("脚本已变更，请重新确认运行。", true)
    }

    ExecutionCapacityDialog {
        id: localCapacityDialog
        objectName: "paletteExecutionCapacityDialog"
        controller: root.controller
        autoOpen: false
    }

    StatusToast {
        id: paletteToast
    }

    Shortcut {
        sequence: "Esc"
        context: Qt.WindowShortcut
        onActivated: {
            if (scriptList.menuOpen)
                scriptList.closeMenus()
            else if (!localConfirmRunDialog.visible && !localCapacityDialog.visible
                     && !root.secondaryDialogOpen)
                root.controller.closePalette(true)
        }
    }
    Shortcut {
        sequence: "Ctrl+K"
        context: Qt.WindowShortcut
        onActivated: {
            if (!localConfirmRunDialog.visible && !localCapacityDialog.visible
                    && !root.secondaryDialogOpen)
                root.controller.closePalette(true)
        }
    }
}
