import QtQuick

AppMenuItem {
    id: action
    property bool fromPointer: false

    Keys.onPressed: fromPointer = false
    TapHandler {
        onPressedChanged: {
            if (pressed)
                action.fromPointer = true
            else
                Qt.callLater(() => action.fromPointer = false)
        }
    }
}
