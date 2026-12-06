import QtQuick
import QtQuick.Controls
import QtQuick.Window
import "../theme"

Item {
    id: root
    readonly property var _visualPalette: Theme.paletteFor(this)
    property string text: ""
    property bool hovered: false
    property bool available: true
    property Item activationSource: null
    property int maximumWidth: 360
    property int expansionDirection: Qt.Horizontal
    property real cornerRadius: Theme.radiusSmall
    property color pillColor: "transparent"
    readonly property bool hasCustomPillColor: pillColor.a > 0
    property color textColor: _visualPalette.textPrimary
    property alias background: surface.data
    property alias foreground: controlContent.data
    readonly property bool sideways: expansionDirection === Qt.Horizontal
    readonly property bool opened: reveal === 1
    readonly property bool canShow: hovered && available && visible && enabled
        && text.length > 0 && !dismissed
    property bool dismissed: false
    property real reveal: 0

    anchors.fill: parent

    readonly property var hostWindow: root.Window.window
    readonly property Item hostLayer: Overlay.overlay || (hostWindow ? hostWindow.contentItem : null)
    readonly property Item pageBackgroundSource: _visualPalette.glassMode && hostWindow
        && hostWindow.popupBackgroundSource !== undefined ? hostWindow.popupBackgroundSource : null
    readonly property Item glassBackgroundSource: pageBackgroundSource
        && isDescendantOf(root, pageBackgroundSource)
        && !isDescendantOf(hostLayer, pageBackgroundSource)
        ? pageBackgroundSource : null
    readonly property bool hasOpticalBackdrop: glassBackgroundSource !== null
    readonly property color resolvedGlassTintColor: hasCustomPillColor ? pillColor : _visualPalette.popupSurface
    readonly property real glassOpacityFloor: hasOpticalBackdrop
        ? (hasCustomPillColor
            ? glassMaterialNumber(_visualPalette.darkMode ? "hoverTipTintedDarkOpacity" : "hoverTipTintedLightOpacity",
                _visualPalette.darkMode ? 0.72 : 0.68)
            : glassMaterialNumber(_visualPalette.darkMode ? "hoverTipDarkOpacity" : "hoverTipLightOpacity",
                _visualPalette.darkMode ? 0.60 : 0.54))
        : glassMaterialNumber(_visualPalette.darkMode ? "hoverTipFallbackDarkOpacity" : "hoverTipFallbackLightOpacity",
            _visualPalette.darkMode ? 0.88 : 0.84)
    readonly property real edgeMargin: 8
    readonly property real gap: 6
    readonly property rect controlBounds: {
        if (!hostLayer)
            return Qt.rect(0, 0, width, height)
        // Track ancestor geometry and scale as well as the control itself.
        let item = root
        while (item && item !== hostLayer) {
            item.x
            item.y
            item.width
            item.height
            item.scale
            item.rotation
            item = item.parent
        }
        return root.mapToItem(hostLayer, 0, 0, root.width, root.height)
    }

    readonly property real hostWidth: hostLayer ? hostLayer.width : 0
    readonly property real hostHeight: hostLayer ? hostLayer.height : 0
    readonly property real horizontalExtra: Math.max(0, Math.min(maximumWidth - controlBounds.width,
        labelMetrics.implicitWidth + Theme.space12))
    readonly property real verticalTargetWidth: Math.max(controlBounds.width,
        Math.min(maximumWidth, labelMetrics.implicitWidth + 2 * Theme.space12, hostWidth - 2 * edgeMargin))
    readonly property real verticalExtra: labelMetrics.implicitHeight + Theme.space8
    readonly property real spaceRight: hostWidth - edgeMargin - controlBounds.x - controlBounds.width
    readonly property real spaceLeft: controlBounds.x - edgeMargin
    readonly property real spaceDown: hostHeight - edgeMargin - controlBounds.y - controlBounds.height
    readonly property real spaceUp: controlBounds.y - edgeMargin
    readonly property string resolvedDirection: {
        if (sideways) {
            // A control as wide as maximumWidth has no horizontal label room.
            if (horizontalExtra > Theme.space12) {
                if (spaceRight >= horizontalExtra) return "right"
                if (spaceLeft >= horizontalExtra) return "left"
            }
            return spaceDown >= verticalExtra || spaceDown >= spaceUp ? "down" : "up"
        }
        if (spaceDown >= verticalExtra) return "down"
        if (spaceUp >= verticalExtra) return "up"
        return spaceRight >= spaceLeft ? "right" : "left"
    }
    readonly property bool expandedHorizontally: resolvedDirection === "right" || resolvedDirection === "left"
    readonly property bool inOverlay: reveal > 0 && visible && !!hostLayer
    readonly property color resolvedPillColor: pillColor.a > 0 ? pillColor : _visualPalette.navigationHover

    onHoveredChanged: if (!hovered) dismissed = false
    onCanShowChanged: {
        if (canShow)
            showDelay.restart()
        else
            collapse(false)
    }
    onVisibleChanged: if (!visible) collapse(true)

    function glassMaterialNumber(key, fallback) {
        const value = Theme.glassMaterial[key]
        return typeof value === "number" && isFinite(value) ? value : fallback
    }

    function isDescendantOf(item, ancestor) {
        while (item) {
            if (item === ancestor)
                return true
            item = item.parent
        }
        return false
    }

    function collapse(immediate) {
        showDelay.stop()
        motion.stop()
        if (immediate)
            reveal = 0
        else if (reveal > 0) {
            motion.to = 0
            motion.restart()
        }
    }

    function dismiss() {
        if (hovered)
            dismissed = true
        collapse(true)
    }

    Timer {
        id: showDelay
        interval: Theme.tooltipDelay
        onTriggered: {
            motion.to = 1
            motion.restart()
        }
    }

    NumberAnimation {
        id: motion
        target: root
        property: "reveal"
        duration: Theme.tooltipMotionDuration
        easing.type: Easing.OutCubic
    }

    TapHandler {
        enabled: !root.activationSource && root.hovered && root.available
        gesturePolicy: TapHandler.DragThreshold
        onTapped: root.dismiss()
    }

    Connections {
        target: root.activationSource
        function onClicked() { root.dismiss() }
    }

    Item {
        id: surface
        objectName: "hoverTipSurface"
        anchors.fill: parent
        visible: !root.inOverlay

        Rectangle {
            anchors.fill: parent
            visible: surface.children.length === 1 && root.hovered && root.available && root.enabled
            radius: root.cornerRadius
            color: root.resolvedPillColor
        }
    }

    Item {
        id: controlContent
        objectName: "hoverTipControlContent"
        parent: root.inOverlay ? expandingPill : root
        z: root.inOverlay ? 2 : 1
        x: root.inOverlay ? root.controlBounds.x - expandingPill.x : 0
        y: root.inOverlay ? root.controlBounds.y - expandingPill.y : 0
        width: root.width
        height: root.height
        // Reparenting bypasses the control's scaled card/window ancestors.
        // Retain the mapped size while keeping the original layout dimensions.
        transform: Scale {
            xScale: root.inOverlay && root.width > 0 ? root.controlBounds.width / root.width : 1
            yScale: root.inOverlay && root.height > 0 ? root.controlBounds.height / root.height : 1
        }
    }

    Text {
        id: labelMetrics
        visible: false
        text: root.text.replace(/[\r\n]+/g, " ")
        textFormat: Text.PlainText
        font.pixelSize: Theme.fontCaption
        font.weight: Font.Medium
    }

    Rectangle {
        id: expandingPill
        objectName: "hoverTipReveal"
        parent: root.hostLayer
        z: 2000
        visible: root.reveal > 0 && root.visible && !!root.hostLayer
        radius: root.cornerRadius
        color: _visualPalette.glassMode ? "transparent" : root.resolvedPillColor
        border.width: 0

        readonly property real cw: root.controlBounds.width
        readonly property real ch: root.controlBounds.height
        readonly property real cx: root.controlBounds.x
        readonly property real cy: root.controlBounds.y
        readonly property real desiredWidth: root.expandedHorizontally
            ? cw + root.horizontalExtra * root.reveal
            : cw + (root.verticalTargetWidth - cw) * root.reveal
        readonly property real desiredHeight: root.expandedHorizontally ? ch : ch + root.verticalExtra * root.reveal
        width: Math.max(0, Math.min(desiredWidth, root.hostWidth - 2 * root.edgeMargin))
        height: Math.max(0, Math.min(desiredHeight, root.hostHeight - 2 * root.edgeMargin))
        readonly property real desiredX: root.resolvedDirection === "right" ? cx
            : root.resolvedDirection === "left" ? cx + cw - width : cx + (cw - width) / 2
        readonly property real desiredY: root.resolvedDirection === "up" ? cy + ch - height : cy
        x: Math.max(root.edgeMargin, Math.min(desiredX, root.hostWidth - width - root.edgeMargin))
        y: Math.max(root.edgeMargin, Math.min(desiredY, root.hostHeight - height - root.edgeMargin))

        GlassSurface {
            objectName: "hoverTipGlassSurface"
            anchors.fill: parent
            cornerRadius: parent.radius
            cornerPower: 2
            visible: _visualPalette.glassMode
            variant: "prominent"
            specularIntensity: _visualPalette.darkMode ? 0.45 : 0.48
            tintColor: root.resolvedGlassTintColor
            opacityFloor: root.glassOpacityFloor
            minimumTintOpacity: opacityFloor
            tintStrength: opacityFloor
            backgroundBaseColor: root.hasOpticalBackdrop && !_visualPalette.darkMode
                ? (Theme.glassMaterial.lightPageBackdropColor || _visualPalette.glassPopupBackdrop)
                : _visualPalette.surface
            blurRadius: root.hasOpticalBackdrop
                ? Math.max(1, root.glassMaterialNumber("hoverTipBlurRadius", 16)) : -1
            backgroundSource: root.glassBackgroundSource
            elevated: true
        }

        Text {
            id: label
            objectName: "hoverTipLabel"
            clip: true
            z: 1
            x: root.resolvedDirection === "right" ? controlContent.x + expandingPill.cw : Theme.space12
            width: Math.max(0, root.resolvedDirection === "right" ? expandingPill.width - x - Theme.space12
                : root.resolvedDirection === "left" ? controlContent.x - Theme.space12
                : expandingPill.width - 2 * Theme.space12)
            y: root.resolvedDirection === "down" ? controlContent.y + expandingPill.ch
                : root.resolvedDirection === "up" ? Theme.space4 : 0
            height: Math.max(0, root.expandedHorizontally ? expandingPill.ch
                : root.resolvedDirection === "down" ? expandingPill.height - y - Theme.space4
                : controlContent.y - Theme.space4)
            text: labelMetrics.text
            textFormat: Text.PlainText
            color: root.textColor
            font.pixelSize: Theme.fontCaption
            font.weight: Font.Medium
            horizontalAlignment: root.resolvedDirection === "right" ? Text.AlignLeft
                : root.resolvedDirection === "left" ? Text.AlignRight : Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
            opacity: Math.min(1, root.reveal * 1.4)
        }
    }
}
