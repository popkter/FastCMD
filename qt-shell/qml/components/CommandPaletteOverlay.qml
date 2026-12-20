pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

AppDialog {
    id: root
    objectName: "commandPaletteDialog"
    animatePresentation: true
    resizableShadow: true

    required property var controller
    required property var parameterValues
    property var androidBackend: null
    property bool terminalPluginInstalled: true
    property bool secondaryDialogOpen: false

    readonly property bool openState: visible && !closing
    readonly property real overlayWidth: Overlay.overlay ? Overlay.overlay.width : 1100
    readonly property real overlayHeight: Overlay.overlay ? Overlay.overlay.height : 740
    width: Math.min(740, Math.max(520, overlayWidth - 64))
    height: Math.min(640, Math.max(420, overlayHeight - 64))
    modal: true
    focus: true
    padding: 0
    closePolicy: secondaryDialogOpen ? Popup.NoAutoClose : (Popup.CloseOnEscape | Popup.CloseOnPressOutside)

    property var missingParameterIds: []
    readonly property var selectedTool: controller && controller.selectedTool ? controller.selectedTool : ({})
    readonly property string selectedToolId: selectedTool && selectedTool.id ? String(selectedTool.id) : ""
    readonly property bool hasSelectedTool: selectedToolId.length > 0
        && (!controller || typeof controller.isCustomScript !== "function" || controller.isCustomScript(selectedToolId))
    readonly property var selectedParameters: hasSelectedTool && selectedTool.parameters ? selectedTool.parameters : []
    readonly property bool selectedRunning: hasSelectedTool && controller
        && (typeof controller.runningFor === "function" ? controller.runningFor(selectedToolId) : !!controller.running)
    readonly property bool selectedEditable: hasSelectedTool && !!selectedTool.editable
    readonly property bool canRunSelectedInTerminal: hasSelectedTool
        && canRunInTerminal(selectedTool, _commandPreviewText(selectedTool))

    signal executeRequested(var tool, var values, string renderedCommand)
    signal confirmRunRequested(var tool, var values, string renderedCommand)
    signal importRequested()
    signal createRequested()
    signal editRequested()
    signal shareRequested()
    signal deleteRequested()
    signal toastRequested(string message, bool error)
    signal dismissed()

    onSelectedToolIdChanged: missingParameterIds = []
    onSecondaryDialogOpenChanged: {
        if (!secondaryDialogOpen && openState && !paletteDeviceSelector.popupVisible) {
            Qt.callLater(function() {
                if (root.openState && !root.secondaryDialogOpen && !paletteDeviceSelector.popupVisible)
                    scriptList.focusSearch()
            })
        }
    }
    onOpened: {
        if (!activeFocus && !secondaryDialogOpen && !paletteDeviceSelector.popupVisible)
            scriptList.focusSearch()
    }
    onClosed: {
        scriptList.closeMenus()
        missingParameterIds = []
        dismissed()
    }

    function currentToolId() {
        return hasSelectedTool ? selectedToolId : ""
    }

    function openPalette(preserveFilter) {
        if (controller && typeof controller.navigate === "function" && controller.section !== "custom")
            controller.navigate("custom")
        if (!preserveFilter && controller && typeof controller.setToolSearchQuery === "function")
            controller.setToolSearchQuery("")
        missingParameterIds = []
        open()
        if (!secondaryDialogOpen)
            scriptList.focusSearch()
    }

    function selectScript(toolId) {
        if (toolId && controller && typeof controller.selectTool === "function")
            controller.selectTool(toolId)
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

    function _kindOf(tool) {
        if (!tool)
            return ""
        if (tool.executor && tool.executor.kind)
            return String(tool.executor.kind).toLowerCase()
        if (tool.executorKind)
            return String(tool.executorKind).toLowerCase()
        return ""
    }

    function _kindLabel(tool) {
        const kind = _kindOf(tool)
        if (kind === "batch") return "ADB"
        if (kind === "powershell") return "PowerShell"
        if (kind === "python") return "Python"
        if (kind === "bash") return "Bash"
        return kind
    }

    function _toolIcon(tool) {
        if (tool && tool.presentation && tool.presentation.icon)
            return String(tool.presentation.icon)
        return _kindOf(tool) === "batch" ? "smartphone" : "terminal"
    }

    function _toolIconBg(tool) {
        const kind = _kindOf(tool)
        if (kind === "python") return _visualPalette.tertiaryContainer
        if (kind === "batch") return _visualPalette.successContainer
        return _visualPalette.runtimeBadge
    }

    function _toolIconFg(tool) {
        const kind = _kindOf(tool)
        if (kind === "python") return _visualPalette.tertiary
        if (kind === "batch") return _visualPalette.success
        return _visualPalette.runtimeBadgeText
    }

    function _commandPreviewText(tool) {
        if (!tool || !tool.executor)
            return ""
        const cmd = String(tool.executor.command || "")
        const args = tool.executor.args && tool.executor.args.length ? (" " + tool.executor.args.join(" ")) : ""
        return cmd + args
    }

    function canRunInTerminal(tool, command) {
        const kind = _kindOf(tool)
        return terminalPluginInstalled && (kind === "powershell" || kind === "batch" || kind === "process")
            && command.trim().length > 0 && !/[\r\n]/.test(command)
    }

    function withAndroidSerial(command, serial) {
        const adb = /^adb(?:\.exe)?\s+/i.exec(command)
        if (adb && !/[;&|\n\r]/.test(command) && !/\s-[sde](?:\s|$)/.test(command)) {
            const escaped = serial.replace(/[`"$]/g, "`$&")
            return 'adb -s "' + escaped + '" ' + command.slice(adb[0].length)
        }
        return "& { $__fc_s=$env:ANDROID_SERIAL; $env:ANDROID_SERIAL='" + serial.replace(/'/g, "''")
            + "'; try { " + command + " } finally { if ($null -eq $__fc_s) { "
            + "Remove-Item Env:ANDROID_SERIAL -ErrorAction SilentlyContinue"
            + " } else { $env:ANDROID_SERIAL=$__fc_s } } }"
    }

    function runSelectedScript() {
        if (!hasSelectedTool || secondaryDialogOpen)
            return
        const params = selectedParameters || []
        const missing = []
        const missingLabels = []
        for (let i = 0; i < params.length; ++i) {
            const p = params[i]
            if (!p || !p.required || p.kind === "boolean")
                continue
            const rawVal = parameterValues && parameterValues[p.id] !== undefined
                ? parameterValues[p.id] : p.default
            if (String(rawVal ?? "").trim().length === 0) {
                missing.push(p.id)
                missingLabels.push(p.label || p.id)
            }
        }
        missingParameterIds = missing
        if (missing.length > 0) {
            detailParameterForm.focusParameter(missing[0])
            toastRequested("请先填写必填参数：" + missingLabels.join("、"), true)
            return
        }
        if (selectedTool.requires_android_device && androidBackend
                && !androidBackend.availableDeviceForTool(selectedToolId)) {
            toastRequested("请先连接并选择目标 Android 设备", true)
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
            confirmRunRequested(targetTool, valuesCopy, rendered)
            return
        }
        close()
        executeRequested(targetTool, valuesCopy, rendered)
    }

    component ToolbarActionButton: PrimaryButton {
        captionAction: true
        implicitHeight: Theme.captionActionHeight
        Layout.preferredWidth: compact ? Theme.captionActionHeight : implicitWidth
        color: (hovered || pressed) && !captionHighlight ? _visualPalette.navigationHover : "transparent"
        foregroundColor: captionHighlight ? _visualPalette.primaryText : _visualPalette.textPrimary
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

    readonly property bool compactHeaderActions: root.width < 660

    contentItem: ColumnLayout {
        spacing: 0

        // The sort popup leaves keyboard focus in the palette.
        Keys.onEscapePressed: function(event) {
            if (scriptList.menuOpen)
                scriptList.closeMenus()
            else
                event.accepted = false
        }

        // 顶部标题与脚本操作栏（对齐独立页 WindowTitleBar 轻量无边框操作风格：导入/新建 | 分享/编辑/删除）
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: 52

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
                    Layout.leftMargin: Theme.space8
                    text: "自定义脚本"
                    color: _visualPalette.textPrimary
                    font.pixelSize: Theme.fontComponentTitle
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }

                Item { Layout.fillWidth: true }

                ToolbarActionButton {
                    objectName: "paletteImportScriptButton"
                    compact: root.compactHeaderActions
                    text: "导入"
                    iconName: "file_download"
                    onClicked: root.importRequested()
                }

                ToolbarActionButton {
                    objectName: "paletteCreateScriptButton"
                    compact: root.compactHeaderActions
                    text: "新建"
                    iconName: "add"
                    onClicked: root.createRequested()
                }

                Rectangle {
                    Layout.preferredWidth: Theme.borderWidthThin
                    Layout.preferredHeight: 16
                    Layout.leftMargin: Theme.space4
                    Layout.rightMargin: Theme.space4
                    color: _visualPalette.outlineVariant
                }

                ToolbarActionButton {
                    objectName: "paletteShareScriptButton"
                    compact: root.compactHeaderActions
                    text: "分享"
                    iconName: "file_upload"
                    enabled: root.hasSelectedTool
                    onClicked: root.shareRequested()
                }

                ToolbarActionButton {
                    objectName: "paletteEditScriptButton"
                    compact: root.compactHeaderActions
                    text: "编辑"
                    iconName: "edit"
                    enabled: root.selectedEditable && !root.selectedRunning
                    onClicked: root.editRequested()
                }

                ToolbarActionButton {
                    objectName: "paletteDeleteScriptButton"
                    compact: root.compactHeaderActions
                    text: "删除"
                    iconName: "delete_outline"
                    enabled: root.hasSelectedTool && !root.selectedRunning
                    foregroundColor: hovered ? _visualPalette.errorColor
                        : captionHighlight ? _visualPalette.primaryText : _visualPalette.textPrimary
                    onClicked: root.deleteRequested()
                }

                Rectangle {
                    Layout.preferredWidth: Theme.borderWidthThin
                    Layout.preferredHeight: 16
                    Layout.leftMargin: Theme.space4
                    Layout.rightMargin: Theme.space4
                    color: _visualPalette.outlineVariant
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
                    Accessible.name: "关闭自定义脚本弹窗"
                    onClicked: root.close()

                    AppToolTip {
                        requested: closePaletteButton.hovered
                        delay: Theme.tooltipDelay
                        text: "关闭 (Esc)"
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

        // 主体左右双栏：左侧复用未整合页面的 CustomScriptList（隐藏分类筛选栏），右侧展示详情与参数
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0

            // 左栏：100% 复用 CustomScriptList（与独立页面一致的列表样式、行高、选中滑块、排序和行内操作）
            Item {
                Layout.preferredWidth: Math.min(316, Math.max(272, Math.round(root.width * 0.42)))
                Layout.minimumWidth: 260
                Layout.fillHeight: true

                CustomScriptList {
                    id: scriptList
                    objectName: "paletteScriptList"
                    anchors.fill: parent
                    controller: root.controller
                    listModel: root.controller ? root.controller.toolsModel : null
                    showSearchAndFilters: true
                    showKindFilters: false
                    searchQuery: root.controller ? (root.controller.customScriptSearchQuery || "") : ""
                    onSearchEdited: function(query) {
                        if (root.controller && typeof root.controller.setToolSearchQuery === "function")
                            root.controller.setToolSearchQuery(query)
                    }
                    onToolActivated: function(toolId) { root.selectScript(toolId) }
                    onToolRunRequested: function(toolId) {
                        root.selectScript(toolId)
                        root.runSelectedScript()
                    }
                    onSearchSubmitRequested: root.runSelectedScript()
                    onReorderFailed: root.toastRequested("脚本排序保存失败，请重试。", true)
                }
            }

            // 垂直分隔线
            Rectangle {
                Layout.preferredWidth: Theme.borderWidthThin
                Layout.fillHeight: true
                color: _visualPalette.outlineVariant
            }

            // 右栏：脚本详情、管理操作、参数表单 / 命令预览
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                // 空态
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
                        text: "点击右上角“新建”或“导入”快速添加"
                        color: _visualPalette.textSecondary
                        font.pixelSize: Theme.fontCaption
                    }
                }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: Theme.space20
                    spacing: Theme.space12
                    visible: root.hasSelectedTool

                    // 脚本头部信息
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.space12

                        Rectangle {
                            Layout.alignment: Qt.AlignTop
                            Layout.preferredWidth: 38
                            Layout.preferredHeight: 38
                            radius: Theme.radiusSmall
                            color: root._toolIconBg(root.selectedTool)
                            MaterialIcon {
                                anchors.centerIn: parent
                                icon: root._toolIcon(root.selectedTool)
                                iconSize: Theme.iconMedium
                                color: root._toolIconFg(root.selectedTool)
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: Theme.space4

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: Theme.space8

                                Text {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    text: root.selectedTool.title || ""
                                    color: _visualPalette.textPrimary
                                    font.pixelSize: Theme.fontComponentTitle
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                }

                                Rectangle {
                                    readonly property string kindText: root._kindLabel(root.selectedTool)
                                    visible: kindText.length > 0
                                    Layout.preferredHeight: 20
                                    Layout.preferredWidth: detailKindText.implicitWidth + Theme.space12
                                    radius: Theme.radiusFull
                                    color: root._toolIconBg(root.selectedTool)
                                    Text {
                                        id: detailKindText
                                        anchors.centerIn: parent
                                        text: parent.kindText
                                        color: root._toolIconFg(root.selectedTool)
                                        font.pixelSize: Theme.fontSmall
                                        font.weight: Font.DemiBold
                                    }
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                visible: text.length > 0
                                text: String(root.selectedTool.description || "").trim()
                                color: _visualPalette.textSecondary
                                font.pixelSize: Theme.fontSupporting
                                wrapMode: Text.Wrap
                                maximumLineCount: 3
                                elide: Text.ElideRight
                            }
                        }
                    }

                    // Android 设备选择（仅在脚本使用 Android 设备时显示）
                    DeviceSelector {
                        id: paletteDeviceSelector
                        Layout.fillWidth: true
                        visible: !!root.selectedTool.uses_android_device && root.androidBackend !== null
                        compact: true
                        controller: root.androidBackend
                        toolId: root.selectedToolId
                        requiredDevice: !!root.selectedTool.requires_android_device
                        explicitTarget: !!root.selectedTool.android_explicit_target
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: Theme.borderWidthThin
                        color: _visualPalette.outlineVariant
                    }

                    // 参数区标题与状态（有参数时）
                    RowLayout {
                        Layout.fillWidth: true
                        visible: root.selectedParameters.length > 0
                        spacing: Theme.space8

                        Text {
                            text: "运行参数"
                            color: _visualPalette.textPrimary
                            font.pixelSize: Theme.fontLabel
                            font.weight: Font.DemiBold
                        }

                        Rectangle {
                            Layout.preferredHeight: 20
                            Layout.preferredWidth: paramStatusText.implicitWidth + Theme.space12
                            radius: Theme.radiusFull
                            color: detailParameterForm.hasDirtyParameters
                                ? _visualPalette.successContainer
                                : _visualPalette.surfaceContainer
                            Text {
                                id: paramStatusText
                                anchors.centerIn: parent
                                text: detailParameterForm.hasDirtyParameters ? "已填充上次参数" : "使用默认参数"
                                color: detailParameterForm.hasDirtyParameters
                                    ? _visualPalette.success
                                    : _visualPalette.textSecondary
                                font.pixelSize: Theme.fontSmall
                            }
                        }

                        Item { Layout.fillWidth: true }

                        DialogActionButton {
                            objectName: "paletteResetParametersButton"
                            Layout.preferredHeight: 28
                            implicitWidth: 56
                            horizontalPadding: Theme.space12
                            labelFontSize: Theme.fontCaption
                            text: "重置"
                            enabled: detailParameterForm.hasDirtyParameters
                            onClicked: {
                                detailParameterForm.resetToDefaults()
                                root.missingParameterIds = []
                            }
                        }
                    }

                    // 参数表单（直接嵌入，省去二次滑出抽屉）
                    DesktopScrollView {
                        id: parameterScroll
                        visible: root.selectedParameters.length > 0
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        contentWidth: availableWidth
                        clip: true
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                        ScrollBar.vertical.policy: ScrollBar.AsNeeded

                        ParameterForm {
                            id: detailParameterForm
                            width: parameterScroll.availableWidth
                            parameters: root.selectedParameters
                            controller: root.controller
                            parameterValues: root.parameterValues
                            missingParameterIds: root.missingParameterIds
                            inlineLabels: true
                            submitOnEnter: true

                            onParameterEdited: function(parameterId) {
                                const idx = root.missingParameterIds.indexOf(parameterId)
                                if (idx >= 0) {
                                    const next = root.missingParameterIds.slice()
                                    next.splice(idx, 1)
                                    root.missingParameterIds = next
                                }
                            }
                            onParametersReset: root.missingParameterIds = []
                            onSubmitRequested: root.runSelectedScript()
                        }
                    }

                    // 无参数时：命令预览卡片
                    Text {
                        visible: root.selectedParameters.length === 0
                        text: "执行命令"
                        color: _visualPalette.textPrimary
                        font.pixelSize: Theme.fontLabel
                        font.weight: Font.DemiBold
                    }

                    Rectangle {
                        visible: root.selectedParameters.length === 0
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Theme.radiusSmall
                        color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainer
                        border.width: _visualPalette.glassMode ? 0 : Theme.borderWidthThin
                        border.color: _visualPalette.outlineVariant
                        clip: true

                        GlassSurface {
                            anchors.fill: parent
                            cornerRadius: parent.radius
                            visible: _visualPalette.glassMode
                            tintColor: _visualPalette.surfaceContainer
                            z: -0.5
                        }

                        DesktopScrollView {
                            id: commandPreviewScroll
                            anchors.fill: parent
                            anchors.margins: Theme.space12
                            contentWidth: availableWidth
                            clip: true
                            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                            ScrollBar.vertical.policy: ScrollBar.AsNeeded

                            Text {
                                width: commandPreviewScroll.availableWidth
                                text: root._commandPreviewText(root.selectedTool).trim() || "（无命令内容）"
                                textFormat: Text.PlainText
                                color: _visualPalette.textPrimary
                                font.family: "Cascadia Mono, Consolas, monospace"
                                font.pixelSize: Theme.fontCode
                                wrapMode: Text.WrapAnywhere
                            }
                        }
                    }
                }
            }
        }

        // 底栏操作区（对齐 AppDialog 标准底栏规范）
        Item {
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
                    text: "↑↓ 选择 · 双击或 Enter 运行 · Esc 关闭"
                    color: _visualPalette.textSecondary
                    font.pixelSize: Theme.fontCaption
                }

                Item { Layout.fillWidth: true }

                DialogActionButton {
                    text: "关闭"
                    onClicked: root.close()
                }

                DialogActionButton {
                    objectName: "paletteRunScriptButton"
                    primaryAction: true
                    iconName: "play_arrow"
                    text: root.canRunSelectedInTerminal ? "在终端运行" : "运行"
                    enabled: root.hasSelectedTool
                    onClicked: root.runSelectedScript()
                }
            }
        }
    }
}
