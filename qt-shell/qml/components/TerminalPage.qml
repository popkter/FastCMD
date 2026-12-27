pragma ComponentBehavior: Bound

import QtQuick

Item {
    id: root
    required property var controller
    required property var parentWindow
    property bool tabsInTitleBar: false
    property var createTitleBarTab: null
    property bool altHeld: false
    property bool shortcutsEnabled: true
    readonly property alias overlayVisible: terminalConsole.overlayVisible
    property TerminalTabLayoutTransition tabLayoutTransition: null
    signal createScriptRequested(string command, string kind)
    signal toastRequested(string message, bool error)
    function focusTerminal() { terminalConsole.focusTerminal() }
    function createTab(pointer) { terminalConsole.createTab(pointer) }

    // The terminal intentionally fills the complete workspace so it behaves
    // like a native command-line surface rather than a padded content page.
    DeveloperConsole {
        id: terminalConsole
        anchors.fill: parent
        controller: root.controller
        parentWindow: root.parentWindow
        tabsInTitleBar: root.tabsInTitleBar
        createTitleBarTab: root.createTitleBarTab
        altHeld: root.altHeld
        shortcutsEnabled: root.shortcutsEnabled
        tabLayoutTransition: root.tabLayoutTransition
        onToastRequested: function(msg, err) { root.toastRequested(msg, err) }
        onCreateScriptRequested: function(command, kind) {
            root.createScriptRequested(command, kind)
        }
    }
}
