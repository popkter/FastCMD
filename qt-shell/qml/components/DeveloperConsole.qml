pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import FastCmd.Terminal 1.0
import "../theme"

Item {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root
    required property var controller
    required property var parentWindow
    signal createScriptRequested(string command, string kind)
    signal toastRequested(string message, bool error)
    property bool tabsInTitleBar: false
    property var createTitleBarTab: null
    property bool altHeld: false
    property bool shortcutsEnabled: true
    readonly property bool overlayVisible: terminalContextMenu.visible
        || horizontalTabBar.overlayVisible || verticalTabBar.overlayVisible
    property TerminalTabLayoutTransition tabLayoutTransition: null
    readonly property bool verticalTabs: controller.terminalTabLayout === "vertical"
    readonly property real tabLayoutProgress: tabLayoutTransition?.progress ?? (verticalTabs ? 1 : 0)
    readonly property var tabs: controller.terminalTabs
    property real pendingSidebarWidth: 0
    readonly property real sidebarWidth: Math.max(140, Math.min(360, width - 320,
        pendingSidebarWidth > 0 ? pendingSidebarWidth : controller.terminalSidebarWidth))

    readonly property bool sidebarCollapsed: !!controller.terminalSidebarCollapsed
    property real sidebarReveal: sidebarCollapsed ? 0 : 1
    readonly property real sidebarFraction: sidebarReveal * tabLayoutProgress
    Behavior on sidebarReveal {
        enabled: root.verticalTabs && !root.tabLayoutTransition?.switching && !Theme.reducedMotion
        NumberAnimation { objectName: "terminalSidebarRevealAnimation"; duration: Theme.motionStandard; easing.type: Easing.InOutCubic }
    }
    property real animatedSidebarWidth: sidebarWidth
    Behavior on animatedSidebarWidth {
        enabled: (!resizeHandle.pressed || resizeHandle.resetOnRelease) && root.sidebarReveal === 1
        NumberAnimation { duration: Theme.motionStandard; easing.type: Easing.InOutCubic }
    }
    readonly property bool holdingTerminalWidth: tabLayoutTransition?.switching ?? false
    property real heldTerminalWidth: 0
    onHoldingTerminalWidthChanged: if (holdingTerminalWidth)
        heldTerminalWidth = Math.max(0, terminalContent.width - 2 * Theme.space8)
    Shortcut { sequence: "Ctrl+B"; context: Qt.WindowShortcut; enabled: root.visible && root.verticalTabs; onActivated: { root.controller.toggleTerminalSidebar(); root.focusTerminal() } }

    readonly property bool hiddenSidebarShortcuts: root.visible && root.shortcutsEnabled
        && root.verticalTabs && root.sidebarFraction <= 0.01
    Shortcut { sequence: "Ctrl+Shift+T"; context: Qt.WindowShortcut; enabled: root.hiddenSidebarShortcuts && root.controller.canCreateTerminalTab; onActivated: { root.controller.createTerminalTab(); root.focusTerminal() } }
    Shortcut { sequence: "Ctrl+Shift+W"; context: Qt.WindowShortcut; enabled: root.hiddenSidebarShortcuts; onActivated: { root.controller.closeTerminalTab(root.controller.activeTerminalTabId); root.focusTerminal() } }
    Shortcut { sequence: "Ctrl+Tab"; context: Qt.WindowShortcut; enabled: root.hiddenSidebarShortcuts; onActivated: { root.controller.activateRelativeTerminalTab(1); root.focusTerminal() } }
    Shortcut { sequence: "Ctrl+Shift+Tab"; context: Qt.WindowShortcut; enabled: root.hiddenSidebarShortcuts; onActivated: { root.controller.activateRelativeTerminalTab(-1); root.focusTerminal() } }
    readonly property var collapsedVisibleTabs: tabs.filter(info => !(controller.terminalTabGroups || []).some(group => group.groupId === info.groupId && group.collapsed))
    Repeater {
        model: 9
        delegate: Item {
            id: collapsedNumberShortcut
            required property int index
            Shortcut {
                // All nine digits stay enabled while the sidebar is hidden so
                // unmapped digits are silently consumed and never leak an
                // ESC+digit escape sequence into PowerShell PSReadLine.
                sequence: "Alt+" + (collapsedNumberShortcut.index + 1)
                context: Qt.WindowShortcut
                enabled: root.hiddenSidebarShortcuts
                onActivated: {
                    const target = root.collapsedVisibleTabs[collapsedNumberShortcut.index]
                    if (target) {
                        root.controller.activateTerminalTab(target.tabId)
                        root.focusTerminal()
                    }
                }
            }
        }
    }

    function focusTerminal() { terminalView.forceActiveFocus() }

    function changeTabLayout(layout, fromPointer) {
        if (tabLayoutTransition)
            tabLayoutTransition.requestLayout(layout, fromPointer)
        else
            controller.setTerminalTabLayout(layout)
    }

    function createTab(pointer) {
        if (verticalTabs && verticalTabBar.visible)
            verticalTabBar.createTab(pointer)
        else if (!verticalTabs && horizontalTabBar.visible)
            horizontalTabBar.createTab(pointer)
        else if (!verticalTabs && createTitleBarTab)
            createTitleBarTab(pointer)
        else {
            controller.createTerminalTab()
            focusTerminal()
        }
    }

    function copySelectionOrInterrupt() {
        if (terminalView.hasSelection) {
            terminalView.copySelection()
            terminalView.clearSelection()
        } else {
            interruptCommand()
        }
    }
    function interruptCommand() {
        terminalView.scrollToBottom()
        root.controller.interrupt()
    }
    function pasteClipboard() { terminalView.pasteClipboard(); terminalView.forceActiveFocus() }
    function clearTerminal() { root.controller.clear(); terminalView.forceActiveFocus() }
    function syncTerminalSyntaxColors() {
        root.controller.configureTerminalSyntaxColors({
            "default": _visualPalette.terminalForeground.toString(),
            "command": _visualPalette.terminalSyntaxCommand,
            "warning": _visualPalette.terminalSyntaxWarning,
            "string": _visualPalette.terminalSyntaxString,
            "semantic": _visualPalette.terminalSyntaxSemantic,
            "operator": _visualPalette.terminalSyntaxOperator,
            "error": _visualPalette.terminalSyntaxError,
            "muted": _visualPalette.terminalMuted.toString()
        })
    }
    function setHistoryListViewEnabled(value) {
        root.controller.setPowerShellHistoryListViewEnabled(value)
        terminalView.forceActiveFocus()
    }

    Shortcut {
        sequence: "Ctrl+C"
        // Holding the copy chord must not interrupt once the selection clears.
        autoRepeat: false
        enabled: root.shortcutsEnabled && terminalView.visible && terminalView.activeFocus
        onActivated: root.copySelectionOrInterrupt()
    }
    Shortcut { sequence: "Ctrl+Shift+C"; context: Qt.WindowShortcut; enabled: root.visible && terminalView.hasSelection; onActivated: terminalView.copySelection() }
    Shortcut { sequence: "Ctrl+V"; context: Qt.WindowShortcut; enabled: root.visible; onActivated: root.pasteClipboard() }
    Shortcut { sequence: "Ctrl+Shift+V"; context: Qt.WindowShortcut; enabled: root.visible; onActivated: root.pasteClipboard() }
    Shortcut { sequence: "Ctrl+L"; context: Qt.WindowShortcut; enabled: root.visible; onActivated: root.clearTerminal() }

    Component.onDestruction: root.controller.terminalDetached()
    onVisibleChanged: if (visible) {
        root.syncTerminalSyntaxColors()
        root.controller.ensureStarted()
        terminalView.forceActiveFocus()
    }

    Timer {
        id: terminalSyntaxColorSync
        interval: 0
        onTriggered: root.syncTerminalSyntaxColors()
    }

    Connections {
        target: Theme
        function onDarkModeChanged() { terminalSyntaxColorSync.restart() }
        function onTerminalForegroundChanged() { terminalSyntaxColorSync.restart() }
        function onConsoleTagChanged() { terminalSyntaxColorSync.restart() }
        function onConsoleWarningChanged() { terminalSyntaxColorSync.restart() }
        function onConsoleErrorChanged() { terminalSyntaxColorSync.restart() }
        function onTerminalMutedChanged() { terminalSyntaxColorSync.restart() }
        function onSuccessChanged() { terminalSyntaxColorSync.restart() }
        function onTertiaryTextChanged() { terminalSyntaxColorSync.restart() }
        function onTealChanged() { terminalSyntaxColorSync.restart() }
    }

    Connections {
        target: root.controller
        function onTerminalData(tabId, data) { terminalView.feed(tabId, data) }
        function onTerminalSnapshotData(tabId, data) { terminalView.feed(tabId, data) }
        function onTerminalResetRequested(tabId) { terminalView.resetSession(tabId) }
        function onTerminalSessionRemoved(tabId) { terminalView.removeSession(tabId) }
    }

    component InlineTerminalAction: PrimaryButton {
        captionAction: true
        showHoverTips: compact
        implicitHeight: Theme.captionActionHeight
        Layout.preferredWidth: compact ? Theme.captionActionHeight : implicitWidth
        glyphSize: 20
        labelFontSize: Theme.fontSupporting
        labelFontWeight: Font.Normal
        horizontalPadding: Theme.space8
        contentSpacing: 6
        radius: Theme.radiusSmall
        border.width: 0
        color: "transparent"
        foregroundColor: _visualPalette.textPrimary
        Accessible.role: Accessible.Button
        Accessible.onPressAction: if (enabled) clicked()
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        Rectangle {
            objectName: "terminalMaterialSurface"
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: Theme.radiusMedium
            color: root.verticalTabs || _visualPalette.glassMode ? "transparent" : _visualPalette.terminalBackground
            GlassSurface {
                anchors.fill: parent; cornerRadius: parent.radius; z: -0.5
                visible: _visualPalette.glassMode && !root.verticalTabs
            }
            clip: true

            ColumnLayout {
                anchors.fill: parent
                spacing: 0

                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: Theme.navigationRailWidth
                    id: inlineTopBar
                    objectName: "inlineTerminalTopBar"
                    visible: !root.tabsInTitleBar
                    clip: true

                    TerminalTabBar {
                        id: horizontalTabBar
                        objectName: "inlineTerminalHorizontalTabs"
                        visible: !root.verticalTabs
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: Theme.space8
                        anchors.rightMargin: Theme.space8
                        anchors.verticalCenter: parent.verticalCenter
                        height: Theme.captionActionHeight
                        inTitleBar: true
                        showStripControls: true
                        controller: root.controller
                        tabLayoutTransition: root.tabLayoutTransition
                        altHeld: root.altHeld
                        shortcutsAllowed: root.shortcutsEnabled
                        onTerminalFocusRequested: root.focusTerminal()
                        onToastRequested: function(msg, err) { root.toastRequested(msg, err) }
                    }

                    RowLayout {
                        id: inlineVerticalActions
                        objectName: "inlineTerminalVerticalActions"
                        readonly property string activePath: root.controller?.activeTerminalDirectory || ""
                        visible: root.verticalTabs
                        anchors.left: parent.left
                        anchors.leftMargin: Theme.space4
                        anchors.verticalCenter: parent.verticalCenter
                        height: Theme.captionActionHeight
                        spacing: 4

                        InlineTerminalAction {
                            id: sidebarToggle
                            objectName: "inlineToggleTerminalSidebar"
                            compact: inlineTopBar.width < 410
                            text: root.sidebarCollapsed ? "展开侧栏" : "收起侧栏"
                            Accessible.name: text + " (Ctrl+B)"
                            iconName: "keyboard_double_arrow_right"
                            iconComponent: Component {
                                MaterialIcon {
                                    icon: "keyboard_double_arrow_right"
                                    iconSize: sidebarToggle.glyphSize
                                    color: sidebarToggle.contentColor
                                    rotation: root.sidebarCollapsed ? 0 : 180
                                    Behavior on rotation { NumberAnimation { duration: Theme.motionStandard; easing.type: Easing.InOutCubic } }
                                }
                            }
                            onClicked: { root.controller.toggleTerminalSidebar(); root.focusTerminal() }
                        }
                        InlineTerminalAction {
                            objectName: "inlineNewTerminal"
                            compact: inlineTopBar.width < 410
                            iconName: "add"
                            text: "新建终端"
                            Accessible.name: "新建终端 (Ctrl+Shift+T)"
                            enabled: !!root.controller?.canCreateTerminalTab
                            onClicked: root.createTab(pointerActivating)
                        }
                        InlineTerminalAction {
                            id: switchTerminalLayout
                            objectName: "inlineSwitchTerminalLayout"
                            compact: inlineTopBar.width < 410
                            iconName: ""
                            iconComponent: Component {
                                Item {
                                    width: switchTerminalLayout.glyphSize
                                    height: width
                                    Rectangle {
                                        anchors.centerIn: parent
                                        width: parent.width - 3
                                        height: parent.height - 6
                                        radius: 2.5
                                        color: "transparent"
                                        border.width: 1.5
                                        border.color: switchTerminalLayout.contentColor
                                        Rectangle {
                                            x: 1.5
                                            y: 1.5
                                            width: parent.width - 3
                                            height: 4
                                            radius: 1
                                            color: Qt.alpha(switchTerminalLayout.contentColor, 0.35)
                                        }
                                        Rectangle {
                                            objectName: "layoutIconHorizontalBar"
                                            x: 1
                                            y: 5.5
                                            width: parent.width - 2
                                            height: 1.5
                                            color: switchTerminalLayout.contentColor
                                        }
                                    }
                                }
                            }
                            text: "水平标签"
                            Accessible.name: "切换为水平标签栏"
                            onClicked: root.changeTabLayout("horizontal", pointerActivating)
                        }
                        InlineTerminalAction {
                            objectName: "inlineOpenTerminalExplorer"
                            compact: inlineTopBar.width < 410
                            iconName: "open_in_new"
                            text: "打开目录"
                            Accessible.name: "在文件管理器中打开当前路径"
                            enabled: inlineVerticalActions.activePath.length > 0
                            onClicked: {
                                const path = inlineVerticalActions.activePath
                                if (!root.controller.openDirectoryInExplorer(path))
                                    root.toastRequested("无法打开目录：" + path, true)
                                root.focusTerminal()
                            }
                        }
                    }

                    Rectangle {
                        visible: !root.verticalTabs
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: Theme.borderWidthThin
                        color: _visualPalette.terminalTabDivider
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 0

                    TerminalTabBar {
                        id: verticalTabBar
                        objectName: "verticalTerminalTabs"
                        Layout.minimumWidth: 0
                        Layout.preferredWidth: root.animatedSidebarWidth * root.sidebarFraction
                        opacity: root.sidebarReveal * Math.min(1, 0.55 + root.tabLayoutProgress)
                        clip: true
                        Layout.fillHeight: true
                        visible: root.sidebarFraction > 0
                        enabled: root.verticalTabs
                        vertical: true
                        stableVerticalWidth: root.animatedSidebarWidth
                        controller: root.controller
                        tabLayoutTransition: root.tabLayoutTransition
                        retainTabItems: root.visible && !!root.tabLayoutTransition
                        altHeld: root.altHeld
                        // Strictly disjoint from hiddenSidebarShortcuts at every
                        // animation frame: while the sidebar reveal is below
                        // 1% the DeveloperConsole owns Alt+1..9, never both.
                        shortcutsAllowed: root.shortcutsEnabled && root.sidebarFraction > 0.01
                        onTerminalFocusRequested: root.focusTerminal()
                        Rectangle {
                            objectName: "terminalSidebarSurface"
                            anchors.fill: parent
                            z: -1
                            radius: Theme.radiusMedium
                            color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainerLow
                            border.width: 0
                            GlassSurface {
                                anchors.fill: parent; cornerRadius: parent.radius
                            }
                        }
                    }

                    Item {
                        objectName: "terminalSidebarDivider"
                        Layout.minimumWidth: 0
                        Layout.preferredWidth: 10 * root.sidebarFraction
                        opacity: root.sidebarFraction
                        Layout.fillHeight: true
                        visible: root.sidebarFraction > 0
                        enabled: root.verticalTabs
                        Rectangle {
                            objectName: "terminalSidebarGrip"
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.verticalCenter: parent.verticalCenter
                            readonly property bool engaged: resizeHandle.containsMouse || resizeHandle.pressed
                            width: engaged ? 3 : 1
                            height: engaged ? 48 : 36
                            radius: width / 2
                            opacity: engaged ? 1 : 0.7
                            color: resizeHandle.pressed ? _visualPalette.primary : engaged ? _visualPalette.primaryText : _visualPalette.outlineVariant
                            Behavior on width { NumberAnimation { duration: Theme.motionFast; easing.type: Easing.OutCubic } }
                            Behavior on height { NumberAnimation { duration: Theme.motionFast; easing.type: Easing.OutCubic } }
                            Behavior on opacity { NumberAnimation { duration: Theme.motionFast; easing.type: Easing.OutCubic } }
                            Behavior on color { ColorAnimation { duration: Theme.motionFast; easing.type: Easing.OutCubic } }
                        }
                        MouseArea {
                            id: resizeHandle
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.SplitHCursor
                            property real startX: 0
                            property real startWidth: 0
                            property bool resetOnRelease: false
                            onPressed: function(mouse) {
                                startX = mapToItem(root, mouse.x, mouse.y).x
                                startWidth = root.animatedSidebarWidth
                                resetOnRelease = false
                            }
                            onPositionChanged: function(mouse) {
                                if (pressed && !resetOnRelease)
                                    root.pendingSidebarWidth = Math.max(140, Math.min(360,
                                        root.width - 320, startWidth + mapToItem(root, mouse.x, mouse.y).x - startX))
                            }
                            onReleased: {
                                root.controller.setTerminalSidebarWidth(resetOnRelease ? 216 : Math.round(root.sidebarWidth))
                                root.pendingSidebarWidth = 0
                            }
                            onDoubleClicked: {
                                resetOnRelease = true
                                root.pendingSidebarWidth = 0
                                root.controller.setTerminalSidebarWidth(216)
                            }
                            onCanceled: root.pendingSidebarWidth = 0
                        }
                    }

                    Rectangle {
                        id: terminalContent
                        objectName: "terminalContentSurface"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Theme.radiusMedium
                        clip: root.holdingTerminalWidth
                        color: root.verticalTabs && !_visualPalette.glassMode
                            ? _visualPalette.terminalBackground : "transparent"
                        border.width: 0
                        GlassSurface {
                            anchors.fill: parent; cornerRadius: parent.radius; z: -0.5
                            visible: _visualPalette.glassMode && root.verticalTabs
                        }

                        MouseArea {
                            anchors.fill: parent
                            visible: root.tabs.length === 0
                            acceptedButtons: Qt.RightButton
                            onClicked: function(mouse) { terminalContextMenu.popupFromPointer(this, mouse.x, mouse.y) }
                        }

                        TerminalView {
                            id: terminalView
                            objectName: "terminalView"
                            visible: root.tabs.length > 0
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            anchors.leftMargin: Theme.space8
                            anchors.topMargin: Theme.space8
                            anchors.bottomMargin: 10
                            // Move and clip the viewport during the handoff. Resize the PTY at rest.
                            width: root.holdingTerminalWidth ? root.heldTerminalWidth
                                : Math.max(0, parent.width - 2 * Theme.space8)
                            sessionId: root.controller.activeTerminalTabId
                            // Paint only terminal ink over the content glass
                            // surface, including the padding around the viewport.
                            fillColor: _visualPalette.glassMode
                                ? Qt.rgba(_visualPalette.terminalBackground.r, _visualPalette.terminalBackground.g,
                                          _visualPalette.terminalBackground.b, 0)
                                : _visualPalette.terminalBackground
                            foregroundColor: _visualPalette.terminalForeground
                            selectionColor: _visualPalette.terminalSelection
                            historySelectionColor: _visualPalette.terminalHistorySelection
                            fontSize: Theme.fontBody
                            focus: true
                            Accessible.role: Accessible.EditableText
                            Accessible.name: "开发者终端"
                            Component.onCompleted: {
                                root.syncTerminalSyntaxColors()
                                root.controller.terminalReady()
                                forceActiveFocus()
                            }
                            onInputGenerated: function(tabId, data) { root.controller.writeInputToTab(tabId, data) }
                            onTerminalSizeChanged: function(columns, rows) { root.controller.resizeTerminal(columns, rows) }
                            onTerminalTitleChanged: function(tabId, title) { root.controller.updateTerminalTitle(tabId, title) }
                            onContextMenuRequested: function(x, y) { terminalContextMenu.popupFromPointer(terminalView, x, y) }
                        }

                        ColumnLayout {
                            anchors.centerIn: parent
                            width: Math.min(360, parent.width - Theme.space32)
                            visible: root.tabs.length === 0
                            spacing: Theme.space16
                            MaterialIcon {
                                Layout.alignment: Qt.AlignHCenter
                                icon: "terminal"; iconSize: 40; color: _visualPalette.terminalMuted
                            }
                            Text {
                                Layout.fillWidth: true
                                text: "没有打开的终端"
                                color: _visualPalette.terminalForeground; font.pixelSize: Theme.fontSectionTitle
                                horizontalAlignment: Text.AlignHCenter
                            }
                            Text {
                                Layout.fillWidth: true
                                text: "可以前往设置管理插件，或新建终端继续使用。"
                                color: _visualPalette.terminalMuted; font.pixelSize: Theme.fontBody
                                horizontalAlignment: Text.AlignHCenter; wrapMode: Text.Wrap
                            }
                            PrimaryButton {
                                Layout.alignment: Qt.AlignHCenter
                                text: "新建终端"; iconName: "add"
                                onClicked: root.createTab(pointerActivating)
                            }
                        }

                        DropArea {
                            id: terminalPathDropArea
                            enabled: root.tabs.length > 0
                            anchors.fill: terminalView
                            z: 2
                            onEntered: function(drag) {
                                drag.accepted = drag.hasUrls
                                    && root.controller.formatDroppedPaths(drag.urls).length > 0
                            }
                            onDropped: function(drop) {
                                if (!drop.hasUrls)
                                    return
                                var text = root.controller.formatDroppedPaths(drop.urls)
                                if (!text.length)
                                    return
                                terminalView.pasteText(text)
                                drop.accepted = true
                                terminalView.forceActiveFocus()
                            }

                            Rectangle {
                                anchors.fill: parent
                                visible: terminalPathDropArea.containsDrag
                                radius: Theme.radiusSmall
                                color: _visualPalette.terminalDropHighlight
                                border.color: _visualPalette.primary
                                border.width: 2

                                Text {
                                    anchors.centerIn: parent
                                    text: "释放以插入路径"
                                    color: _visualPalette.terminalForeground
                                    font.pixelSize: Theme.fontButton
                                    font.weight: Font.DemiBold
                                }
                            }
                        }

                        ScrollBar {
                            anchors.top: terminalView.top; anchors.right: terminalView.right; anchors.bottom: terminalView.bottom
                            orientation: Qt.Vertical
                            policy: terminalView.scrollbackLineCount > 0 ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
                            size: terminalView.rows / Math.max(terminalView.rows, terminalView.rows + terminalView.scrollbackLineCount)
                            position: terminalView.scrollbackLineCount > 0 ? (terminalView.scrollbackLineCount - terminalView.scrollOffset) / (terminalView.rows + terminalView.scrollbackLineCount) : 0
                        }

                        AppMenu {
                            id: terminalContextMenu
                            objectName: "terminalContextMenu"
                            AppMenuItem { text: "复制"; enabled: terminalView.hasSelection; onTriggered: terminalView.copySelection() }
                            AppMenuItem {
                                objectName: "addSelectionToCustomScript"
                                text: "添加到自定义脚本"
                                enabled: terminalView.hasSelection
                                onTriggered: {
                                    var command = terminalView.selectionText()
                                    if (command.trim().length > 0)
                                        root.createScriptRequested(command,
                                            Qt.platform.os === "windows" ? "powershell" : "bash")
                                }
                            }
                            AppMenuItem { text: "粘贴"; onTriggered: root.pasteClipboard() }
                            AppMenuItem { text: "全选"; onTriggered: terminalView.selectAll() }
                            AppMenuItem { text: "清屏"; onTriggered: root.clearTerminal() }
                            AppMenuItem { text: "重启终端"; onTriggered: root.controller.restart() }
                            AppMenuSeparator {}
                            PointerMenuItem {
                                objectName: "terminalTabLayoutToggle"
                                text: root.verticalTabs ? "使用水平标签栏" : "使用垂直标签栏"
                                onTriggered: {
                                    root.changeTabLayout(root.verticalTabs ? "horizontal" : "vertical", fromPointer)
                                    Qt.callLater(root.focusTerminal)
                                }
                            }
                            AppMenuSeparator {}
                            AppMenuItem {
                                visible: root.controller.terminalName === "PowerShell 7"
                                text: root.controller.powerShellHistoryListViewEnabled
                                    ? "关闭历史预测列表" : "显示历史预测列表"
                                onTriggered: root.setHistoryListViewEnabled(
                                    !root.controller.powerShellHistoryListViewEnabled)
                            }
                            AppMenuItem { text: "停止当前命令"; destructive: true; enabled: root.controller.running; onTriggered: root.interruptCommand() }
                            AppMenuItem {
                                text: "停止所有终端会话"
                                destructive: true
                                enabled: root.tabs.some(function(tab) { return tab.running })
                                onTriggered: root.controller.stop()
                            }
                        }
                    }
                }
            }
        }
    }

}
