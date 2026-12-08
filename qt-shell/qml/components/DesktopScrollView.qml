import QtQuick
import QtQuick.Controls

// Desktop scrolling uses the wheel, touchpad or scroll bars.  Disabling mouse
// dragging prevents an in-progress scroll from consuming the next left click
// intended for a child control. Touch flicking remains available.
ScrollView {
    id: root
    ScrollBar.vertical: AppScrollBar {}
    ScrollBar.horizontal: AppScrollBar {}

    function disableMouseDragging() {
        // Flickable exposes acceptedButtons since Qt 6.9. Leave interactive
        // enabled so wheel scrolling, touch and scroll bars keep working.
        if (contentItem && "acceptedButtons" in contentItem)
            contentItem["acceptedButtons"] = Qt.NoButton
    }

    onContentItemChanged: disableMouseDragging()
    Component.onCompleted: disableMouseDragging()
}
