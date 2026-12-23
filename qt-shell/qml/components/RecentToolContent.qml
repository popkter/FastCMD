pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Window
import "../theme"

// Standard custom-script card body rendered inside RecentToolDialog.
Item {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: content
    required property var dialog
    readonly property real cardActionSize: 28
    readonly property real standardCardPadding: 14
    // Popup helpers consumed by RecentToolDialog's Esc dismissal shortcut.
    readonly property bool hasOpenPopup: titleDevicePicker.popupVisible
    function closeOpenPopups() { titleDevicePicker.closeDeviceMenu() }
    readonly property string executorKind: dialog.selectedTool.executor ? dialog.selectedTool.executor.kind : ""
    readonly property string executorLabel: executorKind === "batch" || executorKind === "adb" ? "ADB"
        : executorKind === "powershell" ? "PowerShell" : executorKind === "python" ? "Python" : executorKind
    readonly property color executorColor: executorKind === "python" ? _visualPalette.tertiary
        : executorKind === "batch" || executorKind === "adb" ? _visualPalette.success : _visualPalette.runtimeBadgeText
    readonly property color executorBackground: executorKind === "python" ? _visualPalette.tertiaryContainer
        : executorKind === "batch" || executorKind === "adb" ? _visualPalette.successContainer : _visualPalette.runtimeBadge
    readonly property bool runSucceeded: dialog.toolController.statusText === "执行成功"
    readonly property bool runFailed: (dialog.toolController.statusText || "").indexOf("执行失败") === 0
    readonly property color statusColor: dialog.toolController.running ? _visualPalette.primary
        : runSucceeded ? _visualPalette.success : runFailed ? _visualPalette.errorColor : _visualPalette.success
    property real runningPulse: 1
    SequentialAnimation on runningPulse {
        running: content.visible && dialog.toolController.running && !Theme.reducedMotion
        loops: Animation.Infinite
        onStopped: content.runningPulse = 1
        NumberAnimation { to: 0.45; duration: 700; easing.type: Easing.InOutSine }
        NumberAnimation { to: 1; duration: 700; easing.type: Easing.InOutSine }
    }
    Shortcut {
        sequences: ["Return", "Enter"]
        enabled: content.visible && (dialog.selectedTool.parameters || []).length === 0
            && !dialog.toolController.running && !dialog.closing
            && (!dialog.activeFocusItem || !dialog.activeFocusItem.activeFocusOnTab)
        onActivated: if (customScriptLoader.item) customScriptLoader.item.runSelectedTool()
    }

    MultiEffect {
        id: dialogShadow
        visible: !dialog.nativeCardFrame
        anchors.fill: parent
        anchors.margins: Theme.space4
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
        anchors.margins: 0
        radius: dialog.nativeCardFrame ? 0 : Theme.radiusMedium
        color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainerLow
        border.width: !dialog.nativeCardFrame && !_visualPalette.glassMode ? 1 : 0
        border.color: dialog.toolController.running ? Qt.alpha(_visualPalette.primary, 0.58)
            : dialog.active ? Qt.alpha(_visualPalette.primary, 0.38) : _visualPalette.outlineVariant
        Behavior on border.color {
            ColorAnimation { duration: Theme.reducedMotion ? 0 : Theme.motionFast }
        }
        clip: true

        GlassSurface {
            anchors.fill: parent; cornerRadius: parent.radius
            variant: "surface"
            elevated: false
            tintColor: _visualPalette.surfaceContainerLow
            z: -0.5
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
                Layout.preferredHeight: 50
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
                }

                Rectangle {
                    id: executorIcon
                    objectName: "recentToolAppIcon"
                    anchors.left: parent.left
                    anchors.leftMargin: content.standardCardPadding
                    anchors.verticalCenter: parent.verticalCenter
                    width: 32; height: 32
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
                        visible: dialog.toolController.running
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        width: 8; height: 8; radius: 4
                        color: _visualPalette.primary
                        border.width: 1
                        border.color: _visualPalette.surfaceContainerLow
                    }
                    // Subtle hover tooltip keeps executor type discoverable
                    // without a permanent badge in the clean single-row title.
                    HoverHandler { id: executorTipHover }
                    AppToolTip {
                        requested: executorTipHover.hovered && content.executorLabel.length > 0
                        delay: Theme.tooltipDelay
                        text: content.executorLabel
                    }
                }
                Text {
                    objectName: "recentToolTitle"
                    anchors.left: executorIcon.right
                    anchors.leftMargin: 10
                    anchors.right: titleButtons.left
                    anchors.rightMargin: Theme.space8
                    anchors.verticalCenter: parent.verticalCenter
                    text: dialog.selectedTool.title || "运行脚本"
                    color: _visualPalette.textPrimary
                    font.pixelSize: 15
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }
                Rectangle {
                    anchors.bottom: parent.bottom
                    width: parent.width; height: 1
                    color: _visualPalette.outlineVariant
                }

                // Buttons row (right-aligned)
                Row {
                    id: titleButtons
                    anchors.right: parent.right
                    anchors.rightMargin: content.standardCardPadding
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    spacing: Theme.space4

                    ToolButton {
                        id: pinButton
                        objectName: "recentToolPinButton"
                        width: content.cardActionSize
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
                            cornerRadius: Theme.radiusSmall
                            hovered: pinButton.hovered
                            available: true
                            activationSource: pinButton
                            controlScale: pinPressFeedback.scale
                            text: pinButton.text
                            background: Rectangle {
                                anchors.fill: parent
                                radius: Theme.radiusSmall
                                color: pinButton.checked || pinButton.hovered ? _visualPalette.primaryContainer : "transparent"
                            }
                            foreground: MaterialIcon {
                                anchors.fill: parent
                                icon: "push_pin"
                                iconSize: 16
                                color: pinButton.checked ? _visualPalette.primaryText : _visualPalette.textPrimary
                            }
                        }
                    }

                    // Close
                    Rectangle {
                        objectName: "recentToolCloseButton"
                        width: content.cardActionSize
                        height: content.cardActionSize
                        anchors.verticalCenter: parent.verticalCenter
                        radius: Theme.radiusSmall
                        topRightRadius: contentRect.radius
                        color: closeArea.containsMouse && closeTip.reveal === 0 ? _visualPalette.captionCloseHover : "transparent"
                        MouseArea {
                            id: closeArea; anchors.fill: parent; hoverEnabled: true
                            onClicked: dialog.dismissCard()
                        }
                        HoverTips {
                            id: closeTip
                            cornerRadius: parent.radius
                            pillColor: _visualPalette.captionCloseHover
                            textColor: "white"
                            hovered: closeArea.containsMouse
                            activationSource: closeArea
                            available: true
                            text: "关闭卡片"
                            background: Item {}
                            foreground: MaterialIcon {
                                anchors.fill: parent
                                icon: "close"
                                iconSize: 16
                                color: closeArea.containsMouse || closeTip.reveal > 0 ? "white" : _visualPalette.textPrimary
                            }
                        }
                        activeFocusOnTab: true
                        Accessible.role: Accessible.Button
                        Accessible.name: "关闭卡片"
                        Accessible.onPressAction: dialog.dismissCard()
                        Keys.onReturnPressed: dialog.dismissCard()
                        Keys.onSpacePressed: dialog.dismissCard()
                    }
                }
            }

            // ── Description strip ───────────────────────────
            Rectangle {
                id: descriptionStrip
                objectName: "recentToolDescriptionStrip"
                readonly property string descriptionText: (dialog.selectedTool.description || "").trim()
                visible: descriptionText.length > 0
                Layout.fillWidth: true
                Layout.preferredHeight: visible ? descriptionLabel.implicitHeight + Theme.space16 : 0
                color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainer
                Text {
                    id: descriptionLabel
                    objectName: "recentToolDescription"
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: content.standardCardPadding
                    anchors.rightMargin: content.standardCardPadding
                    text: descriptionStrip.descriptionText
                    color: _visualPalette.textSecondary
                    font.pixelSize: Theme.fontCaption
                    lineHeight: 1.4
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }
                Rectangle {
                    anchors.bottom: parent.bottom
                    width: parent.width
                    height: 1
                    color: _visualPalette.outlineVariant
                }
            }

            Item {
                objectName: "recentToolActionRow"
                visible: !!dialog.deviceController
                    && (!!dialog.selectedTool.uses_android_device || !!dialog.selectedTool.requires_android_device)
                Layout.fillWidth: true
                Layout.preferredHeight: visible ? 32 + Theme.space12 : 0
                Item {
                    id: standardActions
                    anchors.fill: parent
                    anchors.leftMargin: content.standardCardPadding
                    anchors.rightMargin: content.standardCardPadding
                    anchors.topMargin: Theme.space12
                    DeviceSelector {
                        id: titleDevicePicker
                        objectName: "recentToolDeviceSelector"
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        uiScale: 1
                        controlHeight: 32
                        outlined: true
                        labelFontSize: 12
                        compact: true
                        showHoverTips: false
                        controller: dialog.deviceController
                        toolId: dialog.toolId
                        requiredDevice: !!dialog.selectedTool.requires_android_device
                        explicitTarget: !!dialog.selectedTool.android_explicit_target
                    }
                }
            }

            Loader {
                id: customScriptLoader
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.margins: 0
                active: true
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
                    splitConsole: true
                    cardMode: true
                    panelPadding: content.standardCardPadding
                    sharedCardBackground: true
                    showHeading: false
                    minimumFormReservedHeight: 0
                    onRunRequested: dialog.runCustomScript()
                }
            }

            // ── Footer ─────────────────────────────────────
            Rectangle {
                objectName: "standardCardFooter"
                Layout.fillWidth: true
                Layout.preferredHeight: 44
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
                        opacity: dialog.toolController.running ? (Theme.reducedMotion ? 1 : content.runningPulse) : 1
                    }
                    Text {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: dialog.toolController.running ? "正在执行脚本…" : content.runSucceeded ? "执行成功"
                            : content.runFailed ? "执行失败" : dialog.pinned ? "就绪 · 已置顶" : "就绪 · 按 Enter 运行"
                        color: _visualPalette.textSecondary
                        font.pixelSize: Theme.fontCaption
                        elide: Text.ElideRight
                    }
                    PrimaryButton {
                        objectName: "recentToolRunButton"
                        Layout.preferredWidth: Math.max(96, implicitWidth)
                        Layout.preferredHeight: 30
                        horizontalPadding: Theme.space12
                        radius: Theme.radiusSmall
                        labelFontSize: Theme.fontCaption
                        glyphSize: 16
                        dangerStyle: dialog.toolController.running
                        tonal: false
                        iconName: dialog.toolController.running ? "stop" : "play_arrow"
                        text: dialog.toolController.running ? "停止运行" : content.runSucceeded || content.runFailed ? "再次运行" : "运行脚本"
                        enabled: !!dialog.selectedTool.id && !dialog.closing && !!customScriptLoader.item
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
        }
    }
}
