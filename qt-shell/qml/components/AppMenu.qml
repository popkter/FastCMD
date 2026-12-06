import QtQuick
import QtQuick.Controls
import "../theme"

Menu {
    id: control
    popupType: Popup.Item
    property bool animateOpening: false

    implicitWidth: Theme.menuWidth
    padding: Theme.space8
    overlap: 0
    delegate: AppMenuItem {}
    enter: presentation.enter

    function openFromPointer() { presentation.openFromPointer() }

    function popupFromPointer(item, x, y) {
        presentation.openFromPointer(function() { control.popup(item, x, y) })
    }

    PopupPresentation {
        id: presentation
        popup: control
        animateOpening: control.animateOpening
        collapsedScale: 1
    }

    background: AppPopupSurface {
        cornerRadius: Theme.radiusMedium
    }
}
