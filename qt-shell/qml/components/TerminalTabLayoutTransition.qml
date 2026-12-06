import QtQuick
import "../theme"

QtObject {
    id: root
    required property var controller
    property bool active: true
    readonly property bool vertical: controller?.terminalTabLayout === "vertical"
    readonly property bool running: motion.running
    readonly property bool switching: pointerRequest || running
    property real progress: 0
    property real horizontalReveal: 1
    property bool pointerRequest: false
    property bool ready: false

    function requestLayout(layout, fromPointer) {
        pointerRequest = fromPointer
        try {
            controller.setTerminalTabLayout(layout)
        } finally {
            pointerRequest = false
        }
    }

    function retarget(animate) {
        motion.stop()
        const destination = vertical ? 1 : 0
        if (!animate || !active || Theme.reducedMotion || progress === destination) {
            progress = destination
            horizontalReveal = 1 - destination
            return
        }
        const duration = Math.round(280 * Math.max(0.45, Math.abs(destination - progress)))
        // Retarget position and visibility together when the switch is interrupted.
        layoutTravel.from = progress
        layoutTravel.to = destination
        layoutTravel.duration = duration
        // Start revealing the horizontal tabs while the sidebar is still closing.
        captionFade.from = horizontalReveal
        captionFade.to = 1 - destination
        captionFade.duration = Math.round(duration * (vertical ? 0.52 : 0.78))
        motion.start()
    }

    Component.onCompleted: {
        ready = true
        retarget(false)
    }
    onVerticalChanged: if (ready) retarget(pointerRequest)
    onActiveChanged: if (ready && !active) retarget(false)

    property Connections preferences: Connections {
        target: Theme
        function onReducedMotionChanged() { if (Theme.reducedMotion) root.retarget(false) }
    }

    property ParallelAnimation motion: ParallelAnimation {
        objectName: "terminalTabLayoutMotion"
        NumberAnimation {
            id: layoutTravel
            target: root
            property: "progress"
            easing.type: Easing.InOutCubic
        }
        NumberAnimation {
            id: captionFade
            target: root
            property: "horizontalReveal"
            easing.type: Easing.OutCubic
        }
    }
}
