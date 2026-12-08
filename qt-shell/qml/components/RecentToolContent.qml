import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Window
import "../theme"

// Incubated separately: creating a new form must not block cards already in flight.
Item {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: content
    required property var dialog
    property alias workspace: workspaceLoader
    readonly property bool decadeCard: dialog.customScriptMode && LauncherStyle.mechanical
    readonly property bool standardCard: dialog.customScriptMode && !content.decadeCard
    readonly property real cardActionSize: 28
    readonly property real standardCardPadding: Theme.space8
    readonly property string executorKind: dialog.selectedTool.executor ? dialog.selectedTool.executor.kind : ""
    readonly property string executorLabel: executorKind === "batch" || executorKind === "adb" ? "ADB"
        : executorKind === "powershell" ? "PowerShell" : executorKind === "python" ? "Python" : executorKind
    readonly property color executorColor: executorKind === "python" ? _visualPalette.tertiary
        : executorKind === "batch" || executorKind === "adb" ? _visualPalette.success : _visualPalette.runtimeBadgeText
    readonly property color executorBackground: executorKind === "python" ? _visualPalette.tertiaryContainer
        : executorKind === "batch" || executorKind === "adb" ? _visualPalette.successContainer : _visualPalette.runtimeBadge
    readonly property bool runSucceeded: dialog.toolController.statusText === "执行成功"
    readonly property bool runFailed: (dialog.toolController.statusText || "").indexOf("执行失败") === 0
    readonly property color statusColor: dialog.operationRunning ? _visualPalette.primary
        : runSucceeded ? _visualPalette.success : runFailed ? _visualPalette.errorColor : _visualPalette.success
    property real runningPulse: 1
    SequentialAnimation on runningPulse {
        running: content.standardCard && dialog.operationRunning && !Theme.reducedMotion
        loops: Animation.Infinite
        onStopped: content.runningPulse = 1
        NumberAnimation { to: 0.45; duration: 700; easing.type: Easing.InOutSine }
        NumberAnimation { to: 1; duration: 700; easing.type: Easing.InOutSine }
    }
    Shortcut {
        sequences: ["Return", "Enter"]
        enabled: content.standardCard && (dialog.selectedTool.parameters || []).length === 0
            && !dialog.operationRunning && !dialog.outgoing && !dialog.closing
            && (!dialog.activeFocusItem || !dialog.activeFocusItem.activeFocusOnTab)
        onActivated: if (customScriptLoader.item) customScriptLoader.item.runSelectedTool()
    }
    component CardRunButton: PrimaryButton {
        objectName: content.decadeCard ? "recentToolHeaderRunButton" : "recentToolRunButton"
        width: content.decadeCard ? LauncherStyle.decadeCardActionSize : 48
        height: content.decadeCard ? LauncherStyle.decadeCardActionSize : 32
        anchors.verticalCenter: parent.verticalCenter
        compact: true
        showHoverTips: !content.decadeCard && compact
        text: dialog.operationRunning ? "停止运行"
            : dialog.customScriptMode ? "运行脚本" : "运行工具"
        iconName: dialog.operationRunning ? "stop" : "play_arrow"
        glyphSize: dialog.customScriptMode ? 20 : 24
        tonal: true
        foregroundColor: content.decadeCard ? _visualPalette.primaryText : dialog.customScriptMode
            ? (dialog.operationRunning ? _visualPalette.errorColor : _visualPalette.success) : "white"
        border.width: content.decadeCard ? Theme.borderWidthThin : 0
        border.color: LauncherStyle.decadeCardActionBorder
        radius: content.decadeCard ? Theme.radiusSmall : Theme.radiusMedium
        color: content.decadeCard ? (hovered ? _visualPalette.primaryContainer : LauncherStyle.decadeCardActionFill) : dialog.customScriptMode
            ? (hovered ? _visualPalette.navigationHover : "transparent")
            : dialog.operationRunning
            ? (hovered ? Qt.darker(_visualPalette.errorColor, 1.1) : _visualPalette.errorColor)
            : (hovered ? _visualPalette.primaryHover : _visualPalette.primary)
        labelFontSize: dialog.customScriptMode ? LauncherStyle.decadeCardTextSize : Theme.fontSupporting
        labelFontWeight: Font.Normal
        Accessible.role: Accessible.Button
        Accessible.name: text
        Accessible.onPressAction: if (enabled) clicked()
        onClicked: dialog.runCustomScript()
    }

    Keys.onEscapePressed: function(event) {
        if (titleDevicePicker.inlineExpanded)
            titleDevicePicker.closeDeviceMenu()
        else
            event.accepted = false
    }
    MultiEffect {
        id: dialogShadow
        visible: !dialog.customScriptMode || (content.standardCard && !dialog.nativeCardFrame)
        anchors.fill: parent
        anchors.margins: dialog.customScriptMode ? Theme.space4 : Theme.space8
        source: contentRect
        shadowEnabled: visible
        shadowBlur: 0.7
        blurMax: 24
        shadowOpacity: _visualPalette.darkMode ? 0.72 : 0.42
        shadowColor: _visualPalette.dialogShadow
        shadowHorizontalOffset: 0
        shadowVerticalOffset: 6
    }

    Rectangle {
        id: contentRect
        objectName: "recentToolCardSurface"
        anchors.fill: parent
        anchors.margins: dialog.customScriptMode ? 0 : Theme.space8
        radius: content.standardCard && dialog.nativeCardFrame ? 0
            : content.decadeCard ? LauncherStyle.decadeCardRadius : dialog.customScriptMode ? Theme.radiusMedium : Theme.radiusLarge
        color: _visualPalette.glassMode ? "transparent" : content.decadeCard ? LauncherStyle.decadeCardSurface : dialog.customScriptMode ? _visualPalette.surfaceContainerLow
            : _visualPalette.darkMode ? _visualPalette.surfaceContainer : _visualPalette.surface
        border.width: content.standardCard && !dialog.nativeCardFrame && !_visualPalette.glassMode ? 1 : 0
        border.color: content.standardCard && dialog.operationRunning ? Qt.alpha(_visualPalette.primary, 0.58)
            : content.standardCard && dialog.active ? Qt.alpha(_visualPalette.primary, 0.38)
            : content.decadeCard ? _visualPalette.primary : _visualPalette.outlineVariant
        Behavior on border.color {
            enabled: content.standardCard
            ColorAnimation { duration: Theme.reducedMotion ? 0 : Theme.motionFast }
        }
        clip: true

        GlassSurface {
            anchors.fill: parent; cornerRadius: parent.radius
            variant: "surface"
            elevated: false
            tintColor: content.decadeCard ? LauncherStyle.decadeCardSurface : _visualPalette.surfaceContainerLow
            z: -0.5
        }

        DecadeCardArtwork {
            anchors.fill: parent
            visible: content.decadeCard
            iconName: dialog.selectedTool.presentation
                ? dialog.selectedTool.presentation.icon || "terminal" : "terminal"
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: contentRect.border.width
            spacing: 0

            // ── Title bar ─────────────────────────────────
            Rectangle {
                id: dialogTitleBar
                objectName: "recentToolTitleBar"
                Layout.fillWidth: true
                Layout.preferredHeight: content.standardCard ? 46
                    : content.decadeCard ? LauncherStyle.decadeCardHeaderHeight : 56
                color: "transparent"

                // Drag-to-move area (covers title bar, behind interactive elements)
                MouseArea {
                    objectName: "recentToolTitleDragArea"
                    anchors.left: parent.left
                    anchors.right: titleButtons.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    property point pressPosition: Qt.point(0, 0)
                    property bool systemDragging: false
                    onPressed: function(mouse) {
                        pressPosition = Qt.point(mouse.x, mouse.y)
                        systemDragging = false
                    }
                    onPositionChanged: function(mouse) {
                        if (pressed && !systemDragging
                                && Math.max(Math.abs(mouse.x - pressPosition.x),
                                            Math.abs(mouse.y - pressPosition.y)) >= Qt.styleHints.startDragDistance) {
                            systemDragging = true
                            dialog.startSystemMove()
                        }
                    }
                    onDoubleClicked: if (dialog.customScriptMode && LauncherStyle.mechanical)
                        dialog.queueTitleActivation()
                }

                Rectangle {
                    id: executorIcon
                    objectName: "recentToolAppIcon"
                    visible: content.standardCard
                    anchors.left: parent.left
                    anchors.leftMargin: content.standardCardPadding
                    anchors.verticalCenter: parent.verticalCenter
                    width: 28; height: 28
                    radius: Theme.radiusSmall
                    color: content.executorBackground
                    MaterialIcon {
                        anchors.centerIn: parent
                        icon: (dialog.selectedTool.presentation || {}).icon
                            || (content.executorKind === "batch" ? "smartphone" : "terminal")
                        iconSize: 20
                        color: content.executorColor
                    }
                    Rectangle {
                        objectName: "recentToolRunningDot"
                        visible: dialog.operationRunning
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        width: 8; height: 8; radius: 4
                        color: _visualPalette.primary
                        border.width: 1
                        border.color: _visualPalette.surfaceContainerLow
                    }
                }
                Column {
                    visible: content.standardCard
                    anchors.left: executorIcon.right
                    anchors.leftMargin: Theme.space8
                    anchors.right: titleButtons.left
                    anchors.rightMargin: Theme.space8
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2
                    Row {
                        width: parent.width
                        spacing: Theme.space4
                        Text {
                            objectName: content.standardCard ? "recentToolTitle" : "inactiveStandardTitle"
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.max(0, Math.min(implicitWidth, parent.width - (executorBadge.visible ? executorBadge.width + parent.spacing : 0)))
                            text: dialog.selectedTool.title || "运行脚本"
                            color: _visualPalette.textPrimary
                            font.pixelSize: 14
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }
                        Rectangle {
                            id: executorBadge
                            visible: content.executorLabel.length > 0
                            anchors.verticalCenter: parent.verticalCenter
                            width: executorLabelText.implicitWidth + 12
                            height: 18
                            radius: height / 2
                            color: content.executorBackground
                            Text {
                                id: executorLabelText
                                anchors.centerIn: parent
                                text: content.executorLabel
                                font.pixelSize: Theme.fontSmall
                                color: content.executorColor
                            }
                        }
                    }
                    Text {
                        width: parent.width
                        visible: text.length > 0
                        text: (dialog.selectedTool.description || "").trim()
                        font.pixelSize: Theme.fontCaption
                        color: _visualPalette.textSecondary
                        elide: Text.ElideRight
                    }
                }
                Rectangle {
                    visible: content.standardCard
                    anchors.bottom: parent.bottom
                    width: parent.width; height: 1
                    color: _visualPalette.outlineVariant
                }

                // Title text
                Text {
                    objectName: content.standardCard ? "inactiveRecentToolTitle" : "recentToolTitle"
                    visible: !content.standardCard
                    anchors.left: parent.left
                    anchors.leftMargin: content.decadeCard ? LauncherStyle.decadeCardPadding : Theme.space20
                    anchors.right: titleButtons.left
                    anchors.rightMargin: Theme.space12
                    anchors.verticalCenter: parent.verticalCenter
                    text: content.decadeCard || content.standardCard ? dialog.selectedTool.title || "运行脚本"
                        : dialog.selectedTool.title || "运行工具"
                    color: dialog.customScriptMode ? _visualPalette.chromeForeground : _visualPalette.textPrimary
                    font.pixelSize: content.decadeCard ? LauncherStyle.decadeCardTitleSize : Theme.fontSectionTitle
                    font.weight: content.decadeCard ? Font.DemiBold : dialog.customScriptMode ? Font.Medium : Font.Bold
                    elide: Text.ElideRight
                }

                // Buttons row (right-aligned)
                Row {
                    id: titleButtons
                    anchors.right: parent.right
                    anchors.rightMargin: content.standardCard ? content.standardCardPadding
                        : content.decadeCard ? LauncherStyle.decadeCardPadding : 0
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    spacing: content.decadeCard ? Theme.space8 : Theme.space4

                    // ── Custom command run button ─────────
                    CardRunButton {
                        objectName: dialog.customScriptMode ? "inactiveToolRunButton" : "recentToolRunButton"
                        visible: !dialog.customScriptMode && !dialog.presetMode
                    }

                    DeviceSelector {
                        id: titleDevicePicker
                        parent: content.standardCard ? standardActions : titleButtons
                        anchors.right: content.standardCard ? parent.right : undefined
                        objectName: "recentToolDeviceSelector"
                        visible: dialog.customScriptMode && !!dialog.deviceController
                        width: content.standardCard ? standardActions.width
                            : content.decadeCard ? LauncherStyle.decadeCardActionSize : 160
                        uiScale: 1
                        controlHeight: content.standardCard ? 32
                            : iconOnly ? LauncherStyle.decadeCardActionSize : compact ? Theme.captionActionHeight : 41
                        outlined: content.standardCard
                        labelFontSize: content.standardCard ? 12 : Theme.fontSupporting
                        anchors.verticalCenter: parent.verticalCenter
                        compact: true
                        iconOnly: content.decadeCard
                        showHoverTips: false
                        inlineMode: content.decadeCard
                        controller: dialog.deviceController
                        toolId: dialog.toolId
                        requiredDevice: !!dialog.selectedTool.requires_android_device
                        explicitTarget: !!dialog.selectedTool.android_explicit_target
                    }

                    PrimaryButton {
                        visible: dialog.recordingPreset
                        width: 132
                        height: 36
                        anchors.verticalCenter: parent.verticalCenter
                        text: (dialog.presetUtilities && dialog.presetUtilities.exporting)
                              ? "正在导出"
                              : (dialog.operationRunning ? "结束录制" : "开始录制")
                        iconName: (dialog.presetUtilities && dialog.presetUtilities.exporting)
                                  ? "hourglass_top"
                                  : (dialog.operationRunning ? "stop" : "play_arrow")
                        successStyle: dialog.operationRunning
                        enabled: !(dialog.presetUtilities && dialog.presetUtilities.exporting)
                        onClicked: dialog.toggleRecording()
                    }

                    ToolButton {
                        id: pinButton
                        objectName: "recentToolPinButton"
                        width: content.standardCard ? content.cardActionSize : content.decadeCard ? LauncherStyle.decadeCardActionSize : 32
                        height: width
                        anchors.verticalCenter: parent.verticalCenter
                        checkable: true
                        checked: dialog.pinned
                        text: checked ? "取消置顶" : "置顶卡片"
                        Accessible.name: text
                        onClicked: dialog.pinned = checked
                        PointHandler { id: pinPointer }
                        PressFeedback {
                            id: pinPressFeedback
                            pressed: pinPointer.active && pinButton.pressed
                        }
                        contentItem: Item {}
                        background: HoverTips {
                            cornerRadius: content.standardCard ? Theme.radiusSmall
                                : content.decadeCard ? Theme.radiusSmall : Theme.radiusTiny
                            hovered: pinButton.hovered
                            available: !content.decadeCard
                            activationSource: pinButton
                            controlScale: pinPressFeedback.scale
                            text: pinButton.text
                            background: Rectangle {
                                anchors.fill: parent
                                radius: content.standardCard ? Theme.radiusSmall
                                    : content.decadeCard ? Theme.radiusSmall : Theme.radiusTiny
                                color: _visualPalette.glassMode ? "transparent"
                                    : pinButton.checked || pinButton.hovered ? _visualPalette.primaryContainer
                                    : content.decadeCard ? LauncherStyle.decadeCardActionFill : "transparent"
                                border.width: !_visualPalette.glassMode && (content.decadeCard || pinButton.checked)
                                    ? Theme.borderWidthThin : 0
                                border.color: pinButton.checked ? _visualPalette.primary : LauncherStyle.decadeCardActionBorder
                                GlassListHighlight {
                                    anchors.fill: parent
                                    cornerRadius: parent.radius
                                    selected: pinButton.checked
                                    hovered: pinButton.hovered || pinButton.visualFocus
                                    pressed: pinButton.down
                                    focused: pinButton.visualFocus
                                    contentColor: pinButton.checked ? _visualPalette.primaryText : _visualPalette.textPrimary
                                }
                            }
                            foreground: MaterialIcon {
                                anchors.fill: parent
                                icon: "push_pin"
                                iconSize: content.standardCard ? 16 : 18
                                color: pinButton.checked ? _visualPalette.primaryText : _visualPalette.textPrimary
                            }
                        }
                    }

                    // Minimize
                    Rectangle {
                        objectName: "recentToolMinimizeButton"
                        visible: !dialog.customScriptMode
                        width: 42; height: parent.height
                        color: minimizeArea.containsMouse && minimizeTip.reveal === 0 ? _visualPalette.surfaceContainerHigh : "transparent"
                        MouseArea {
                            id: minimizeArea; anchors.fill: parent; hoverEnabled: true; onClicked: dialog.showMinimized()
                        }
                        HoverTips {
                            id: minimizeTip
                            hovered: minimizeArea.containsMouse
                            activationSource: minimizeArea
                            text: "最小化"
                            background: Item {}
                            foreground: MaterialIcon {
                                anchors.fill: parent; icon: "remove"; iconSize: 18; color: _visualPalette.textPrimary
                            }
                        }
                    }

                    // Close
                    Rectangle {
                        objectName: "recentToolCloseButton"
                        width: content.standardCard ? content.cardActionSize : content.decadeCard ? LauncherStyle.decadeCardActionSize : 42
                        height: content.standardCard ? content.cardActionSize
                            : content.decadeCard ? LauncherStyle.decadeCardActionSize : parent.height
                        anchors.verticalCenter: parent.verticalCenter
                        radius: content.standardCard ? Theme.radiusSmall
                            : content.decadeCard ? Theme.radiusSmall : 0
                        topRightRadius: content.standardCard || content.decadeCard ? radius : contentRect.radius
                        border.width: content.decadeCard ? Theme.borderWidthThin : 0
                        border.color: LauncherStyle.decadeCardActionBorder
                        color: content.decadeCard ? (closeArea.containsMouse ? _visualPalette.primaryContainer : LauncherStyle.decadeCardActionFill)
                            : closeArea.containsMouse && closeTip.reveal === 0 ? _visualPalette.captionCloseHover : "transparent"
                        MouseArea {
                            id: closeArea; anchors.fill: parent; hoverEnabled: true
                            onClicked: dialog.closeCardAnimated()
                        }
                        HoverTips {
                            id: closeTip
                            cornerRadius: parent.radius
                            pillColor: _visualPalette.captionCloseHover
                            textColor: "white"
                            hovered: closeArea.containsMouse
                            activationSource: closeArea
                            available: !content.decadeCard
                            text: "关闭卡片"
                            background: Item {}
                            foreground: MaterialIcon {
                                anchors.fill: parent
                                icon: "close"
                                iconSize: content.standardCard ? 16 : 18
                                color: closeArea.containsMouse || closeTip.reveal > 0 ? "white" : _visualPalette.textPrimary
                            }
                        }
                        activeFocusOnTab: true
                        Accessible.role: Accessible.Button
                        Accessible.name: "关闭卡片"
                        Accessible.onPressAction: dialog.closeCardAnimated()
                        Keys.onReturnPressed: dialog.closeCardAnimated()
                        Keys.onSpacePressed: dialog.closeCardAnimated()
                    }
                }
            }

            Item {
                objectName: "recentToolActionRow"
                visible: content.standardCard && !!dialog.deviceController
                    && (!!dialog.selectedTool.uses_android_device || !!dialog.selectedTool.requires_android_device)
                Layout.fillWidth: true
                Layout.preferredHeight: visible ? 32 + Theme.space8 : 0
                Item {
                    id: standardActions
                    anchors.fill: parent
                    anchors.leftMargin: content.standardCardPadding
                    anchors.rightMargin: content.standardCardPadding
                    anchors.topMargin: Theme.space8
                }
            }

            Item {
                id: inlineDeviceSection
                objectName: "decadeInlineDeviceSection"
                Layout.fillWidth: true
                Layout.preferredHeight: (inlineDevicePanel.height + Theme.space12) * reveal
                Layout.minimumHeight: 0
                property real reveal: content.decadeCard && titleDevicePicker.inlineExpanded ? 1 : 0
                visible: reveal > 0
                enabled: titleDevicePicker.inlineExpanded
                clip: true
                Behavior on reveal {
                    NumberAnimation { duration: Theme.motionStandard; easing.type: Easing.InOutCubic }
                }
                Rectangle {
                    id: inlineDevicePanel
                    x: LauncherStyle.decadeCardPadding
                    width: parent.width - x * 2
                    height: inlineDeviceChoices.implicitHeight + Theme.space16
                    color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainerLow
                    GlassSurface { anchors.fill: parent; cornerRadius: parent.radius; tintColor: _visualPalette.surfaceContainerLow; z: -0.5 }
                    border.color: _visualPalette.outlineVariant
                    radius: Theme.radiusSmall
                    AndroidDevicePicker {
                        id: inlineDeviceChoices
                        objectName: "decadeInlineDeviceChoices"
                        x: Theme.space8; y: Theme.space8
                        width: parent.width - x * 2
                        controller: dialog.deviceController
                        deviceState: titleDevicePicker.deviceState
                        explicitTarget: titleDevicePicker.explicitTarget
                        showHoverTips: false
                        maximumListHeight: Math.max(52, Math.min(208, contentRect.height * .3))
                        onDeviceSelected: titleDevicePicker.closeDeviceMenu()
                    }
                }
            }

            Item {
                visible: content.decadeCard
                Layout.fillWidth: true
                Layout.preferredHeight: visible ? LauncherStyle.decadeCounterHeight + Theme.space12 : 0
                DecadeUsageCounter {
                    x: LauncherStyle.decadeCardPadding
                    width: parent.width - LauncherStyle.decadeCardPadding * 2
                    height: LauncherStyle.decadeCounterHeight
                    count: dialog.toolController && dialog.toolController.usageCount !== undefined
                        ? dialog.toolController.usageCount : 0
                }
            }

            Loader {
                id: customScriptLoader
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.margins: 0
                active: dialog.customScriptMode
                visible: active
                sourceComponent: CustomToolDetailPanel {
                    controller: dialog.toolController
                    androidBackend: dialog.deviceController
                    parentWindow: dialog
                    parameterValues: dialog.parameterValues
                    displayedTool: dialog.selectedTool
                    allowManagement: false
                    actionsInTitleBar: true
                    deviceInTitleBar: true
                    externalRun: true
                    submitParametersOnEnter: true
                    compactLayout: true
                    splitConsole: content.standardCard
                    cardMode: content.standardCard
                    decadeCardLayout: content.decadeCard
                    panelPadding: content.decadeCard ? LauncherStyle.decadeCardPadding : content.standardCardPadding
                    sharedCardBackground: true
                    showHeading: false
                    minimumFormReservedHeight: 0
                    onRunRequested: dialog.runCustomScript()
                }
            }

            // ── Body ──────────────────────────────────────
            Item {
                id: dialogBody
                visible: !dialog.customScriptMode
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.topMargin: 16
                Layout.bottomMargin: 16

                ColumnLayout {
                    id: bodyContent
                    anchors.fill: parent
                    anchors.bottomMargin: consolePanel.visible ? consolePanel.height : 0
                    spacing: Theme.space12

                    Text {
                        Layout.fillWidth: true
                        visible: text.length > 0
                        text: dialog.selectedTool.description || ""
                        color: _visualPalette.textSecondary
                        Layout.leftMargin: 20
                        Layout.rightMargin: 20
                        font.pixelSize: Theme.fontBody
                        wrapMode: Text.WordWrap
                    }

                    Loader {
                        id: workspaceLoader
                        active: !dialog.customScriptMode
                        readonly property real parameterContentHeight:
                                item && item.parameterContentHeight !== undefined
                            ? item.parameterContentHeight : 0
                        readonly property bool hasParameters:
                                item && item.hasParameters !== undefined
                            ? item.hasParameters : false
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.leftMargin: 20
                        Layout.rightMargin: 20
                        sourceComponent: dialog.selectedTool.workspace === "preset"
                            ? presetWorkspace : commandWorkspace
                    }
                }


                // ── Console ───────────────────────────
                ConsolePanel {
                    id: consolePanel
                    readonly property real workspaceTop: bodyContent.y + workspaceLoader.y
                    readonly property real parameterContentBottom:
                        workspaceTop + workspaceLoader.parameterContentHeight
                    readonly property real fixedExpandedHeight: Math.max(
                        minimumExpandedHeight,
                        dialogBody.height - workspaceTop - dialog.bodySpacing)
                    readonly property real parameterLimitedHeight: Math.max(
                        minimumExpandedHeight,
                        dialogBody.height - parameterContentBottom - dialog.bodySpacing)
                    visible: !dialog.presetMode
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: visible ? Math.min(implicitHeight, parent.height) : 0
                    minimumVisibleLineCount: 5
                    preferredExpandedHeight: Math.max(
                        minimumExpandedHeight,
                        Math.min(dialog.consolePreferredHeight,
                                 fixedExpandedHeight,
                                 parameterLimitedHeight))
                    maximumExpandedHeight: fixedExpandedHeight
                    resizable: false
                    controller: dialog.toolController
                }
            }

            Rectangle {
                objectName: "standardCardFooter"
                visible: content.standardCard
                Layout.fillWidth: true
                Layout.preferredHeight: visible ? 42 : 0
                color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainer
                Rectangle {
                    width: parent.width; height: 1
                    color: _visualPalette.outlineVariant
                }
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: content.standardCardPadding
                    anchors.rightMargin: content.standardCardPadding
                    spacing: Theme.space8
                    Rectangle {
                        Layout.preferredWidth: 8; Layout.preferredHeight: 8
                        radius: 4
                        color: content.statusColor
                        opacity: dialog.operationRunning ? (Theme.reducedMotion ? 1 : content.runningPulse) : 1
                    }
                    Text {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: dialog.operationRunning ? "正在执行脚本…" : content.runSucceeded ? "执行成功"
                            : content.runFailed ? "执行失败" : dialog.pinned ? "就绪 · 已置顶" : "就绪 · 按 Enter 运行"
                        color: _visualPalette.textSecondary
                        font.pixelSize: Theme.fontCaption
                        elide: Text.ElideRight
                    }
                    PrimaryButton {
                        objectName: content.standardCard ? "recentToolRunButton" : "inactiveStandardRunButton"
                        Layout.preferredWidth: Math.max(96, implicitWidth)
                        Layout.preferredHeight: 30
                        horizontalPadding: Theme.space12
                        radius: Theme.radiusSmall
                        labelFontSize: Theme.fontCaption
                        glyphSize: 16
                        dangerStyle: dialog.operationRunning
                        tonal: false
                        iconName: dialog.operationRunning ? "stop" : "play_arrow"
                        text: dialog.operationRunning ? "停止运行" : content.runSucceeded || content.runFailed ? "再次运行" : "运行脚本"
                        enabled: !!dialog.selectedTool.id && !dialog.outgoing && !dialog.closing && !!customScriptLoader.item
                        Accessible.role: Accessible.Button
                        Accessible.name: text
                        Accessible.onPressAction: if (enabled) clicked()
                        activeFocusOnTab: true
                        Keys.onReturnPressed: if (enabled) clicked()
                        Keys.onEnterPressed: if (enabled) clicked()
                        Keys.onSpacePressed: if (enabled) clicked()
                        onClicked: customScriptLoader.item.runSelectedTool()
                    }
                }
            }

            Item {
                id: cardActionFooter
                objectName: "recentToolActionFooter"
                visible: content.decadeCard
                Layout.fillWidth: true
                Layout.preferredHeight: visible
                    ? footerRunButton.height + Theme.space8 + LauncherStyle.decadeCardPadding : 0
                MechanicalRunButton {
                    id: footerRunButton
                    objectName: content.decadeCard ? "recentToolRunButton" : "mechanicalFooterRunButton"
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.leftMargin: LauncherStyle.decadeCardPadding
                    anchors.rightMargin: LauncherStyle.decadeCardPadding
                    anchors.topMargin: Theme.space8
                    uiScale: dialog.cardUiScale
                    running: dialog.operationRunning
                    statusText: dialog.toolController.statusText
                    enabled: !!dialog.selectedTool.id && !dialog.outgoing && !dialog.closing
                    onClicked: dialog.runCustomScript()
                }
            }
        }
        // One continuous frame above the artwork and every content section.
        Rectangle {
            objectName: "recentToolCardOutline"
            visible: content.decadeCard
            anchors.fill: parent
            z: 10
            color: "transparent"
            radius: contentRect.radius
            border.width: LauncherStyle.decadeCardBorderWidth
            border.color: _visualPalette.primary
        }
    }

    Component {
        id: commandWorkspace
        CommandWorkspace {
            controller: dialog.toolController
            androidController: dialog.deviceController
            parentWindow: dialog
            parameterValues: dialog.parameterValues
            scrcpySelected: dialog.selectedTool.workspace === "scrcpy"
            overlaysVisible: false
        }
    }

    Component {
        id: presetWorkspace
        PresetWorkspace {
            toolController: dialog.toolController
            utilities: dialog.presetUtilities
            androidBackend: dialog.deviceController
            compact: true
        }
    }
}
