import QtQuick
import QtQuick.Controls

Popup {
    id: menu
    property alias surface: surface
    // Windows delivers the same press to the trigger after dismissing the
    // popup. Remember that dismissal only until this event finishes dispatching.
    property bool dismissedThisEvent: false
    popupType: Popup.Item
    onAboutToHide: {
        dismissedThisEvent = true
        Qt.callLater(() => dismissedThisEvent = false)
    }
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    enter: presentation.enter
    function openFromPointer() { presentation.openFromPointer() }

    PopupPresentation {
        id: presentation
        popup: menu
    }
    // In-app popups keep their shadow inside the shared window overlay.
    background: AppPopupSurface {
        id: surface
        fillsPopupWindow: false
    }
}
