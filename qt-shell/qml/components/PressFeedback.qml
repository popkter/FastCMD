import QtQuick
import "../theme"

QtObject {
    required property bool pressed
    property real scale: pressed && !Theme.reducedMotion ? 0.97 : 1

    Behavior on scale {
        enabled: !Theme.reducedMotion
        NumberAnimation {
            duration: Theme.motionFast
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.motionEaseOut
        }
    }
}
