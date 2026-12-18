pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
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

    // Explicit page-to-key mapping; unknown pages simply have no shortcut.
    function shortcutKeyForPage(pageId) {
        switch (pageId) {
        case "terminal": return "T"
        case "custom": return "Q"
        case "preset.android.scrcpy": return "P"
        case "preset.android.recording": return "R"
        case "preset.video_preview": return "V"
        case "preset.colors": return "C"
        case "settings": return "S"
        case "update": return "U"
        default: return ""
        }
    }

    // Pointer clicks and Alt+<key> shortcuts share this entry point so both
    // animate the primaryNavigationIndicator the same way (or snap instantly
    // when Theme.reducedMotion is set).
    function requestPageAnimated(pageId) {
        rail.pointerSelecting = true
        try {
            rail.pageRequested(pageId)
        } finally {
            rail.pointerSelecting = false
        }
    }

    // Shortcuts work immediately. Only the in-place keycap hints wait for a
    // long press of Alt.
    Timer {
        id: hintDelay
        interval: Theme.shortcutHintDelay
        running: rail.visible && rail.shortcutsEnabled && rail.altHeld
        property bool elapsed: false
        onTriggered: elapsed = rail.altHeld
    }
    onAltHeldChanged: if (!altHeld) hintDelay.elapsed = false
    onShortcutsEnabledChanged: if (!shortcutsEnabled) hintDelay.elapsed = false
    onVisibleChanged: if (!visible) hintDelay.elapsed = false
    readonly property bool shortcutHintsVisible: visible && shortcutsEnabled && hintDelay.elapsed

    // Single-item hover tips render in the overlay. Keep a leak-proof count so
    // the projection host stays lowered while any pointer-hover hint is
    // visible. In-place Alt keycaps inside the 40px rail never count here.
    property int _overlayHintCount: 0
    readonly property bool hintsVisible: _overlayHintCount > 0

    NavigationIndicator {
        id: indicator
        objectName: "primaryNavigationIndicator"
        currentItem: buttons.children.find(item => item.pageId === rail.activePage) ?? null
        animateChange: rail.pointerSelecting
    }

    component PageButton: NavItem {
        id: button
        required property string pageId
        readonly property string shortcutKey: rail.shortcutKeyForPage(pageId)
        shortcutText: shortcutKey.length > 0 ? "Alt+" + shortcutKey : ""
        shortcutBadgeText: shortcutKey
        showShortcutBadge: rail.shortcutHintsVisible
        objectName: pageId + "NavButton"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        compact: true
        selected: rail.activePage === pageId
        sharedSelectionBackground: true
        selectedForeground: indicator.covers(button)
        property bool _countedInOverlay: false
        function syncOverlayHintCount() {
            const counted = visible && selectionInHoverTip
            if (counted === button._countedInOverlay)
                return
            button._countedInOverlay = counted
            rail._overlayHintCount += counted ? 1 : -1
        }
        onSelectionInHoverTipChanged: syncOverlayHintCount()
        onVisibleChanged: syncOverlayHintCount()
        Component.onDestruction: if (button._countedInOverlay) {
            button._countedInOverlay = false
            rail._overlayHintCount -= 1
        }
        Shortcut {
            sequence: button.shortcutText
            // An open in-app popup owns keyboard focus, and window shortcuts
            // do not match inside popup key delivery. Escalate to the
            // application scope while a picker is open so Alt+<key> still
            // reaches the rail, but only while this window is active.
            context: rail.pickerOpen ? Qt.ApplicationShortcut : Qt.WindowShortcut
            autoRepeat: false
            enabled: rail.shortcutsEnabled && button.visible && button.enabled
                && button.shortcutText.length > 0
                && (!rail.pickerOpen || rail.Window.active)
            onActivated: rail.requestPageAnimated(button.pageId)
        }
        onClicked: rail.requestPageAnimated(pageId)
    }

    ColumnLayout {
        id: buttons
        anchors.fill: parent
        spacing: 0
        z: 1

        PageButton {
            pageId: "terminal"
            label: "终端"
            iconName: "terminal"
        }
        PageButton {
            pageId: "custom"
            label: "自定义"
            iconName: "code"
        }
        Repeater {
            id: presets
            model: rail.presetItems
            delegate: PageButton {
                required property var modelData
                pageId: modelData.id
                label: modelData.title
                iconName: modelData.iconName
            }
        }
        PageButton {
            pageId: "settings"
            label: "设置"
            iconName: "settings"
        }
        PageButton {
            pageId: "update"
            visible: rail.updateLabel.length > 0
            label: rail.updateLabel
            iconName: "system_update"
        }
        Item { Layout.fillHeight: true }
    }
}
