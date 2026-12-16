import QtQuick
import QtQuick.Controls
import QtQuick.Window
import "../theme"

Item {
    id: root
    readonly property var _visualPalette: Theme.paletteFor(this)
    property string text: ""
    property bool hovered: false
    property bool forceOpen: false
    property Item overlayTarget: null
    property bool available: true
    property Item activationSource: null
    property real controlScale: 1
    property int maximumWidth: 360
    // Keep legacy bindings compatible; reveals are always horizontal.
    property int expansionDirection: Qt.Horizontal
    property real cornerRadius: Theme.radiusSmall
    property color pillColor: "transparent"
    readonly property bool hasCustomPillColor: pillColor.a > 0
    property color textColor: _visualPalette.textPrimary
    property alias background: surface.data
    property alias foreground: controlContent.data
    readonly property bool opened: reveal === 1
    readonly property bool canExpand: available && visible && enabled
        && text.length > 0 && horizontalExtra > Theme.space12
    readonly property bool canShow: hovered && !dismissed && canExpand
    property bool dismissed: false
    // A keyboard reveal leaves the pointer's delay and dismissal state intact.
    readonly property real reveal: forceOpen && canExpand ? 1 : hoverReveal
    property real hoverReveal: 0

    anchors.fill: parent

    readonly property var hostWindow: root.Window.window
    readonly property Item hostLayer: overlayTarget || Overlay.overlay || (hostWindow ? hostWindow.contentItem : null)
    readonly property Item pageBackgroundSource: _visualPalette.glassMode && hostWindow
        && hostWindow.popupBackgroundSource !== undefined ? hostWindow.popupBackgroundSource : null
    readonly property Item glassBackgroundSource: pageBackgroundSource && hostLayer?.Window.window === hostWindow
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
    property int boundsRevision: 0
    readonly property rect controlBounds: {
        const _rev = boundsRevision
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
    readonly property real desiredHorizontalExtra: Math.max(0, Math.min(maximumWidth,
        labelMetrics.implicitWidth + Theme.space12))
    readonly property real spaceRight: Math.max(0, hostWidth - edgeMargin - controlBounds.x - controlBounds.width)
    readonly property real spaceLeft: Math.max(0, controlBounds.x - edgeMargin)
    readonly property string resolvedDirection: {
        if (spaceRight >= desiredHorizontalExtra) return "right"
        if (spaceLeft >= desiredHorizontalExtra) return "left"
        return spaceRight >= spaceLeft ? "right" : "left"
    }
    readonly property real availableHorizontalSpace: resolvedDirection === "right" ? spaceRight : spaceLeft
    readonly property real horizontalExtra: Math.min(desiredHorizontalExtra, availableHorizontalSpace)
    readonly property bool expandedHorizontally: true
    readonly property bool inOverlay: reveal > 0 && visible && !!hostLayer
    readonly property color resolvedPillColor: hasCustomPillColor ? pillColor : _visualPalette.navigationHover

    onHoveredChanged: {
        if (hovered)
            ++boundsRevision
        else
            dismissed = false
    }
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
            hoverReveal = 0
        else if (hoverReveal > 0) {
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
            ++root.boundsRevision
            motion.to = 1
            motion.restart()
        }
    }

    NumberAnimation {
        id: motion
        target: root
        property: "hoverReveal"
        duration: Theme.reducedMotion ? 0 : Theme.tooltipMotionDuration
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
        scale: root.controlScale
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
        scale: root.inOverlay ? 1 : root.controlScale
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
        // Even a hidden item keeps a popup window's overlay intercepting outside presses.
        parent: root.available || root.inOverlay ? root.hostLayer : root
        z: 2000
        visible: root.inOverlay
        radius: root.cornerRadius
        color: _visualPalette.glassMode ? "transparent" : root.resolvedPillColor
        border.width: 0

        readonly property real cw: root.controlBounds.width
        readonly property real ch: root.controlBounds.height
        readonly property real cx: root.controlBounds.x
        readonly property real cy: root.controlBounds.y
        width: Math.max(0, cw + root.horizontalExtra * root.reveal)
        height: Math.max(0, ch)
        x: root.resolvedDirection === "left" ? cx + cw - width : cx
        y: root.hostHeight > 0 ? Math.max(0, Math.min(cy, root.hostHeight - height)) : cy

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
                : controlContent.x - Theme.space12)
            y: 0
            height: expandingPill.height
            text: labelMetrics.text
            textFormat: Text.PlainText
            color: root.textColor
            font.pixelSize: Theme.fontCaption
            font.weight: Font.Medium
            horizontalAlignment: root.resolvedDirection === "right" ? Text.AlignLeft : Text.AlignRight
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
            opacity: Math.min(1, root.reveal * 1.4)
        }
    }
}
