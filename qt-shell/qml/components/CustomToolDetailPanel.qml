pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

Rectangle {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root
    objectName: "customToolDetailPanel"

    required property var controller
    required property var androidBackend
    required property var parentWindow
    required property var parameterValues
    required property var displayedTool
    property var missingParameterIds: []
    onDisplayedToolChanged: missingParameterIds = []
    readonly property string displayedToolId: displayedTool.id || ""
    onDisplayedToolIdChanged: {
        consoleMaximized = false
        runStartedAtMs = 0
        lastRunDurationText = ""
        if (cardMode)
            consoleExpanded = (displayedTool.parameters || []).length === 0 || controller.running
        // A different tool means a different console buffer: reload once.
        if (consoleText)
            consoleText.syncFullOutput()
    }
    onControllerChanged: {
        if (consoleText)
            consoleText.syncFullOutput()
    }
    property bool consoleMaximized: false
    property real consoleMaximizeProgress: consoleMaximized ? 1 : 0
    Behavior on consoleMaximizeProgress {
        enabled: root.splitConsole
        NumberAnimation {
            objectName: "customConsoleMaximizeAnimation"
            duration: root.cardMode && Theme.reducedMotion ? 0 : Theme.motionStandard
            easing.type: root.cardMode ? Easing.BezierSpline : Easing.InOutCubic
            easing.bezierCurve: root.cardMode ? Theme.motionEaseOut : []
        }
    }
    property bool splitConsole: false
    // Hosts that own a dedicated run action (e.g. the command palette footer)
    // set this to false to suppress the duplicate header run button.
    property bool showHeaderRunButton: true
    property bool cardMode: false
    property bool consoleExpanded: cardMode ? (displayedTool.parameters || []).length === 0 || controller.running
        : !splitConsole || controller.running
    property real consoleReveal: consoleExpanded ? 1 : 0
    Behavior on consoleReveal {
        enabled: root.splitConsole
        NumberAnimation {
            objectName: "customConsoleRevealAnimation"
            duration: root.cardMode && Theme.reducedMotion ? 0 : Theme.motionStandard
            easing.type: root.cardMode ? Easing.BezierSpline : Easing.InOutCubic
            easing.bezierCurve: root.cardMode ? Theme.motionEaseOut : []
        }
    }
    property real consoleHeightRatio: 0.4
    property real consoleHeightRatioCard: 0.54
    readonly property real separatorHeight: splitConsole && !cardMode ? Theme.space12 : Theme.space8
    property double runStartedAtMs: 0
    property string lastRunDurationText: ""
    readonly property bool executionRunning: !!controller.running
    onExecutionRunningChanged: {
        if (executionRunning) {
            runStartedAtMs = Date.now()
        } else if (runStartedAtMs > 0) {
            const secs = Math.max(0.01, (Date.now() - runStartedAtMs) / 1000)
            lastRunDurationText = secs.toFixed(2) + "s"
            runStartedAtMs = 0
        }
        if (splitConsole && executionRunning)
            consoleExpanded = true
    }
    property bool allowManagement: true
    property bool actionsInTitleBar: false
    property bool deviceInTitleBar: false
    // True while the inline Android device selector (or its tooltip) is open.
    readonly property bool devicePopupOpen: inlineDeviceSelector.overlayVisible
    property bool externalRun: false
    property bool submitParametersOnEnter: false
    property bool compactLayout: false
    property bool sharedCardBackground: false
    property bool showHeading: true
    property real panelPadding: compactLayout ? Theme.space8 : Theme.detailPanelPadding
    property real minimumFormReservedHeight: Theme.detailFormReservedHeight
    readonly property bool narrowManagementLayout: allowManagement && width < Theme.detailCompactWidth
    readonly property bool compactConsoleActions: consolePanel.width < (splitConsole ? 560 : 458)
    readonly property bool showConsoleStatusText: !compactConsoleActions
        || cardMode || consolePanel.width >= (splitConsole ? 340 : 280)
    readonly property color consoleStatusColor: controller.running ? _visualPalette.consoleWarning
        : controller.statusText === "执行成功" ? _visualPalette.success
        : controller.statusText.indexOf("执行失败") === 0 ? _visualPalette.consoleError
        : _visualPalette.consoleMuted

    signal editRequested()
    signal deleteRequested()
    signal confirmRunRequested(var values)
    signal runRequested()
    signal toastRequested(string message, bool error)

    radius: Theme.radiusMedium
    color: sharedCardBackground || _visualPalette.glassMode || splitConsole ? "transparent" : _visualPalette.surfaceContainerLow
    GlassSurface {
        anchors.fill: parent; cornerRadius: parent.radius; z: -0.5
        visible: _visualPalette.glassMode && !root.sharedCardBackground && !root.splitConsole
    }
    border.width: 0
    clip: true

    function kindLabel() {
        if (!root.displayedTool.executor)
            return ""
        const kind = root.displayedTool.executor.kind
        return kind === "batch" ? "ADB"
            : kind === "powershell" ? "PowerShell"
            : kind === "python" ? "Python" : kind
    }

    function kindColor() {
        const kind = root.displayedTool.executor ? root.displayedTool.executor.kind : ""
        return kind === "python" ? _visualPalette.tertiary
            : kind === "batch" ? _visualPalette.success : _visualPalette.runtimeBadgeText
    }

    function kindBackground() {
        const kind = root.displayedTool.executor ? root.displayedTool.executor.kind : ""
        return kind === "python" ? _visualPalette.tertiaryContainer
            : kind === "batch" ? _visualPalette.successContainer : _visualPalette.runtimeBadge
    }

    function runSelectedTool() {
        if (root.externalRun && !root.cardMode) {
            if (root.splitConsole && root.displayedTool.id && !root.controller.running)
                root.consoleExpanded = true
            root.runRequested()
            return
        }
        if (!root.controller.running) {
            const missingIds = []
            const missingLabels = []
            for (const param of root.displayedTool.parameters || []) {
                if (!param.required || param.kind === "boolean")
                    continue
                const value = root.parameterValues[param.id] !== undefined
                    ? root.parameterValues[param.id] : param.default
                if (value === undefined || value === null || String(value).length === 0) {
                    missingIds.push(param.id)
                    missingLabels.push(param.label)
                }
            }
            root.missingParameterIds = missingIds
            if (missingIds.length > 0) {
                if (root.cardMode && root.consoleMaximized) {
                    root.consoleMaximized = false
                    root.consoleExpanded = false
                    Qt.callLater(() => parameterForm.focusParameter(missingIds[0]))
                }
                const field = parameterForm.focusParameter(missingIds[0])
                if (field) {
                    const top = field.mapToItem(parameterColumn, 0, 0).y
                    if (top < parameterArea.contentY || top + field.height > parameterArea.contentY + parameterArea.height)
                        parameterArea.contentY = Math.max(0, Math.min(top, parameterArea.contentHeight - parameterArea.height))
                }
                root.toastRequested("请先填写必填参数：" + missingLabels.join("、"), true)
                return
            }
            if (root.splitConsole && root.displayedTool.id)
                root.consoleExpanded = true
        }
        if (root.externalRun) {
            root.runRequested()
        } else if (root.controller.running) {
            root.controller.stopExecution()
        } else if (root.displayedTool.presentation
                   && root.displayedTool.presentation.confirm_before_run) {
            root.confirmRunRequested(root.parameterValues)
        } else {
            root.controller.runSelected(root.parameterValues)
        }
    }

    Rectangle {
        id: formPanel
        objectName: "customParameterPanel"
        width: parent.width
        height: Math.max(0, consolePanel.y - consoleSeparator.height)
        opacity: root.splitConsole ? 1 - root.consoleMaximizeProgress : 1
        enabled: !root.splitConsole || !root.consoleMaximized
        radius: Theme.radiusMedium
        color: !root.sharedCardBackground && !_visualPalette.glassMode && root.splitConsole ? _visualPalette.surfaceContainerLow : "transparent"
        GlassSurface {
            anchors.fill: parent; cornerRadius: parent.radius; z: -0.5
            visible: !root.sharedCardBackground && _visualPalette.glassMode && root.splitConsole
        }
        border.width: 0
        clip: true

        Item {
            id: header
            objectName: "customScriptHeading"
            visible: root.showHeading
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: visible ? headingRow.implicitHeight + root.panelPadding * 2 : 0

            RowLayout {
                id: headingRow
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: root.panelPadding
                spacing: root.compactLayout ? Theme.space8 : Theme.space16

                Rectangle {
                    Layout.preferredWidth: root.compactLayout ? 32 : 46
                    Layout.preferredHeight: root.compactLayout ? 32 : 46
                    Layout.alignment: root.splitConsole ? Qt.AlignVCenter : Qt.AlignTop
                    radius: Theme.radiusMedium
                    color: root.kindBackground()
                    MaterialIcon {
                        anchors.centerIn: parent
                        icon: root.displayedTool.presentation
                            ? (root.displayedTool.presentation.icon || "terminal") : "terminal"
                        iconSize: Theme.iconLarge
                        color: root.kindColor()
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: Theme.space4
                    Row {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 0
                        Layout.minimumWidth: 0
                        spacing: Theme.space8
                        Text {
                            width: Math.max(0, Math.min(implicitWidth, parent.width
                                - (inlineKindBadge.visible ? inlineKindBadge.width + parent.spacing : 0)))
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.displayedTool.title || "请选择脚本"
                            color: _visualPalette.textPrimary
                            font.pixelSize: root.compactLayout ? Theme.fontSectionTitle : Theme.fontDetailTitle
                            font.weight: Font.Bold
                            elide: Text.ElideRight
                        }
                        Rectangle {
                            id: inlineKindBadge
                            objectName: root.splitConsole ? "customScriptKindBadge" : ""
                            visible: root.splitConsole && root.kindLabel().length > 0
                            anchors.verticalCenter: parent.verticalCenter
                            implicitWidth: badgeText.implicitWidth + 16
                            implicitHeight: 22
                            radius: height / 2
                            color: root.kindBackground()
                            Text {
                                id: badgeText
                                anchors.centerIn: parent
                                text: root.kindLabel()
                                color: root.kindColor()
                                font.pixelSize: Theme.fontSmall
                            }
                        }
                    }
                    Text {
                        Layout.fillWidth: true
                        objectName: "customScriptDescription"
                        text: root.displayedTool.id ? (root.displayedTool.description || "").trim() : "选择脚本以查看参数、运行状态和输出"
                        visible: text.length > 0
                        color: _visualPalette.textSecondary
                        font.pixelSize: root.compactLayout ? Theme.fontSupporting : Theme.fontBody
                        wrapMode: root.compactLayout ? Text.Wrap : Text.NoWrap
                        maximumLineCount: root.compactLayout ? 2 : 1
                        elide: Text.ElideRight
                    }
                }

                Rectangle {
                    objectName: root.splitConsole ? "" : "customScriptKindBadge"
                    visible: !root.splitConsole && root.kindLabel().length > 0
                    implicitWidth: root.compactLayout ? 76 : 98
                    implicitHeight: 22
                    Layout.alignment: Qt.AlignTop
                    Layout.topMargin: root.compactLayout ? 0 : 6
                    radius: Theme.radiusTiny
                    color: root.kindBackground()
                    Text {
                        anchors.centerIn: parent
                        text: root.kindLabel()
                        color: root.kindColor()
                        font.pixelSize: Theme.fontSmall
                    }
                }
                PrimaryButton {
                    objectName: "customHeaderPythonCheckButton"
                    visible: root.splitConsole && !!root.displayedTool.executor
                        && root.displayedTool.executor.kind === "python"
                        && typeof root.controller.checkSelectedPythonDependencies === "function"
                    enabled: !root.controller.running && !root.controller.pythonDoctorChecking && !root.controller.pythonRuntimeBusy
                    text: "检查依赖"
                    iconName: "fact_check"
                    tonal: true
                    implicitHeight: Theme.controlHeightSmall
                    labelFontSize: Theme.fontSupporting
                    glyphSize: 18
                    compact: root.width < 520
                    onClicked: root.controller.checkSelectedPythonDependencies()
                }
                PrimaryButton {
                    objectName: "customHeaderRunButton"
                    visible: root.splitConsole && root.showHeaderRunButton
                    enabled: !!root.displayedTool.id
                    text: root.controller.running ? "停止运行" : "运行脚本"
                    iconName: root.controller.running ? "stop" : "play_arrow"
                    dangerStyle: root.controller.running
                    implicitHeight: Theme.controlHeightSmall
                    labelFontSize: Theme.fontSupporting
                    glyphSize: 18
                    compact: root.width < 380
                    onClicked: root.runSelectedTool()
                }
            }
            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.leftMargin: root.panelPadding
                anchors.rightMargin: root.panelPadding
                height: Theme.borderWidthThin
                color: _visualPalette.outlineVariant
            }
        }

        Flickable {
            id: parameterArea
            objectName: "customParameterArea"
            x: root.panelPadding
            anchors.top: header.bottom
            anchors.topMargin: root.cardMode ? Theme.space8 : header.visible ? (root.compactLayout ? Theme.space8 : Theme.space12) : 0
            width: parent.width - root.panelPadding * 2
            height: Math.max(0, actionArea.y - y - (root.actionsInTitleBar ? (root.splitConsole ? 0 : root.panelPadding) : Theme.space8))
            clip: true
            contentWidth: width
            contentHeight: parameterColumn.height
            boundsBehavior: Flickable.StopAtBounds
            acceptedButtons: Qt.NoButton
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            Column {
                id: parameterColumn
                width: parameterArea.width
                spacing: Theme.space8

                RowLayout {
                    id: paramSectionHeader
                    objectName: "customParameterSectionHeader"
                    width: parent.width
                    visible: root.splitConsole && (root.displayedTool.parameters || []).length > 0
                    height: visible ? 28 : 0
                    Text {
                        text: "运行参数"
                        font.pixelSize: Theme.fontCaption
                        font.weight: Font.DemiBold
                        color: _visualPalette.textPrimary
                    }
                    Rectangle {
                        implicitWidth: countText.implicitWidth + 12
                        implicitHeight: countText.implicitHeight + 4
                        radius: height / 2
                        color: _visualPalette.surfaceContainerHigh
                        Text {
                            id: countText
                            anchors.centerIn: parent
                            text: (root.displayedTool.parameters || []).length
                            color: _visualPalette.textSecondary
                            font.pixelSize: Theme.fontSmall
                        }
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        objectName: "customParameterDirtyCount"
                        visible: parameterForm.dirtyParameterCount > 0 && (!root.cardMode || paramSectionHeader.width >= 320)
                        text: "已修改 " + parameterForm.dirtyParameterCount + " 项"
                        color: _visualPalette.primary
                        font.pixelSize: Theme.fontSmall
                    }
                    PrimaryButton {
                        objectName: "customParameterResetButton"
                        visible: parameterForm.hasDirtyParameters && !root.controller.running
                        text: "恢复默认"
                        iconName: ""
                        implicitHeight: 26
                        radius: Theme.radiusTiny
                        labelFontSize: Theme.fontSmall
                        tonal: true
                        onClicked: parameterForm.resetToDefaults()
                    }
                    Text {
                        visible: !root.cardMode
                        text: "Enter 运行"
                        color: _visualPalette.textSecondary
                        font.pixelSize: Theme.fontSmall
                    }
                }
                Rectangle {
                    id: paramEmptyState
                    objectName: "customParameterEmptyState"
                    width: parent.width
                    visible: root.splitConsole && !!root.displayedTool.id
                        && (root.displayedTool.parameters || []).length === 0 && !inlineDeviceSelector.visible
                    height: visible ? (root.cardMode ? 36 : Theme.inputHeight) : 0
                    radius: Theme.radiusSmall
                    color: _visualPalette.glassMode && !root.cardMode ? "transparent" : _visualPalette.surfaceContainer
                    border.width: root.cardMode || !_visualPalette.glassMode ? 1 : 0
                    border.color: _visualPalette.outlineVariant
                    RowLayout {
                        visible: root.cardMode
                        anchors.fill: parent
                        anchors.leftMargin: Theme.space8
                        anchors.rightMargin: Theme.space8
                        spacing: Theme.space8
                        MaterialIcon {
                            Layout.preferredWidth: 16
                            Layout.preferredHeight: 16
                            icon: "task_alt"
                            iconSize: 16
                            color: _visualPalette.success
                        }
                        Text {
                            Layout.fillWidth: true
                            text: "无需配置参数，直接运行即可"
                            color: _visualPalette.textSecondary
                            font.pixelSize: Theme.fontCaption
                            elide: Text.ElideRight
                        }
                    }
                    Text {
                        visible: !root.cardMode
                        anchors.fill: parent
                        anchors.margins: Theme.space8
                        anchors.leftMargin: Theme.space12
                        anchors.rightMargin: Theme.space12
                        verticalAlignment: Text.AlignVCenter
                        text: "该脚本无需配置运行参数，可直接点击右上角「运行脚本」执行。"
                        color: _visualPalette.textSecondary
                        font.pixelSize: Theme.fontCaption
                        elide: Text.ElideRight
                    }
                }
                ParameterForm {
                    id: parameterForm
                    objectName: "customParameterForm"
                    width: parent.width
                    visible: parameters.length > 0
                    parameters: root.displayedTool.parameters || []
                    controller: root.controller
                    parameterValues: root.parameterValues
                    compactLayout: root.compactLayout
                    submitOnEnter: root.submitParametersOnEnter
                    missingParameterIds: root.missingParameterIds
                    onParameterEdited: parameterId => {
                        root.parameterValues[parameterId] = parameterForm.parameterValues[parameterId]
                        root.missingParameterIds = root.missingParameterIds.filter(id => id !== parameterId)
                    }
                    onParametersReset: root.missingParameterIds = []
                    onDefaultSaved: (parameterId, ok) => root.toastRequested(
                        ok ? "已设为默认值" : "保存默认值失败", !ok)
                    onSubmitRequested: {
                        if (root.displayedTool.id && !root.controller.running)
                            root.runSelectedTool()
                    }
                }

                DeviceSelector {
                    id: inlineDeviceSelector
                    width: parent.width
                    visible: !!root.displayedTool.uses_android_device && !root.deviceInTitleBar
                    controller: root.androidBackend
                    toolId: root.displayedTool.id || ""
                    requiredDevice: !!root.displayedTool.requires_android_device
                    explicitTarget: !!root.displayedTool.android_explicit_target
                }
            }
        }

        Rectangle {
            anchors.left: parameterArea.left
            anchors.right: parameterArea.right
            anchors.bottom: parameterArea.bottom
            height: 22
            visible: root.splitConsole && !_visualPalette.glassMode
                && parameterArea.contentHeight > parameterArea.height + 4
                && parameterArea.contentY + parameterArea.height < parameterArea.contentHeight - 4
            gradient: Gradient {
                GradientStop { position: 0; color: "transparent" }
                GradientStop { position: 1; color: _visualPalette.surfaceContainerLow }
            }
        }
        Item {
            id: actionArea
            objectName: "customActionArea"
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.leftMargin: root.panelPadding
            anchors.rightMargin: root.panelPadding
            anchors.bottomMargin: root.splitConsole ? root.panelPadding : 0
            height: root.actionsInTitleBar ? 0 : actionFlow.implicitHeight
            visible: !root.actionsInTitleBar

            Flow {
                id: actionFlow
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                spacing: Theme.space8
                layoutDirection: root.allowManagement ? Qt.LeftToRight : Qt.RightToLeft

                readonly property real halfButtonWidth: (width - spacing) / 2

                PrimaryButton {
                    visible: root.allowManagement && !!root.displayedTool.executor
                        && root.displayedTool.executor.kind === "python"
                        && typeof root.controller.checkSelectedPythonDependencies === "function"
                    enabled: visible && !root.controller.running && !root.controller.pythonDoctorChecking
                        && !root.controller.pythonRuntimeBusy
                    text: "检查 Python 依赖"
                    iconName: "fact_check"
                    tonal: true
                    onClicked: root.controller.checkSelectedPythonDependencies()
                }
                PrimaryButton {
                    id: editButton
                    showHoverTips: compact
                    objectName: "customEditButton"
                    visible: root.allowManagement
                    width: root.narrowManagementLayout
                        ? actionFlow.halfButtonWidth : Theme.detailActionWidth
                    height: Theme.controlHeightSmall
                    radius: Theme.radiusSmall
                    text: "编辑脚本"
                    iconName: ""
                    tonal: true
                    color: hovered ? _visualPalette.surfaceContainer : _visualPalette.surfaceContainerLow
                    border.color: _visualPalette.outline
                    foregroundColor: _visualPalette.textPrimary
                    labelFontSize: Theme.fontSupporting
                    labelFontWeight: Font.Normal
                    glyphSize: 18
                    contentSpacing: 7
                    enabled: !!root.displayedTool.editable && !root.controller.running
                    onClicked: root.editRequested()
                }

                PrimaryButton {
                    objectName: "customDeleteButton"
                    showHoverTips: compact
                    visible: root.allowManagement
                    width: root.narrowManagementLayout
                        ? actionFlow.halfButtonWidth : Theme.detailActionWidth
                    height: Theme.controlHeightSmall
                    radius: Theme.radiusSmall
                    tonal: true
                    color: _visualPalette.dangerAction
                    border.color: _visualPalette.errorColor
                    text: "删除脚本"
                    iconName: ""
                    foregroundColor: _visualPalette.textPrimary
                    labelFontSize: Theme.fontSupporting
                    labelFontWeight: Font.Normal
                    glyphSize: 18
                    contentSpacing: 7
                    enabled: !!root.displayedTool.id && !root.controller.running
                    onClicked: root.deleteRequested()
                }

                Item {
                    visible: root.allowManagement && !root.narrowManagementLayout
                    width: Math.max(0, actionFlow.width
                        - Theme.detailActionWidth * 2 - Theme.detailRunWidth
                        - actionFlow.spacing * 3)
                    height: Theme.controlHeightSmall
                }

                PrimaryButton {
                    id: runButton
                    showHoverTips: compact
                    objectName: "customRunButton"
                    width: root.allowManagement
                        ? (root.narrowManagementLayout
                            ? actionFlow.width : Theme.detailRunWidth)
                        : Math.min(Theme.detailRunWidth, actionFlow.width)
                    height: Theme.controlHeightSmall
                    radius: Theme.radiusSmall
                    text: root.controller.running ? "停止运行" : "运行脚本"
                    iconName: root.controller.running ? "stop" : "play_arrow"
                    tonal: true
                    color: hovered ? _visualPalette.primaryHover : _visualPalette.primary
                    border.width: 0
                    foregroundColor: "white"
                    labelFontSize: Theme.fontSupporting
                    labelFontWeight: Font.Medium
                    glyphSize: 16
                    contentSpacing: 6
                    enabled: !!root.displayedTool.id
                    onClicked: root.runSelectedTool()
                }
            }
        }

    }

    Item {
        id: consoleSeparator
        objectName: "customConsoleSeparator"
        visible: root.splitConsole && root.consoleMaximizeProgress < 0.99
        x: root.cardMode ? root.panelPadding : 0
        width: parent.width - x * 2
        y: formPanel.height
        height: root.splitConsole ? root.separatorHeight * (1 - root.consoleMaximizeProgress) : root.separatorHeight
        opacity: 1 - root.consoleMaximizeProgress

        Rectangle {
            anchors.centerIn: parent
            width: separatorMouse.containsMouse || separatorMouse.pressed ? 64 : 40
            height: separatorMouse.containsMouse || separatorMouse.pressed ? 4 : 3
            Behavior on width { NumberAnimation { duration: root.cardMode && Theme.reducedMotion ? 0 : Theme.motionStandard } }
            radius: height / 2
            color: separatorMouse.containsMouse || separatorMouse.pressed
                ? _visualPalette.primary : _visualPalette.outline
            visible: root.consoleExpanded
        }
        MouseArea {
            id: separatorMouse
            objectName: "customConsoleResizeHandle"
            anchors.fill: parent
            enabled: !root.consoleMaximized && root.consoleMaximizeProgress === 0
                && root.consoleExpanded && root.consoleReveal === 1
            hoverEnabled: true
            cursorShape: Qt.SizeVerCursor
            property real startY: 0
            property real startHeight: 0
            property real dragOvershoot: 0
            property bool dragSnapped: false
            onPressed: function(mouse) {
                dragOvershoot = 0
                dragSnapped = false
                startY = mapToItem(root, mouse.x, mouse.y).y
                startHeight = consolePanel.height
            }
            onReleased: {
                dragOvershoot = 0
                dragSnapped = false
            }
            onCanceled: {
                dragOvershoot = 0
                dragSnapped = false
            }
            onPositionChanged: function(mouse) {
                if (!pressed || dragSnapped)
                    return
                const delta = startY - mapToItem(root, mouse.x, mouse.y).y
                const requested = startHeight + delta
                const overshoot = Math.max(0, requested - consolePanel.maximumSplitHeight)
                if (overshoot > 48) {
                    dragSnapped = true
                    dragOvershoot = 0
                    root.consoleMaximized = true
                    root.consoleExpanded = true
                    root.toastRequested("已磁吸切换为「控制台最大化」，点击「还原」恢复分栏", false)
                    return
                }
                dragOvershoot = overshoot
                const ratio = Math.max(consolePanel.minimumSplitHeight,
                    Math.min(consolePanel.maximumSplitHeight, requested)) / Math.max(1, root.height)
                if (root.cardMode)
                    root.consoleHeightRatioCard = ratio
                else
                    root.consoleHeightRatio = ratio
            }
        }
    }

    Rectangle {
        id: dragHintPill
        objectName: "customConsoleDragHintPill"
        z: 50
        anchors.horizontalCenter: consoleSeparator.horizontalCenter
        y: Math.max(Theme.space8, consoleSeparator.y - height - Theme.space8)
        opacity: root.splitConsole && separatorMouse.pressed && separatorMouse.dragOvershoot > 2 ? 1 : 0
        visible: opacity > 0.01
        Behavior on opacity { NumberAnimation { duration: root.cardMode && Theme.reducedMotion ? 0 : Theme.motionFast } }
        width: Math.min(root.width - Theme.space24, dragHintText.implicitWidth + Theme.space20)
        height: dragHintText.implicitHeight + Theme.space12
        radius: Theme.radiusSmall
        color: _visualPalette.popupSurface
        border.width: 1
        border.color: _visualPalette.primary
        Text {
            id: dragHintText
            objectName: "customConsoleDragHintText"
            anchors.centerIn: parent
            width: parent.width - Theme.space16
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            font.pixelSize: Theme.fontCaption
            color: _visualPalette.textPrimary
            text: separatorMouse.dragOvershoot > 26
                ? "继续上拖将磁吸最大化控制台（不裁剪参数）"
                : "已达防裁剪下限 · 完整保留第 1 个参数"
        }
    }

    Rectangle {
        id: consolePanel
        objectName: "customConsolePanel"
        x: root.splitConsole && !root.cardMode ? 0 : root.panelPadding
        width: parent.width - x * 2
        readonly property real minimumSplitFormHeight: (header.visible ? header.height : 0)
            + (header.visible ? (root.compactLayout ? Theme.space8 : Theme.space12) : 0)
            + (root.actionsInTitleBar ? root.panelPadding : actionArea.height + root.panelPadding + Theme.space8)
            + (paramSectionHeader.visible ? paramSectionHeader.height + parameterColumn.spacing : 0)
            + ((root.displayedTool.parameters || []).length > 0 ? Math.max(Theme.inputHeight, parameterForm.firstItemHeight)
                : inlineDeviceSelector.visible ? inlineDeviceSelector.height : paramEmptyState.visible ? paramEmptyState.height : 0)
        readonly property real effectiveConsoleHeaderHeight: root.cardMode ? 34 : Theme.consoleHeaderHeight
        readonly property real availableConsoleHeight: root.cardMode
            ? Math.max(effectiveConsoleHeaderHeight, root.height - root.panelPadding * 2) : root.height
        readonly property real maximumSplitHeight: Math.max(effectiveConsoleHeaderHeight,
            availableConsoleHeight - minimumSplitFormHeight - root.separatorHeight)
        readonly property real minimumSplitHeight: Math.min(140, maximumSplitHeight)
        readonly property real formReservedHeight: Math.max(root.minimumFormReservedHeight,
            parameterArea.y + Math.min(parameterColumn.height, Theme.detailFormMaximumVisibleHeight)
            + actionArea.height + Theme.space8 * 2 + root.panelPadding)
        readonly property real expandedHeight: root.splitConsole
                ? (root.cardMode && (root.displayedTool.parameters || []).length === 0
                    ? maximumSplitHeight : Math.max(minimumSplitHeight,
                        Math.min(maximumSplitHeight, root.height * (root.cardMode ? root.consoleHeightRatioCard : root.consoleHeightRatio))))
                : Math.min(root.compactLayout ? root.height : Theme.consoleMaximumHeight,
                       Math.max(Math.min(Theme.consoleMinimumHeight,
                           Math.max(Theme.consoleHeaderHeight, root.height - parameterArea.y
                               - actionArea.height - root.panelPadding * 2)),
                           root.height - formReservedHeight))
        readonly property real normalHeight: effectiveConsoleHeaderHeight
            + (expandedHeight - effectiveConsoleHeaderHeight) * root.consoleReveal
        height: root.splitConsole ? normalHeight + (availableConsoleHeight - normalHeight) * root.consoleMaximizeProgress : normalHeight
        anchors.bottom: parent.bottom
        anchors.bottomMargin: root.splitConsole && !root.cardMode ? 0 : root.panelPadding
        radius: root.splitConsole && !root.cardMode ? Theme.radiusMedium : Theme.radiusSmall
        color: _visualPalette.glassMode ? "transparent" : _visualPalette.consoleBackground
        GlassSurface {
            anchors.fill: parent; cornerRadius: parent.radius; z: -0.5
            tintColor: _visualPalette.consoleBackground; tintStrength: 0.94
        }
        border.width: root.cardMode ? Theme.borderWidthThin : 0
        border.color: root.cardMode ? _visualPalette.consoleBorder : _visualPalette.outline
        clip: true

        function scrollConsoleToBottom() {
            if (!root.consoleExpanded || !consoleScroll.contentItem)
                return

            var flickable = consoleScroll.contentItem
            flickable.contentY = Math.max(0, flickable.contentHeight - flickable.height)
        }

        onHeightChanged: Qt.callLater(scrollConsoleToBottom)

        Rectangle {
            id: consoleHeader
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: consolePanel.effectiveConsoleHeaderHeight
            // Follow the panel edge through both collapse and restore animations.
            readonly property real outputHeight: Math.max(0, consolePanel.height - height)
            radius: consolePanel.radius
            bottomLeftRadius: root.splitConsole ? Math.max(0, radius - outputHeight) : radius
            bottomRightRadius: bottomLeftRadius
            color: _visualPalette.glassMode ? "transparent" : _visualPalette.consoleHeaderBackground
            GlassSurface {
                anchors.fill: parent; cornerRadius: parent.radius; z: -0.5
                tintColor: _visualPalette.consoleHeaderBackground
                tintStrength: 0.82; minimumTintOpacity: 0.74
            }
            RowLayout {
                id: consoleHeaderRow
                objectName: "customConsoleHeader"
                anchors.fill: parent
                anchors.leftMargin: root.cardMode ? 8 : root.compactConsoleActions ? 12 : 15
                anchors.rightMargin: root.cardMode ? 8 : root.compactConsoleActions ? 12 : 15
                spacing: root.cardMode ? 4 : root.compactConsoleActions ? 6 : 10
                Text {
                    text: "控制台输出"; color: _visualPalette.consoleText
                    font.pixelSize: root.cardMode ? Theme.fontCaption : Theme.fontSupporting
                    font.weight: Font.DemiBold
                }
                Item { visible: !root.compactConsoleActions; Layout.preferredWidth: 20 }
                Rectangle {
                    Layout.preferredWidth: 8
                    Layout.preferredHeight: 8
                    radius: Theme.radiusTiny
                    color: root.consoleStatusColor
                    Accessible.name: root.controller.statusText
                }
                Text {
                    visible: root.showConsoleStatusText
                    Layout.maximumWidth: root.cardMode ? 62 : root.splitConsole ? (root.compactConsoleActions ? 74 : 140) : implicitWidth
                    elide: Text.ElideRight
                    text: root.controller.statusText
                    color: root.consoleStatusColor
                    font.pixelSize: Theme.fontCaption
                }
                Rectangle {
                    implicitWidth: lineCountText.implicitWidth + 10
                    implicitHeight: lineCountText.implicitHeight + 4
                    radius: height / 2
                    color: Qt.alpha(_visualPalette.consoleMuted, 0.12)
                    objectName: "customConsoleLineCount"
                    readonly property int consoleLineCount: consoleText.consoleLineCount
                    visible: !root.compactConsoleActions && consoleLineCount > 0
                    property alias text: lineCountText.text
                    Text {
                        id: lineCountText
                        anchors.centerIn: parent
                        text: parent.consoleLineCount + " 行"
                            + (root.lastRunDurationText.length > 0 ? " · " + root.lastRunDurationText : "")
                        color: _visualPalette.consoleMuted
                        font.pixelSize: Theme.fontSmall
                    }
                }
                Item { Layout.fillWidth: true }
                PrimaryButton {
                    id: consoleCopyButton
                    objectName: "customConsoleCopyButton"
                    showHoverTips: compact
                    implicitWidth: root.cardMode ? 26 : root.compactConsoleActions ? 30 : 62
                    implicitHeight: root.cardMode ? 28 : 30
                    radius: Theme.radiusTiny
                    text: "复制"
                    enabled: consoleText.text.length > 0
                    disabledOpacity: 0.55
                    iconName: "content_copy"
                    compact: root.compactConsoleActions
                    Accessible.name: "复制控制台输出"
                    tonal: true
                    color: hovered ? _visualPalette.consoleBackground : "transparent"
                    border.width: 0
                    foregroundColor: hovered ? _visualPalette.consoleText : _visualPalette.consoleMuted
                    labelFontSize: 12
                    labelFontWeight: Font.Normal
                    glyphSize: 16
                    contentSpacing: 4
                    onClicked: {
                        if (typeof root.controller.copyTextToClipboard === "function") {
                            if (!root.controller.copyTextToClipboard(consoleText.text))
                                return
                        } else {
                            consoleText.selectAll(); consoleText.copy(); consoleText.deselect()
                        }
                        root.toastRequested("已复制控制台输出", false)
                    }
                }
                PrimaryButton {
                    objectName: "customConsoleClearButton"
                    showHoverTips: compact
                    implicitWidth: root.cardMode ? 26 : root.compactConsoleActions ? 30 : 62
                    implicitHeight: root.cardMode ? 28 : 30
                    radius: Theme.radiusTiny
                    text: "清空"
                    enabled: consoleText.text.length > 0
                    disabledOpacity: 0.55
                    iconName: "delete_sweep"
                    compact: root.compactConsoleActions
                    Accessible.name: "清空控制台输出"
                    tonal: true
                    color: hovered ? _visualPalette.consoleBackground : "transparent"
                    border.width: 0
                    foregroundColor: hovered ? _visualPalette.consoleText : _visualPalette.consoleMuted
                    labelFontSize: 12
                    labelFontWeight: Font.Normal
                    glyphSize: 16
                    contentSpacing: 4
                    onClicked: {
                        root.controller.clearConsole()
                        root.lastRunDurationText = ""
                    }
                }
                Rectangle {
                    visible: root.splitConsole
                    Layout.preferredWidth: 1
                    Layout.preferredHeight: 16
                    color: _visualPalette.consoleBorder
                }
                PrimaryButton {
                    objectName: "customConsoleMaximizeButton"
                    showHoverTips: compact
                    visible: root.splitConsole
                    implicitWidth: root.cardMode ? 26 : root.compactConsoleActions ? 30 : 76
                    implicitHeight: root.cardMode ? 28 : 30
                    radius: Theme.radiusTiny
                    text: root.consoleMaximized ? "还原" : "最大化"
                    iconName: root.consoleMaximized ? "fullscreen_exit" : "fullscreen"
                    compact: root.compactConsoleActions
                    Accessible.name: root.consoleMaximized ? "还原控制台输出" : "最大化控制台输出"
                    tonal: true
                    color: hovered ? _visualPalette.consoleBackground : "transparent"
                    foregroundColor: _visualPalette.consoleText
                    border.width: 0
                    labelFontSize: 12
                    labelFontWeight: Font.Normal
                    glyphSize: 16
                    contentSpacing: 4
                    onClicked: {
                        root.consoleMaximized = !root.consoleMaximized
                        if (root.consoleMaximized) {
                            root.consoleExpanded = true
                            root.toastRequested("已最大化控制台，点击「还原」恢复分栏", false)
                        } else {
                            root.toastRequested("已还原脚本详情分栏", false)
                        }
                    }
                }
                PrimaryButton {
                    objectName: "customConsoleToggle"
                    showHoverTips: compact
                    implicitWidth: root.cardMode ? 26 : root.compactConsoleActions ? 30 : 66
                    implicitHeight: root.cardMode ? 28 : 30
                    radius: Theme.radiusTiny
                    text: root.consoleExpanded ? "收起" : "展开"
                    iconName: root.consoleExpanded ? "expand_more" : "expand_less"
                    compact: root.compactConsoleActions
                    Accessible.name: root.consoleExpanded ? "收起控制台输出" : "展开控制台输出"
                    tonal: true
                    color: hovered ? _visualPalette.consoleBackground : "transparent"
                    border.width: 0
                    foregroundColor: _visualPalette.consoleText
                    labelFontSize: 12
                    labelFontWeight: Font.Normal
                    glyphSize: 16
                    contentSpacing: 4
                    onClicked: {
                        root.consoleMaximized = false
                        root.consoleExpanded = !root.consoleExpanded
                    }
                }
            }
            MouseArea {
                objectName: "customConsoleHeaderToggleArea"
                visible: root.cardMode
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: consoleHeaderRow.x + consoleCopyButton.x
                onDoubleClicked: {
                    root.consoleMaximized = false
                    root.consoleExpanded = !root.consoleExpanded
                }
            }
            Rectangle {
                objectName: "customConsoleDivider"
                visible: root.splitConsole && consoleHeader.outputHeight > 0 && consoleHeader.bottomLeftRadius === 0
                anchors.bottom: parent.bottom
                width: parent.width
                height: 1
                color: _visualPalette.consoleBorder
            }
        }

        Connections {
            target: root
            function onConsoleExpandedChanged() {
                Qt.callLater(consolePanel.scrollConsoleToBottom)
            }
        }

        // Structured console increment from the controller. Replaying these
        // deltas keeps this TextArea byte-identical to controller.consoleText
        // without ever transferring the full string per output batch.
        Connections {
            target: root.controller
            ignoreUnknownSignals: true
            function onConsoleDelta(reset, trimmedLines, appendedText) {
                consoleText.deltaSeen = true
                consoleText.applyConsoleDelta(reset, trimmedLines, appendedText)
            }
            function onConsoleTextChanged() {
                // Fallback full sync for notifications that were not paired
                // with a delta (selection switches, mock controllers).
                if (consoleText.deltaSeen) {
                    consoleText.deltaSeen = false
                    return
                }
                Qt.callLater(function() { consoleText.syncFullOutput() })
            }
        }

        DesktopScrollView {
            id: consoleScroll
            objectName: "customConsoleScroll"
            visible: height > 0
            opacity: root.consoleReveal
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: consoleHeader.bottom
            anchors.topMargin: Theme.space8
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.space12
            anchors.leftMargin: Theme.space12
            anchors.rightMargin: Theme.space12
            clip: true
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            ScrollBar.vertical.policy: ScrollBar.AsNeeded

            TextArea {
                id: consoleText
                objectName: "customConsoleText"
                width: consoleScroll.availableWidth
                // Incremental console rendering: the document is loaded once per
                // tool/controller and then grown through the structured
                // consoleDelta signal (append-only insert plus head trimming).
                // The full consoleText property is never re-bound, so a batch of
                // output costs O(delta) instead of an O(N) copy plus compare.
                property int renderedNewlineCount: 0
                // Set when a consoleDelta arrived for the current notification
                // round; lets the consoleTextChanged fallback distinguish a
                // delta-driven update (already applied) from a selection switch
                // or a plain property-driven controller (tests, mocks).
                property bool deltaSeen: false
                readonly property int consoleLineCount: renderedNewlineCount
                    + (text.length > 0 && !text.endsWith("\n") ? 1 : 0)
                function countNewlines(value) {
                    let count = 0
                    for (let i = value.indexOf("\n"); i >= 0; i = value.indexOf("\n", i + 1))
                        ++count
                    return count
                }
                function syncFullOutput() {
                    const full = root.controller.consoleText
                    text = full
                    renderedNewlineCount = countNewlines(full)
                    deltaSeen = false
                }
                function trimLeadingLines(count) {
                    if (count <= 0)
                        return
                    let cutPos = -1
                    let remaining = count
                    for (let i = 0; i < text.length && remaining > 0; ++i) {
                        if (text.charAt(i) === "\n") {
                            --remaining
                            cutPos = i + 1
                        }
                    }
                    if (remaining > 0) {
                        // Fewer lines than requested: bounded history already
                        // removed everything.
                        text = ""
                        renderedNewlineCount = 0
                    } else {
                        remove(0, cutPos)
                        renderedNewlineCount = Math.max(0, renderedNewlineCount - count)
                    }
                }
                function applyConsoleDelta(reset, trimmedLines, appendedText) {
                    if (reset) {
                        text = appendedText
                        renderedNewlineCount = countNewlines(appendedText)
                        return
                    }
                    // Append first, trim second: head removals commute with
                    // tail appends, and this round's evictions (counted in
                    // trimmedLines) happen while the lines are appended, so
                    // they can remove more lines than the old text held.
                    if (appendedText.length > 0) {
                        insert(length, appendedText)
                        renderedNewlineCount += countNewlines(appendedText)
                    }
                    trimLeadingLines(trimmedLines)
                }
                Component.onCompleted: syncFullOutput()
                textFormat: TextEdit.PlainText
                readOnly: true
                selectByMouse: true
                wrapMode: TextEdit.WrapAnywhere
                color: _visualPalette.consoleText
                selectionColor: _visualPalette.primary
                selectedTextColor: root.cardMode ? _visualPalette.primaryForeground : "white"
                font.family: "Cascadia Mono"
                font.pixelSize: Theme.fontCaption
                background: null
                AppTextEditMenu { target: consoleText }
                onTextChanged: Qt.callLater(consolePanel.scrollConsoleToBottom)
                onContentHeightChanged: Qt.callLater(consolePanel.scrollConsoleToBottom)
            }
        }

        Column {
            anchors.centerIn: consoleScroll
            spacing: Theme.space8
            visible: root.consoleExpanded && consoleText.text.length === 0 && consoleScroll.height > implicitHeight
            MaterialIcon {
                anchors.horizontalCenter: parent.horizontalCenter
                icon: "terminal"
                iconSize: 28
                color: _visualPalette.consoleMuted
                opacity: 0.65
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "暂无脚本输出"
                color: _visualPalette.consoleMuted
                font.pixelSize: Theme.fontSupporting
                font.weight: Font.Medium
            }
            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: root.splitConsole && consoleScroll.height > 96
                text: root.cardMode || !root.showHeaderRunButton ? "点击下方按钮运行脚本" : "点击右上角「运行脚本」或在参数框按 Enter 执行"
                color: _visualPalette.consoleMuted
                opacity: 0.78
                font.pixelSize: Theme.fontSmall
            }
        }
    }

}
