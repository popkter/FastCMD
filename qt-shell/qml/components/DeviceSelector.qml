import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

Column {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root
    objectName: "toolDeviceSelector"
    required property var controller
    // Projection routes explicit choices separately from discovery and refresh.
    property var selectionController: controller
    required property string toolId
    property bool requiredDevice: false
    property bool explicitTarget: false
    property bool compact: false
    property bool captionAction: false
    property bool iconOnly: false
    property bool showHoverTips: false
    property bool inlineMode: false
    property bool inlineExpanded: false
    property real uiScale: 1
    property real controlHeight: iconOnly ? LauncherStyle.decadeCardActionSize : compact ? Theme.captionActionHeight : 41
    property real labelFontSize: Theme.fontSupporting
    property bool outlined: false
    readonly property bool popupVisible: inlineMode ? inlineExpanded : devicePopup.visible
    // The in-app name tooltip also renders inside the main window overlay.
    readonly property bool toolTipVisible: deviceNameToolTip.visible
    readonly property bool overlayVisible: popupVisible || toolTipVisible
    property int stateRevision: 0
    readonly property var deviceState: {
        const revision = stateRevision
        return visible && controller
            ? controller.selectedAndroidDevice
            : ({ serial: "", available: false, label: "未连接设备" })
    }
    readonly property color statusColor: deviceState.pluginMissing || (!deviceState.available && !(deviceState.availableCount > 0) && deviceState.issueCount > 0) ? _visualPalette.consoleWarning : deviceState.available ? _visualPalette.success : _visualPalette.textSecondary
    property bool keyboardOpened: false
    spacing: 6
    Connections {
        target: root.controller
        function onStateChanged() { root.stateRevision += 1 }
    }
    onToolIdChanged: closeDeviceMenu()
    onVisibleChanged: { if (!visible) closeDeviceMenu() }
    onInlineModeChanged: closeDeviceMenu()

    function closeDeviceMenu() {
        inlineExpanded = false
        devicePopup.close()
    }

    function positionDeviceMenu() {
        const host = devicePopup.parent
        if (!host) return
        const bounds = selector.mapToItem(host, 0, 0, selector.width, selector.height)
        devicePopup.anchorWidth = bounds.width
        const desiredX = bounds.x
        devicePopup.x = Math.max(8, Math.min(desiredX, host.width - devicePopup.width - 8))
        const below = bounds.y + bounds.height + 6
        devicePopup.y = below + devicePopup.height <= host.height - 8
            ? below : Math.max(8, bounds.y - devicePopup.height - 6)
    }
    function openDeviceMenu(keyboard = false) {
        if (!root.enabled) return
        if (devicePopup.visible) {
            closeDeviceMenu()
            return
        }
        keyboardOpened = keyboard
        if (root.inlineMode && root.inlineExpanded) {
            closeDeviceMenu()
            return
        }
        if (!root.controller) return
        root.controller.refreshAndroidDevices()
        if (!root.visible) return
        if (root.inlineMode) {
            inlineExpanded = true
            return
        }
        positionDeviceMenu()
        if (keyboard)
            devicePopup.open()
        else
            devicePopup.openFromPointer()
        Qt.callLater(positionDeviceMenu)
    }

    Text {
        visible: !root.compact
        text: "目标设备" + (root.requiredDevice ? " *" : "")
        color: _visualPalette.textPrimary
        font.pixelSize: Theme.fontCaption
        font.weight: Font.DemiBold
    }
    Item {
        id: selector
        readonly property bool captionHighlight: root.captionAction && _visualPalette.glassMode
            && enabled && (selectorMouse.containsMouse || selectorMouse.pressed || root.popupVisible)
        width: parent.width
        height: root.controlHeight
        activeFocusOnTab: true
        Accessible.role: Accessible.ComboBox
        Accessible.name: "目标设备：" + root.deviceState.label
        Accessible.onPressAction: root.openDeviceMenu()
        Keys.onSpacePressed: root.openDeviceMenu(true)
        Keys.onReturnPressed: root.openDeviceMenu(true)
        Keys.onEnterPressed: root.openDeviceMenu(true)
        Keys.onDownPressed: root.openDeviceMenu(true)
        onWidthChanged: if (devicePopup.opened) root.positionDeviceMenu()
        PressFeedback {
            id: pressFeedback
            pressed: selectorMouse.pressed
        }
        HoverHandler {
            id: fallbackTipHover
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
        }
        AppToolTip {
            id: deviceNameToolTip
            objectName: "deviceNameToolTip"
            // The in-app overlay lowers the native video while the tip is shown.
            requested: root.visible && fallbackTipHover.hovered && root.compact && !root.popupVisible
                && !root.showHoverTips && !!root.deviceState.label
            delay: 600
            text: root.deviceState.label + (root.deviceState.statusText ? " · " + root.deviceState.statusText : "")
        }
        HoverTips {
            id: deviceTip
            objectName: "deviceSelectorHoverTip"
            cornerRadius: root.outlined ? Theme.radiusSmall * root.uiScale
                : root.iconOnly ? Theme.radiusSmall : root.compact ? Theme.radiusTiny : Theme.radiusSmall
            hovered: selectorMouse.containsMouse
            activationSource: selectorMouse
            controlScale: pressFeedback.scale
            available: root.showHoverTips && root.compact && !root.popupVisible
            text: "目标设备：" + root.deviceState.label
            background: Rectangle {
                anchors.fill: parent
                radius: root.outlined ? Theme.radiusSmall * root.uiScale
                    : root.iconOnly ? Theme.radiusSmall : root.compact ? Theme.radiusTiny : Theme.radiusSmall
                color: selector.captionHighlight ? "transparent"
                    : root.outlined ? (_visualPalette.glassMode ? "transparent" : selectorMouse.containsMouse
                    || root.popupVisible ? _visualPalette.surfaceContainer : _visualPalette.surfaceContainerLow)
                    : root.iconOnly ? (selectorMouse.containsMouse || root.popupVisible ? _visualPalette.primaryContainer : LauncherStyle.decadeCardActionFill) : root.compact
                    ? (selectorMouse.containsMouse || root.popupVisible ? _visualPalette.navigationHover : "transparent")
                    : selectorMouse.containsMouse || root.popupVisible ? _visualPalette.surfaceContainer : _visualPalette.surfaceContainerLow
                border.width: !_visualPalette.glassMode && root.popupVisible ? 1 : root.outlined ? 1 : root.iconOnly ? Theme.borderWidthThin : root.compact ? 0 : 1
                border.color: !_visualPalette.glassMode && root.popupVisible ? _visualPalette.primary : root.iconOnly ? LauncherStyle.decadeCardActionBorder : _visualPalette.outlineVariant
                GlassSurface {
                    anchors.fill: parent; cornerRadius: parent.radius; z: -0.5
                    visible: _visualPalette.glassMode && root.outlined
                    tintColor: _visualPalette.surfaceContainerLow
                }
                GlassListHighlight {
                    anchors.fill: parent
                    cornerRadius: parent.radius
                    selected: selector.captionHighlight
                    pressed: selectorMouse.pressed
                }
            }
            foreground: [
                RowLayout {
                    visible: !root.iconOnly
                    anchors.fill: parent
                    anchors.leftMargin: (root.compact ? 8 : 13) * root.uiScale
                    anchors.rightMargin: (root.compact ? 6 : 10) * root.uiScale
                    spacing: (root.compact ? 6 : 10) * root.uiScale
                    MaterialIcon {
                        objectName: "deviceSelectorStatusIcon"
                        icon: "smartphone"
                        iconSize: root.captionAction ? Theme.captionGlyphSize : (root.compact ? 16 : 19) * root.uiScale
                        color: root.statusColor
                    }
                    Text {
                        objectName: "deviceSelectorLabel"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: !root.compact ? root.deviceState.label
                            : root.deviceState.pluginMissing ? "安装 Android 插件"
                            : root.deviceState.available ? (root.deviceState.name || root.deviceState.label)
                            : root.deviceState.availableCount > 0 ? "选择设备"
                            : root.deviceState.issueCount > 0 ? (root.deviceState.issueSummary || "设备异常") : "未连接设备"
                        color: root.compact ? _visualPalette.chromeForeground : _visualPalette.textPrimary
                        font.pixelSize: root.labelFontSize * root.uiScale
                        elide: root.compact ? Text.ElideRight : Text.ElideMiddle
                    }
                    Text {
                        visible: !root.compact && root.deviceState.available
                        text: "已连接"
                        color: root.statusColor
                        font.pixelSize: Theme.fontSmall
                    }
                    MaterialIcon {
                        objectName: "deviceSelectorChevron"
                        icon: "expand_more"
                        rotation: root.popupVisible ? 180 : 0
                        Behavior on rotation {
                            enabled: !Theme.reducedMotion && !root.keyboardOpened
                            NumberAnimation { duration: Theme.motionFast; easing.type: Easing.OutCubic }
                        }
                        iconSize: root.captionAction ? Theme.captionGlyphSize : (root.compact ? 14 : 18) * root.uiScale
                        color: root.compact ? _visualPalette.chromeForeground : _visualPalette.textSecondary
                    }
                },
                Item {
                    objectName: "deviceSelectorPhoneIcon"
                    visible: root.iconOnly
                    anchors.centerIn: parent
                    width: 24; height: 24
                    Rectangle {
                        objectName: "deviceSelectorPhoneFrame"
                        anchors.centerIn: parent
                        width: 13; height: 21
                        radius: Theme.radiusTiny
                        color: "transparent"
                        border.width: 1.5
                        border.color: root.statusColor
                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 3
                            width: 2; height: 2; radius: width / 2
                            color: root.statusColor
                        }
                    }
                }
            ]
        }
        MouseArea {
            id: selectorMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            property bool wasOpenOnPress: false
            onPressed: wasOpenOnPress = root.popupVisible || devicePopup.dismissedThisEvent
            onClicked: {
                if (wasOpenOnPress) {
                    wasOpenOnPress = false
                    root.closeDeviceMenu()
                    return
                }
                root.openDeviceMenu()
            }
        }
    }
    Text {
        width: parent.width
        visible: !root.compact
            && (root.explicitTarget || (root.requiredDevice && !root.deviceState.available))
        text: root.explicitTarget
            ? "脚本已指定目标，界面选择仅作用于未指定目标的调用。"
            : root.deviceState.serial ? "原设备不可用，请重新连接或选择其他设备。"
            : "运行前请选择已连接的 Android 设备。"
        color: _visualPalette.textSecondary
        font.pixelSize: Theme.fontSmall
        wrapMode: Text.WordWrap
    }

    PickerPopup {
        id: devicePopup
        objectName: "toolDevicePopup"
        parent: root.Overlay.overlay || (root.Window.window ? root.Window.window.contentItem : null)
        property real anchorWidth: root.width
        readonly property real preferredWidth: root.iconOnly ? 220 : anchorWidth < 180 ? 196 : anchorWidth
        implicitWidth: Math.min(preferredWidth, parent ? Math.max(0, parent.width - 16) : preferredWidth)
        width: implicitWidth
        padding: 10
        onOpened: { root.positionDeviceMenu(); contentItem.keyboardIndex = -1; contentItem.forceActiveFocus() }
        onClosed: if (root.keyboardOpened) { selector.forceActiveFocus(); root.keyboardOpened = false }
        Connections {
            target: devicePopup.parent
            function onWidthChanged() { if (devicePopup.opened) root.positionDeviceMenu() }
            function onHeightChanged() { if (devicePopup.opened) root.positionDeviceMenu() }
        }
        surface.fillColor: _visualPalette.glassMode ? _visualPalette.popupSurface : _visualPalette.surfaceContainerLow
        surface.minimumOpacity: Theme.glassMaterial.tooltipOpacity === undefined
            ? 0.97 : Theme.glassMaterial.tooltipOpacity
        onHeightChanged: { if (opened) root.positionDeviceMenu() }
        contentItem: AndroidDevicePicker {
            controller: root.controller
            selectionController: root.selectionController
            deviceState: root.deviceState
            explicitTarget: root.compact && root.explicitTarget
            showHoverTips: false
            onDeviceSelected: root.closeDeviceMenu()
        }
    }
}
