import QtQuick

// Layout-only substitute for the native terminal renderer in qmltestrunner.
Item {
    property string sessionId: ""
    property color fillColor
    property color foregroundColor
    property color selectionColor
    property color historySelectionColor
    property real fontSize
    property bool hasSelection: false
    property int scrollbackLineCount: 0
    property int rows: 24
    property int scrollOffset: 0
    signal inputGenerated(string tabId, string data)
    signal terminalSizeChanged(int columns, int rows)
    signal terminalTitleChanged(string tabId, string title)
    signal contextMenuRequested(real x, real y)
}
