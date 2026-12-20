pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

Rectangle {
    id: rail
    required property string activePage
    required property var presetItems
    property bool navMerged: false
    property string updateLabel: ""
    property bool pointerSelecting: false
    property bool shortcutsEnabled: true
    property bool pickerOpen: false
    property bool ctrlHeld: false
    signal pageRequested(string pageId)
    signal mergeRequested()
    signal unmergeRequested()

    property real mergeProgress: navMerged ? 1 : 0
    readonly property bool mergeAnimating: mergeProgress > 0.001 && mergeProgress < 0.999
    Behavior on mergeProgress {
        enabled: rail.visible && !Theme.reducedMotion
        NumberAnimation {
            id: mergeAnimation
            objectName: "navMergeAnimation"
            duration: Theme.motionDialog
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.motionEaseInOut
        }
    }

    implicitWidth: Theme.navigationRailWidth
    color: Theme.glassMode ? "transparent" : Theme.sidebar

    // Use the target order even while the old buttons are still collapsing.
    readonly property var shortcutPages: {
        const pages = rail.navMerged ? ["workspace"] : ["terminal", "custom"]
        for (const preset of rail.presetItems) {
            if (!rail.navMerged || preset.id !== "preset.android.scrcpy")
                pages.push(preset.id)
        }
        pages.push("settings", "workspaceModeToggle", "update")
        return pages
    }

    function shortcutKeyForPage(pageId) {
        const index = rail.shortcutPages.indexOf(pageId)
        return index >= 0 && index < 9 ? String(index + 1) : ""
    }

    // Pointer clicks and Ctrl+digit shortcuts share this entry point so both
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
    // long press of Ctrl.
    Timer {
        id: hintDelay
        interval: Theme.shortcutHintDelay
        running: rail.visible && rail.shortcutsEnabled && rail.ctrlHeld
        property bool elapsed: false
        onTriggered: elapsed = rail.ctrlHeld
    }
    onCtrlHeldChanged: if (!ctrlHeld) hintDelay.elapsed = false
    onShortcutsEnabledChanged: if (!shortcutsEnabled) hintDelay.elapsed = false
    onVisibleChanged: if (!visible) hintDelay.elapsed = false
    readonly property bool shortcutHintsVisible: visible && shortcutsEnabled && hintDelay.elapsed

    // Single-item hover tips render in the overlay. Keep a leak-proof count so
    // the projection host stays lowered while any pointer-hover hint is
    // visible. In-place Ctrl+digit keycaps inside the 40px rail never count here.
    property int _overlayHintCount: 0
    readonly property bool hintsVisible: _overlayHintCount > 0

    function findActiveNavButton() {
        const list = buttons.children
        for (let i = 0; i < list.length; ++i) {
            const item = list[i]
            if (item && item.modeActive && item.pageId === rail.activePage)
                return item
        }
        return null
    }

    NavigationIndicator {
        id: indicator
        objectName: "primaryNavigationIndicator"
        currentItem: {
            const _deps = [rail.activePage, rail.navMerged, rail.presetItems, rail.updateLabel, buttons.height]
            return rail.findActiveNavButton()
        }
        animateChange: rail.pointerSelecting
    }

    component RailNavItem: NavItem {
        id: navItem
        property string shortcutKey: ""
        property bool modeActive: true
        property real collapseReveal: 1
        shortcutText: shortcutKey.length > 0 ? "Ctrl+" + shortcutKey : ""
        shortcutBadgeText: shortcutKey
        showShortcutBadge: rail.shortcutHintsVisible
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        Layout.minimumHeight: 0
        Layout.preferredHeight: Math.round(Theme.navigationItemHeight * collapseReveal)
        Layout.maximumHeight: Layout.preferredHeight
        visible: collapseReveal > 0.001
        enabled: modeActive
        clip: collapseReveal < 0.999
        opacity: collapseReveal >= 0.999 ? 1 : Math.max(0, Math.min(1, (collapseReveal - 0.15) / 0.85))
        scale: collapseReveal >= 0.999 ? 1 : (0.72 + 0.28 * collapseReveal)
        compact: true
        property bool _countedInOverlay: false
        signal shortcutActivated()
        function syncOverlayHintCount() {
            const counted = visible && modeActive && selectionInHoverTip
            if (counted === navItem._countedInOverlay)
                return
            navItem._countedInOverlay = counted
            rail._overlayHintCount += counted ? 1 : -1
        }
        onSelectionInHoverTipChanged: syncOverlayHintCount()
        onVisibleChanged: syncOverlayHintCount()
        onModeActiveChanged: syncOverlayHintCount()
        Component.onDestruction: if (navItem._countedInOverlay) {
            navItem._countedInOverlay = false
            rail._overlayHintCount -= 1
        }
        Shortcut {
            sequence: navItem.shortcutText
            // An open in-app popup owns keyboard focus, and window shortcuts
            // do not match inside popup key delivery. Escalate to the
            // application scope while a picker is open so Ctrl+digit still
            // reaches the rail, but only while this window is active.
            context: rail.pickerOpen ? Qt.ApplicationShortcut : Qt.WindowShortcut
            autoRepeat: false
            enabled: rail.shortcutsEnabled && navItem.modeActive && navItem.enabled
                && navItem.shortcutText.length > 0
                && (!rail.pickerOpen || rail.Window.active)
            onActivated: navItem.shortcutActivated()
        }
    }

    component PageButton: RailNavItem {
        id: button
        required property string pageId
        shortcutKey: rail.shortcutKeyForPage(pageId)
        objectName: pageId + "NavButton"
        selected: rail.activePage === pageId
        sharedSelectionBackground: true
        selectedForeground: indicator.covers(button)
        onShortcutActivated: rail.requestPageAnimated(button.pageId)
        onClicked: rail.requestPageAnimated(pageId)
    }

    ColumnLayout {
        id: buttons
        anchors.fill: parent
        spacing: 0
        z: 1

        PageButton {
            modeActive: rail.navMerged
            collapseReveal: rail.mergeProgress
            pageId: "workspace"
            label: "联调工作台"
            iconName: "view_quilt"
        }

        PageButton {
            modeActive: !rail.navMerged
            collapseReveal: 1 - rail.mergeProgress
            pageId: "terminal"
            label: "终端"
            iconName: "terminal"
        }
        PageButton {
            modeActive: !rail.navMerged
            collapseReveal: 1 - rail.mergeProgress
            pageId: "custom"
            label: "自定义"
            iconName: "code"
        }
        Repeater {
            id: presets
            model: rail.presetItems
            delegate: PageButton {
                required property var modelData
                readonly property bool isMergedPreset: modelData.id === "preset.android.scrcpy"
                modeActive: !isMergedPreset || !rail.navMerged
                collapseReveal: isMergedPreset ? (1 - rail.mergeProgress) : 1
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
        // Workspace merge / unmerge mode toggle button (unified rail interaction)
        RailNavItem {
            id: workspaceModeToggle
            objectName: "workspaceModeToggleNavButton"
            selected: false
            sharedSelectionBackground: false
            label: rail.navMerged ? "拆分为独立页面" : "合并为联调工作台"
            iconName: rail.navMerged ? "call_split" : "view_quilt"
            shortcutKey: rail.shortcutKeyForPage("workspaceModeToggle")
            function toggleMergeMode() {
                if (rail.navMerged)
                    rail.unmergeRequested()
                else
                    rail.mergeRequested()
            }
            onShortcutActivated: toggleMergeMode()
            onClicked: toggleMergeMode()
        }
        PageButton {
            pageId: "update"
            modeActive: rail.updateLabel.length > 0
            collapseReveal: modeActive ? 1 : 0
            label: rail.updateLabel
            iconName: "system_update"
        }
        Item { Layout.fillHeight: true }
    }
}
