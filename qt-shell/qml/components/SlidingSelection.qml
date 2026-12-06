import QtQuick
import "../theme"

Rectangle {
    id: marker
    property Item currentItem: null
    property bool animateChange: false
    property rect targetRect: currentItem
        ? Qt.rect(currentItem.x, currentItem.y, currentItem.width, currentItem.height) : Qt.rect(0, 0, 0, 0)
    property rect _visualRect: targetRect

    width: targetRect.width
    height: targetRect.height
    radius: Theme.radiusSmall
    visible: currentItem !== null

    function covers(item) {
        if (!visible)
            return item === currentItem
        return coversRect(Qt.rect(item.x, item.y, item.width, item.height))
    }

    function coversRect(rect) {
        const x = rect.x + rect.width / 2
        const y = rect.y + rect.height / 2
        return x >= _visualRect.x && x < _visualRect.x + _visualRect.width
            && y >= _visualRect.y && y < _visualRect.y + _visualRect.height
    }

    // Animate scene transforms so the strip and its hit targets keep their layout.
    transform: [
        Scale {
            xScale: marker.width > 0 ? marker._visualRect.width / marker.width : 1
            yScale: marker.height > 0 ? marker._visualRect.height / marker.height : 1
        },
        Translate {
            x: marker._visualRect.x
            y: marker._visualRect.y
        }
    ]

    Behavior on _visualRect {
        enabled: marker.animateChange && !Theme.reducedMotion
        PropertyAnimation {
            duration: Theme.motionStandard
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.motionEaseInOut
        }
    }
}
