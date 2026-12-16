import QtQuick
import QtQuick.Controls

Popup {
    id: menu
    property alias surface: surface
    // Windows delivers the same press to the trigger after dismissing a popup
    // window. Remember that dismissal only until this event finishes dispatching.
    property bool dismissedThisEvent: false
    onAboutToHide: {
        if (popupType === Popup.Window) {
            dismissedThisEvent = true
            Qt.callLater(() => dismissedThisEvent = false)
        }
    }
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    enter: presentation.enter
    function openFromPointer() { presentation.openFromPointer() }

    PopupPresentation {
        id: presentation
        popup: menu
    }
    // Negative shadow insets feed back into the native popup size on Windows.
    background: AppPopupSurface {
        id: surface
        fillsPopupWindow: menu.popupType === Popup.Window
    }
}
