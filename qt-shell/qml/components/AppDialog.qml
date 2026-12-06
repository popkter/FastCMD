import QtQuick
import QtQuick.Window
import QtQuick.Controls
import "../theme"

Dialog {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: control
    popupType: Popup.Item

    property bool compactLayout: false
    property alias resizableShadow: dialogSurfaceItem.resizableShadow
    property bool animatePresentation: false
    readonly property bool closing: presentation.closing

    modal: true
    dim: true
    padding: compactLayout ? Theme.space20 : Theme.space24
    parent: Overlay.overlay
    x: parent ? Math.round((parent.width - width) / 2) : 0
    y: parent ? Math.round((parent.height - height) / 2) : 0

    enter: presentation.enter
    exit: presentation.exit
    PopupPresentation {
        id: presentation
        popup: control
        animateOpening: control.animatePresentation
        animateExit: true
        collapsedScale: 0.96
        duration: Theme.motionDialog
    }

    Overlay.modal: Rectangle {
        color: _visualPalette.scrim
        Behavior on opacity {
            enabled: control.animatePresentation
            NumberAnimation {
                duration: Theme.motionDialog
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.motionEaseOut
            }
        }
    }

    background: AppPopupSurface {
        id: dialogSurfaceItem
        cornerRadius: Theme.radiusMedium
        fillColor: _visualPalette.surfaceContainerLow
        outlineColor: _visualPalette.outlineVariant
        dialogSurface: true
    }
}
