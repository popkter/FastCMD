import QtQuick
import QtQuick.Controls
import "../theme"

Popup {
    id: root

    property bool overNativeWindow: false
    property alias fillColor: surface.fillColor
    property alias minimumOpacity: surface.minimumOpacity
    readonly property int shadowMargin: overNativeWindow ? Theme.space32 : 0

    popupType: overNativeWindow ? Popup.Window : Popup.Item
    leftInset: -shadowMargin
    rightInset: -shadowMargin
    topInset: -shadowMargin
    bottomInset: -shadowMargin
    // Keep the popup window sized to the list when its delegates arrive after opening.
    height: contentItem ? contentItem.implicitHeight + topPadding + bottomPadding : 0

    background: Item {
        AppPopupSurface {
            id: surface
            anchors.fill: parent
            anchors.margins: root.shadowMargin
            compositeOverWindow: root.overNativeWindow
        }
    }
}
