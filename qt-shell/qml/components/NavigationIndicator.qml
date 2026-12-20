import QtQuick
import "../theme"

Rectangle {
    id: marker
    required property NavItem currentItem
    property bool animateChange: false
    readonly property var _visualPalette: Theme.paletteFor(marker)
    readonly property int _inset: currentItem ? currentItem.selectionInset : 0
    readonly property real _refHeight: currentItem
        ? (currentItem.compact ? Theme.navigationItemHeight : currentItem.height) : 0

    width: currentItem ? Math.max(0, currentItem.width - 2 * _inset) : 0
    height: currentItem ? Math.max(0, _refHeight - 2 * _inset) : 0
    x: currentItem ? currentItem.x + _inset : 0
    radius: currentItem ? currentItem.selectionRadius : 0
    scale: currentItem ? currentItem.selectionScale : 1
    color: _visualPalette.glassMode ? "transparent" : _visualPalette.navigationSelected
    visible: currentItem !== null && !currentItem.selectionInHoverTip

    function covers(item) {
        if (!item) return false
        if (!visible)
            return item === currentItem
        const refHeight = item.compact ? Theme.navigationItemHeight : item.height
        const centerY = item.y + refHeight / 2
        return centerY >= slide.y && centerY < slide.y + height
    }

    GlassSurface {
        anchors.fill: parent
        cornerRadius: marker.radius
        variant: "tinted"
        tintColor: marker.currentItem ? marker.currentItem.glassSelectionTint : "transparent"
        elevated: true
        interactive: true
        hovered: marker.currentItem ? marker.currentItem.hovered : false
        pressed: marker.currentItem ? marker.currentItem.pressed : false
    }

    transform: Translate {
        id: slide
        y: marker.currentItem ? marker.currentItem.y + marker._inset : 0
        Behavior on y {
            enabled: marker.animateChange && !Theme.reducedMotion
            NumberAnimation {
                duration: Theme.motionStandard
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.motionEaseInOut
            }
        }
    }
}
