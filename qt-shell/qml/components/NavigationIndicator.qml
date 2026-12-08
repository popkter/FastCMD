import QtQuick
import "../theme"

Rectangle {
    id: marker
    required property NavItem currentItem
    property bool animateChange: false
    readonly property var _visualPalette: Theme.paletteFor(marker)
    readonly property int _inset: currentItem ? currentItem.selectionInset : 0

    width: currentItem ? Math.max(0, currentItem.width - 2 * _inset) : 0
    height: currentItem ? Math.max(0, currentItem.height - 2 * _inset) : 0
    x: currentItem ? currentItem.x + _inset : 0
    y: currentItem ? currentItem.y + _inset : 0
    radius: currentItem ? currentItem.selectionRadius : 0
    scale: currentItem ? currentItem.selectionScale : 1
    color: _visualPalette.glassMode ? "transparent" : _visualPalette.navigationSelected
    visible: currentItem !== null && !currentItem.selectionInHoverTip

    function covers(item) {
        if (!visible)
            return item === currentItem
        const centerY = item.y + item.height / 2
        return centerY >= y && centerY < y + height
    }

    GlassSurface {
        anchors.fill: parent
        cornerRadius: marker.radius
        variant: "tinted"
        tintColor: marker.currentItem ? marker.currentItem.glassSelectionTint : "transparent"
        contentColor: _visualPalette.navigationActiveIcon
        elevated: true
        interactive: true
        hovered: marker.currentItem ? marker.currentItem.hovered : false
        pressed: marker.currentItem ? marker.currentItem.pressed : false
    }

    Behavior on y {
        enabled: marker.animateChange && !Theme.reducedMotion
        NumberAnimation {
            duration: Theme.motionStandard
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.motionEaseInOut
        }
    }
}
