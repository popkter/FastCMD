import QtQuick
import QtQuick.Templates as Templates
import "../theme"

QtObject {
    id: motion
    required property Templates.Popup popup
    property bool animateOpening: false
    property bool animateExit: false
    property int duration: Theme.motionStandard
    property real collapsedScale: 0.95
    readonly property real _closedScale: Theme.reducedMotion ? 1 : collapsedScale
    readonly property bool closing: _closing
    readonly property Transition enter: _animated ? enterPresentation : null
    readonly property Transition exit: _animated && animateExit ? exitPresentation : null
    property bool _openingFromPointer: false
    property bool _animated: false
    property bool _closing: false

    function openFromPointer(show) {
        _openingFromPointer = true
        try {
            if (show)
                show()
            else
                popup.open()
        } finally {
            _openingFromPointer = false
        }
    }

    readonly property Connections popupSignals: Connections {
        target: motion.popup

        function onAboutToShow() {
            if (!motion._closing) {
                const wasAnimated = motion._animated
                motion._animated = motion.animateOpening || motion._openingFromPointer
                if (motion._animated || wasAnimated) {
                    motion.popup.opacity = motion._animated ? 0 : 1
                    motion.popup.scale = motion._animated ? motion._closedScale : 1
                }
            }
            motion._closing = false
        }

        function onAboutToHide() { motion._closing = true }
        function onClosed() { motion._closing = false }
    }

    component PresentationAnimation: NumberAnimation {
        easing.type: Easing.BezierSpline
        easing.bezierCurve: Theme.motionEaseOut
    }

    readonly property Transition _enterPresentation: Transition {
        id: enterPresentation
        PresentationAnimation {
            properties: "opacity,scale"
            to: 1
            duration: motion.duration
        }
    }

    readonly property Transition _exitPresentation: Transition {
        id: exitPresentation
        PresentationAnimation {
            property: "opacity"
            to: 0
            duration: motion.duration
        }
        PresentationAnimation {
            property: "scale"
            to: motion._closedScale
            duration: motion.duration
        }
    }
}
