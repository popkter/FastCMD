pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "../theme"

Rectangle {
    id: rail
    required property string activePage
    required property var presetItems
    property string updateLabel: ""
    property bool pointerSelecting: false
    property bool shortcutsEnabled: true
    property bool pickerOpen: false
    property bool altHeld: false
    signal pageRequested(string pageId)

    implicitWidth: Theme.navigationRailWidth
    color: Theme.glassMode ? "transparent" : Theme.sidebar

    // Shortcuts work immediately. Only the visual hints wait for a long press.
    Timer {
        id: hintDelay
        interval: Theme.tooltipDelay
        running: rail.altHeld
        property bool elapsed: false
        onTriggered: elapsed = rail.altHeld
    }
    onAltHeldChanged: if (!altHeld) hintDelay.elapsed = false

    // Keep the same window above every page, including scrcpy's native child,
    // so switching pages while Alt is held never moves the hints between windows.
    Window {
        id: hintWindow
        transientParent: rail.Window.window
        flags: Qt.ToolTip | Qt.FramelessWindowHint | Qt.NoDropShadowWindowHint
            | Qt.WindowDoesNotAcceptFocus | Qt.WindowTransparentForInput | Qt.WindowStaysOnTopHint
        color: "transparent"
        x: transientParent?.x ?? 0
        y: transientParent?.y ?? 0
        width: Math.min(transientParent?.width ?? 0, rail.width + Theme.navigationMaximumWidth + Theme.space8)
        height: transientParent?.height ?? 0
        visible: rail.visible && hintDelay.elapsed
        readonly property bool ready: visible && contentItem.width > 0 && contentItem.height > 0
    }

    NavigationIndicator {
        id: indicator
        objectName: "primaryNavigationIndicator"
        currentItem: buttons.children.find(item => item.pageId === rail.activePage) ?? null
        animateChange: rail.pointerSelecting
    }

    component PageButton: NavItem {
        id: button
        required property string pageId
        required property int shortcutNumber
        shortcutText: "Alt+" + shortcutNumber
        shortcutLayer: hintWindow.ready ? hintWindow.contentItem : null
        objectName: pageId + "NavButton"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        compact: true
        selected: rail.activePage === pageId
        sharedSelectionBackground: true
        selectedForeground: indicator.covers(button)
        Shortcut {
            sequence: button.shortcutText
            // A native picker receives keys in its own transient window.
            context: rail.pickerOpen ? Qt.ApplicationShortcut : Qt.WindowShortcut
            autoRepeat: false
            enabled: rail.shortcutsEnabled && button.visible && button.enabled
                && (!rail.pickerOpen || rail.Window.active)
            onActivated: rail.pageRequested(button.pageId)
        }
        onClicked: {
            rail.pointerSelecting = true
            try {
                rail.pageRequested(pageId)
            } finally {
                rail.pointerSelecting = false
            }
        }
    }

    ColumnLayout {
        id: buttons
        anchors.fill: parent
        spacing: 0
        z: 1

        PageButton {
            pageId: "terminal"
            label: "终端"
            shortcutNumber: 1
            iconName: "terminal"
        }
        PageButton {
            pageId: "custom"
            label: "自定义"
            shortcutNumber: 2
            iconName: "code"
        }
        Repeater {
            id: presets
            model: rail.presetItems
            delegate: PageButton {
                required property int index
                required property var modelData
                shortcutNumber: 3 + index
                pageId: modelData.id
                label: modelData.title
                iconName: modelData.iconName
            }
        }
        PageButton {
            pageId: "settings"
            label: "设置"
            shortcutNumber: 3 + presets.count
            iconName: "settings"
        }
        PageButton {
            pageId: "update"
            shortcutNumber: 4 + presets.count
            visible: rail.updateLabel.length > 0
            label: rail.updateLabel
            iconName: "system_update"
        }
        Item { Layout.fillHeight: true }
    }
}
