import QtQuick
import QtQuick.Controls
import "../theme"

ToolTip {
    id: tip
    required property bool requested
    visible: requested
    enter: presentation.enter
    exit: presentation.exit

    PopupPresentation {
        id: presentation
        popup: tip
        animateOpening: true
        animateExit: true
        duration: Theme.tooltipMotionDuration
        collapsedScale: 1
    }
}
