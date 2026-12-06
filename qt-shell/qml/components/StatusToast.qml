import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

Popup {
    id: toast
    readonly property var _visualPalette: Theme.paletteFor(toast)
    property string message: ""
    property bool error: false

    parent: Overlay.overlay
    x: parent ? Math.round((parent.width - width) / 2) : 0
    height: 54
    padding: Theme.space16
    modal: false
    focus: false
    closePolicy: Popup.NoAutoClose
    enter: presentation.enter
    exit: presentation.exit

    function showMessage(value, isError) {
        message = value
        error = isError
        open()
        closeTimer.restart()
    }

    PopupPresentation {
        id: presentation
        popup: toast
        animateOpening: true
        animateExit: true
        collapsedScale: 1
    }

    background: AppPopupSurface {
        fillColor: toast.error ? toast._visualPalette.errorContainer : toast._visualPalette.popupSurface
        outlineColor: toast.error ? toast._visualPalette.errorColor : toast._visualPalette.outlineVariant
    }

    contentItem: RowLayout {
        spacing: Theme.space12
        MaterialIcon {
            icon: toast.error ? "error" : "check_circle"
            iconSize: 22
            color: toast.error ? toast._visualPalette.errorColor : toast._visualPalette.success
        }
        Text {
            Layout.fillWidth: true
            text: toast.message
            color: toast._visualPalette.textPrimary
            font.pixelSize: Theme.fontBody
            elide: Text.ElideRight
        }
    }

    Timer {
        id: closeTimer
        interval: 2400
        onTriggered: toast.close()
    }
}
