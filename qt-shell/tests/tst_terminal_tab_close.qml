import QtQuick
import QtQuick.Window
import QtTest
import QtQuick.Layouts
import "../qml/components"
import "../qml/theme"

Item {
    id: harness
    width: 1200
    height: 400
    property var bar

    // Match the icon font registered by the desktop entry point.
    FontLoader {
        id: materialIconFont
        source: "../../resources/fonts/MaterialIconsRound-Regular.otf"
    }

    QtObject {
        id: controller
        property var terminalTabs: []
        property var terminalTabGroups: []
        property string activeTerminalTabId: "first"
        property bool canCreateTerminalTab: true
        property string closedTabId: ""
        property string terminalTabLayout: "vertical"
        property bool terminalSidebarCollapsed: false
        property int terminalSidebarWidth: 216
        property string terminalName: "PowerShell 7"
        property string activeTerminalDirectory: "D:/Code/FastCmd"
        property string openedDirectory: ""
        property int openDirectoryCalls: 0
        property bool openDirectoryResult: true
        property bool powerShellHistoryListViewEnabled: false
        property bool running: true
        signal terminalData(string tabId, string data)
        signal terminalSnapshotData(string tabId, string data)
        signal terminalResetRequested(string tabId)
        signal terminalSessionRemoved(string tabId)
        function setTerminalTabLayout(layout) { terminalTabLayout = layout }
        function setTerminalSidebarWidth(width) { terminalSidebarWidth = width }
        function toggleTerminalSidebar() { terminalSidebarCollapsed = !terminalSidebarCollapsed }
        function openDirectoryInExplorer(path) {
            openedDirectory = path
            ++openDirectoryCalls
            return openDirectoryResult
        }
        function configureTerminalSyntaxColors(colors) {}
        function ensureStarted() {}
        function terminalReady() {}
        function terminalDetached() {}
        property int createdTabs: 0
        property string createdInGroup: ""
        property string toggledGroup: ""
        property bool appendOnCreate: false
        function createTerminalTab() {
            ++createdTabs
            if (appendOnCreate) {
                activeTerminalTabId = "new" + createdTabs
                terminalTabs = terminalTabs.map(tab => Object.assign({}, tab, { active: false })).concat([
                    { tabId: activeTerminalTabId, title: "New terminal", groupId: "", active: true }
                ])
            }
            return true
        }
        function createTerminalTabInGroup(groupId) { createdInGroup = groupId; return true }
        function toggleTerminalGroup(groupId) {
            toggledGroup = groupId
            terminalTabGroups = terminalTabGroups.map(group => group.groupId === groupId
                ? Object.assign({}, group, { collapsed: !group.collapsed }) : group)
        }
        signal terminalGroupCreatedByDrop(string groupId)
        function closeTerminalTab(tabId) {
            closedTabId = tabId
            const remaining = terminalTabs.filter(tab => tab.tabId !== tabId)
            if (activeTerminalTabId === tabId)
                activeTerminalTabId = remaining[0]?.tabId ?? ""
            terminalTabs = remaining.map(tab => Object.assign({}, tab, { active: tab.tabId === activeTerminalTabId }))
            return true
        }
        function closeOtherTerminalTabs(tabId) {
            const others = terminalTabs.filter(tab => tab.tabId !== tabId)
            for (const tab of others)
                closeTerminalTab(tab.tabId)
            return true
        }
        function activateTerminalTab(tabId) { activeTerminalTabId = tabId }
        function renameTerminalTab(tabId, title) {}
    }

    Component {
        id: barComponent
        TerminalTabBar {
            width: 780
            height: vertical ? 380 : implicitHeight
        }
    }

    Component {
        id: consoleComponent
        DeveloperConsole {
            width: 780
            height: 380
            parentWindow: null
        }
    }

    Component {
        id: layoutTransitionComponent
        TerminalTabLayoutTransition {}
    }

    Component {
        id: menuComponent
        AppMenu {
            x: 20
            y: 40
            AppMenu {
                title: "将标签加入分组"
                AppMenuItem { text: "新建分组" }
            }
        }
    }

    QtObject {
        id: titleHost
        property int width: 1200
        property int titleBarHeight: 32
        property int captionControlWidth: 47
        property bool modernCaptionControls: true
        property bool active: true
        property int flags: Qt.WindowMinimizeButtonHint | Qt.WindowMaximizeButtonHint | Qt.WindowCloseButtonHint
        property int visibility: 2
        property int minimumWidth: 0
        property int maximumWidth: 16777215
        property int minimumHeight: 0
        property int maximumHeight: 16777215
        property int captionHovered: -1
        property int captionPressed: -1
        property rect titleBarActionsRect
        property rect titleBarDeviceRect
        property QtObject chromeController: QtObject {
            signal systemMenuRequested(real x, real y, bool fromPointer)
        }
    }

    Component {
        id: titleBarComponent
        WindowTitleBar {
            width: titleHost.width
            height: titleHost.titleBarHeight
            hostWindow: titleHost
            terminalController: controller
            terminalTabsVisible: true
        }
    }

    Component {
        id: projectionRail
        MainNavigationRail {
            property var titleBar: null
            height: harness.height
            activePage: ""
            presetItems: []
            property int requests: 0
            onPageRequested: pageId => {
                if (titleBar)
                    titleBar.closeDevicePopups()
                activePage = pageId
                ++requests
            }
        }
    }

    Component {
        id: projectionWorkspace
        CommandWorkspace {
            y: titleHost.titleBarHeight
            width: harness.width
            height: harness.height - y
            scrcpySelected: true
            parentWindow: harness.Window.window
            parameterValues: ({})
        }
    }

    SignalSpy {
        id: terminalFocusSpy
        target: harness.bar || null
        signalName: "terminalFocusRequested"
    }

    Component {
        id: toastSpyComponent
        SignalSpy { signalName: "toastRequested" }
    }

    TestCase {
        name: "TerminalTabClose"
        when: windowShown
        function initTestCase() {
            tryCompare(materialIconFont, "status", FontLoader.Ready)
        }
        function cleanup() {
            ThemeConfig.resetToDefault(false)
        }
        function init() {
            failOnWarning(/Binding loop/)
            titleHost.width = 1200
            controller.closedTabId = ""
            controller.createdTabs = 0
            controller.createdInGroup = ""
            controller.toggledGroup = ""
            controller.appendOnCreate = false
            controller.canCreateTerminalTab = true
            controller.activeTerminalDirectory = "D:/Code/FastCmd"
            controller.openedDirectory = ""
            controller.openDirectoryCalls = 0
            controller.openDirectoryResult = true
            controller.terminalTabGroups = []
            controller.terminalTabLayout = "vertical"
            controller.terminalSidebarCollapsed = false
            controller.terminalSidebarWidth = 216
            controller.activeTerminalTabId = "first"
            controller.terminalTabs = [
                { tabId: "first", title: "First", active: true, groupId: "" },
                { tabId: "second", title: "Second", active: false, groupId: "" }
            ]
            harness.bar = createTemporaryObject(barComponent, harness, { controller: controller })
            terminalFocusSpy.clear()
        }
        function test_selectionIndicator_data() {
            return [{ tag: "horizontal", vertical: false }, { tag: "vertical", vertical: true }]
        }
        function test_selectionIndicator(data) {
            const bar = harness.bar
            bar.vertical = data.vertical
            const tabs = controller.terminalTabs
            controller.terminalTabGroups = [{ groupId: "work", title: "Work", color: "blue", collapsed: false }]
            controller.terminalTabs = Qt.binding(() => tabs.map(tab => Object.assign({}, tab, {
                active: tab.tabId === controller.activeTerminalTabId,
                groupId: tab.tabId === "second" ? "work" : ""
            })))
            waitForRendering(bar)
            const marker = findChild(bar, "terminalTabSelectionBackground")
            const first = findChild(bar, "terminalTab_first")
            const second = findChild(bar, "terminalTab_second")
            verify(marker && first && second)
            tryCompare(marker, "_visualRect", first.stripRect)
            compare(marker.currentItem, first)
            compare(marker.color, bar.selectedBackground)

            mouseClick(second, second.width / 2, second.height / 2)
            compare(controller.activeTerminalTabId, "second")
            compare(marker.currentItem, second)
            const axis = data.vertical ? "y" : "x"
            verify(marker._visualRect[axis] < second.stripRect[axis])
            tryVerify(() => marker._visualRect[axis] > first.stripRect[axis]
                && marker._visualRect[axis] < second.stripRect[axis])
            const mapped = marker.mapToItem(marker.parent, Qt.rect(0, 0, marker.width, marker.height))
            fuzzyCompare(mapped.x, marker._visualRect.x, 0.1)
            fuzzyCompare(mapped.y, marker._visualRect.y, 0.1)
            fuzzyCompare(mapped.width, marker._visualRect.width, 0.1)

            mouseClick(first, first.width / 2, first.height / 2)
            compare(controller.activeTerminalTabId, "first")
            verify(marker._visualRect[axis] > first.stripRect[axis] && marker._visualRect[axis] <= second.stripRect[axis])
            tryCompare(marker, "_visualRect", first.stripRect)

            controller.activateTerminalTab("second")
            compare(marker._visualRect, second.stripRect)

            controller.terminalTabGroups = [{ groupId: "work", title: "Work", color: "blue", collapsed: true }]
            tryCompare(marker, "visible", false)
        }

        function test_groupReveal_data() {
            return [{ tag: "horizontal", vertical: false }, { tag: "vertical", vertical: true }]
        }
        function test_groupReveal(data) {
            const bar = harness.bar
            bar.vertical = data.vertical
            controller.activeTerminalTabId = "second"
            controller.terminalTabGroups = [
                { groupId: "work", title: "Work", color: "blue", active: true, collapsed: true },
                { groupId: "next", title: "Next", color: "green", collapsed: false }
            ]
            controller.terminalTabs = [
                { tabId: "first", title: "First", groupId: "work" },
                { tabId: "second", title: "Second", groupId: "work", active: true },
                { tabId: "third", title: "Third", groupId: "next" }
            ]
            waitForRendering(bar)
            const header = findChild(bar, "terminalGroup_work")
            const next = findChild(bar, "terminalGroup_next")
            const first = findChild(bar, "terminalTab_first")
            const active = findChild(bar, "terminalTab_second")
            const marker = findChild(bar, "terminalTabSelectionBackground")
            const axis = data.vertical ? "y" : "x"
            const size = data.vertical ? "height" : "width"
            const position = () => next.mapToItem(bar, 0, 0)[axis]
            const closed = position()
            const toggle = () => mouseClick(header, 10, header.height / 2)
            verify(header.collapsedActive && !marker.visible)

            toggle()
            compare(controller.terminalTabGroups[0].collapsed, false)
            tryVerify(() => first.parent.clip && first.parent[size] > 1
                && first.parent[size] < first[size] - 1 && position() > closed)
            verify(!active.visible && header.collapsedActive)
            const interrupted = position()
            toggle()
            compare(controller.terminalTabGroups[0].collapsed, true)
            verify(Math.abs(position() - interrupted) < first[size] / 2)
            tryVerify(() => bar._groupTransition === null)
            tryVerify(() => Math.abs(position() - closed) < 0.1)

            toggle()
            tryVerify(() => bar._groupTransition === null)
            const opened = position()
            verify(opened > closed + first[size])
            compare(marker.currentItem, active)
            verify(!header.collapsedActive && marker.visible)

            // The selected tab can be partially clipped for only one or two frames.
            // Observe the marker's size changes even between QtTest's polls.
            let partialSelection = false
            const recordSelection = () => {
                const extent = marker.targetRect[size]
                if (marker.currentItem === active && extent > 0 && extent < active[size])
                    partialSelection = true
            }
            marker.targetRectChanged.connect(recordSelection)
            try {
                toggle()
                tryVerify(() => bar._groupTransition === null)
            } finally {
                marker.targetRectChanged.disconnect(recordSelection)
            }
            verify(partialSelection)
            tryVerify(() => Math.abs(position() - closed) < 0.1)
            compare(controller.activeTerminalTabId, "second")
            verify(header.collapsedActive && !marker.visible)
        }

        function test_groupRevealOverflowAndReducedMotion() {
            const bar = harness.bar
            bar.width = 470
            controller.terminalTabGroups = [{ groupId: "work", title: "Work", color: "blue", collapsed: true }]
            controller.terminalTabs = [{ tabId: "first", title: "First", active: true }, ...[1, 2, 3].map(index =>
                ({ tabId: "work" + index, title: "Work " + index, groupId: "work" }))]
            waitForRendering(bar)
            const flick = findChild(bar, "terminalTabFlick")
            compare(bar.tabsOverflowing, false)
            bar.toggleGroup("work", true)
            tryVerify(() => bar.bumperReservation > 0 && bar.bumperReservation < bar.scrollButtonWidth)
            tryVerify(() => bar._groupTransition === null)
            verify(bar.tabsOverflowing)
            flick.contentX = 35
            bar.toggleGroup("work", true)
            tryVerify(() => bar.groupRevealExtent < 3 * bar.groupTabStride && bar._groupTransition)
            compare(flick.contentX, 35)
            tryVerify(() => bar._groupTransition === null)
            compare(flick.contentX, 0)

            const original = Theme.motionPreferences
            const preferences = Qt.createQmlObject('import QtQuick; QtObject { property bool reducedMotion: true }', harness)
            Theme.motionPreferences = preferences
            try {
                bar.toggleGroup("work", true)
                compare(bar._groupTransition, null)
                verify(findChild(bar, "terminalTab_work3").visible)
            } finally {
                Theme.motionPreferences = original
                preferences.destroy()
            }
        }

        function test_tabLifecycleMotion_data() {
            return [{ tag: "horizontal", vertical: false }, { tag: "vertical", vertical: true }]
        }
        function test_tabLifecycleMotion(data) {
            bar.vertical = data.vertical
            controller.appendOnCreate = true
            const flick = findChild(bar, "terminalTabFlick")
            const marker = findChild(bar, "terminalTabSelectionBackground")
            waitForRendering(bar)

            if (data.vertical)
                mouseDoubleClickSequence(flick, flick.width / 2, flick.height - 10)
            else
                mouseClick(findChild(bar, "terminalTabAddButton"))
            const added = findChild(bar, "terminalTab_new1")
            verify(added)
            compare(controller.activeTerminalTabId, "new1")
            compare(terminalFocusSpy.count, 1)
            verify(added.opacity < 1)
            verify(added.transition.offset > 0)
            tryCompare(added, "opacity", 1)
            tryCompare(marker, "_visualRect", added.stripRect)

            const first = findChild(bar, "terminalTab_first")
            const second = findChild(bar, "terminalTab_second")
            const along = rect => data.vertical ? rect.y : rect.x
            const oldSecond = along(second.stripRect)
            const oldActive = along(added.stripRect)
            const closed = along(first.stripRect)
            mouseClick(first, 18, first.height / 2, Qt.MiddleButton)
            compare(controller.closedTabId, "first")
            compare(terminalFocusSpy.count, 2)
            compare(controller.activeTerminalTabId, "new1")
            const departure = findChild(bar, "terminalTabDeparture_first")
            verify(departure && departure.opacity > 0 && !departure.enabled)
            const newSecond = findChild(bar, "terminalTab_second")
            const newActive = findChild(bar, "terminalTab_new1")
            fuzzyCompare(along(newSecond.visualStripRect), oldSecond, 1)
            fuzzyCompare(along(marker._visualRect), oldActive, 1)
            compare(marker._visualRect, newActive.visualStripRect)
            tryVerify(() => along(newSecond.visualStripRect) < oldSecond)
            tryCompare(newSecond.transition, "offset", 0)
            tryCompare(marker, "_visualRect", newActive.stripRect)
            tryVerify(() => !findChild(bar, "terminalTabDeparture_first"))
            fuzzyCompare(along(newSecond.stripRect), closed, 1)

            const close = findChild(newActive, "terminalTabClose_new1")
            mouseMove(close, close.width / 2, close.height / 2)
            mouseClick(close)
            compare(controller.activeTerminalTabId, "second")
            compare(terminalFocusSpy.count, 3)
            compare(marker.currentItem, findChild(bar, "terminalTab_second"))
            verify(along(marker._visualRect) > along(marker.currentItem.stripRect))
            tryCompare(marker, "_visualRect", marker.currentItem.stripRect)
        }

        function test_tabCloseWidthStaysStableWhilePointerIsOverStrip() {
            bar.width = 445
            controller.terminalTabs = controller.terminalTabs.concat([
                { tabId: "third", title: "Third", groupId: "", active: false }
            ])
            waitForRendering(bar)
            const first = findChild(bar, "terminalTab_first")
            const previousWidth = first.width
            mouseMove(first, 18, first.height / 2)
            mouseClick(first, 18, first.height / 2, Qt.MiddleButton)
            compare(controller.closedTabId, "first")
            const next = findChild(bar, "terminalTab_second")
            compare(next.width, previousWidth)
            tryCompare(next.transition, "offset", 0)
            mouseMove(harness, harness.width - 1, harness.height - 1)
            tryVerify(() => next.width > previousWidth)
        }

        function test_tabLifecycleRespectsReducedMotionAndKeyboard() {
            const preferences = Qt.createQmlObject('import QtQuick; QtObject { property bool reducedMotion: true }', harness)
            const original = Theme.motionPreferences
            Theme.motionPreferences = preferences
            try {
                controller.appendOnCreate = true
                waitForRendering(bar)
                mouseClick(findChild(bar, "terminalTabAddButton"))
                const added = findChild(bar, "terminalTab_new1")
                verify(added)
                compare(added.opacity, 1)
                compare(added.transition.offset, 0)
                waitForRendering(bar)
                const close = findChild(added, "terminalTabClose_new1")
                mouseMove(close, close.width / 2, close.height / 2)
                tryCompare(close, "enabled", true)
                mouseClick(close)
                compare(controller.closedTabId, "new1")
                verify(!findChild(bar, "terminalTabDeparture_new1"))

                preferences.reducedMotion = false
                const hostWindow = bar.Window.window
                hostWindow.requestActivate()
                tryCompare(hostWindow, "active", true)
                bar.forceActiveFocus()
                keyClick(Qt.Key_T, Qt.ControlModifier | Qt.ShiftModifier)
                const keyboardTab = findChild(bar, "terminalTab_new2")
                verify(keyboardTab)
                compare(keyboardTab.opacity, 1)
                compare(keyboardTab.transition.offset, 0)
                keyClick(Qt.Key_W, Qt.ControlModifier | Qt.ShiftModifier)
                compare(controller.closedTabId, "new2")
                verify(!findChild(bar, "terminalTabDeparture_new2"))
            } finally {
                Theme.motionPreferences = original
                preferences.destroy()
            }
        }

        function test_batchCloseUsesOneLayoutTransition() {
            controller.terminalTabs = controller.terminalTabs.concat([
                { tabId: "third", title: "Third", groupId: "", active: false },
                { tabId: "fourth", title: "Fourth", groupId: "", active: false }
            ])
            waitForRendering(bar)
            const third = findChild(bar, "terminalTab_third")
            mouseClick(third, third.width / 2, third.height / 2, Qt.RightButton)
            const menu = findChild(bar, "terminalTabContextMenu")
            const closeOthers = findChild(menu.contentItem, "terminalCloseOtherTabs")
            tryCompare(menu, "opened", true)
            mouseClick(closeOthers)
            compare(controller.terminalTabs.length, 1)
            compare(controller.activeTerminalTabId, "third")
            const remaining = findChild(bar, "terminalTab_third")
            const marker = findChild(bar, "terminalTabSelectionBackground")
            verify(remaining.transition.offset > 0)
            verify(findChild(bar, "terminalTabDeparture_first"))
            verify(findChild(bar, "terminalTabDeparture_second"))
            verify(findChild(bar, "terminalTabDeparture_fourth"))
            compare(marker._visualRect, remaining.visualStripRect)
            tryCompare(remaining.transition, "offset", 0)
            tryVerify(() => !findChild(bar, "terminalTabDeparture_fourth"))
        }

        function test_secondCloseRetargetsTabsFromTheirVisiblePosition() {
            bar.vertical = true
            controller.terminalTabs = controller.terminalTabs.concat([
                { tabId: "third", title: "Third", groupId: "", active: false }
            ])
            waitForRendering(bar)
            const first = findChild(bar, "terminalTab_first")
            mouseClick(first, 18, first.height / 2, Qt.MiddleButton)
            const second = findChild(bar, "terminalTab_second")
            const third = findChild(bar, "terminalTab_third")
            verify(second.transition.offset > 0)
            const previousY = third.visualStripRect.y
            mouseClick(second, 18, second.height / 2, Qt.MiddleButton)
            compare(controller.activeTerminalTabId, "third")
            compare(controller.terminalTabs.length, 1)
            const remaining = findChild(bar, "terminalTab_third")
            fuzzyCompare(remaining.visualStripRect.y, previousY, Theme.space4)
            const marker = findChild(bar, "terminalTabSelectionBackground")
            tryCompare(remaining.transition, "offset", 0)
            tryCompare(marker, "_visualRect", remaining.stripRect)
        }

        function test_groupDialogsAnimateWithImmediateNameFocus() {
            const group = { groupId: "work", title: "Work", color: "blue", collapsed: false }
            controller.terminalTabGroups = [group]
            const editor = findChild(bar, "terminalGroupEditor")
            const nameField = findChild(editor.contentItem, "terminalGroupName")
            bar.editGroup(group.groupId)
            verify(editor.visible && !editor.opened)
            verify(nameField.activeFocus)
            compare(nameField.selectedText, group.title)
            tryCompare(editor, "opened", true)
            editor.close()
            verify(editor.visible && editor.closing)
            tryCompare(editor, "visible", false)

            const confirmation = findChild(bar, "terminalGroupConfirmation")
            bar.confirmCloseGroup(group)
            verify(confirmation.visible && !confirmation.opened)
            tryCompare(confirmation, "opened", true)
            confirmation.close()
            verify(confirmation.visible && confirmation.closing)
            tryCompare(confirmation, "visible", false)
        }

        function test_titleBarTerminalGroupOverlay() {
            harness.bar.visible = false
            controller.terminalTabLayout = "horizontal"
            controller.terminalTabGroups = [{ groupId: "work", title: "Work", color: "blue", collapsed: false }]
            controller.terminalTabs = [{ tabId: "first", title: "First", active: true, groupId: "work" }]
            const title = createTemporaryObject(titleBarComponent, harness, { workspaceSplitX: 320 })
            verify(waitForPolish(harness.Window.window))
            const strip = findChild(title, "titleBarTerminalTabs").item
            const group = findChild(strip, "terminalGroup_work")
            const menu = findChild(strip, "terminalGroupContextMenu")
            compare(title.terminalOverlayVisible, false)
            mouseClick(group, 10, group.height / 2, Qt.RightButton)
            tryCompare(menu, "opened", true)
            compare(title.terminalOverlayVisible, true)
            mouseClick(findChild(menu.contentItem, "confirmCloseTerminalGroup"))
            const dialog = findChild(strip, "terminalGroupConfirmation")
            tryCompare(dialog, "opened", true)
            compare(menu.visible, false)
            compare(title.terminalOverlayVisible, true)
            dialog.close()
            tryCompare(title, "terminalOverlayVisible", false)
        }

        function test_titleBarSystemMenuAnimatesOnlyForPointer() {
            const titleBar = createTemporaryObject(titleBarComponent, harness)
            verify(titleBar)
            const menu = findChild(titleBar, "windowSystemMenu")
            verify(menu)
            titleHost.chromeController.systemMenuRequested(24, 36, true)
            verify(menu.visible && !menu.opened)
            compare(menu.opacity, 0)
            tryCompare(menu, "opened", true)
            menu.close()
            verify(!menu.visible)
            titleHost.chromeController.systemMenuRequested(24, 36, false)
            verify(menu.opened)
            compare(menu.opacity, 1)
            menu.close()
        }

        function test_nestedSubmenuTheme_data() {
            return [
                { tag: "light", theme: "material3", dark: false },
                { tag: "dark", theme: "material3", dark: true },
                { tag: "glass-light", theme: "glass", dark: false },
                { tag: "glass-dark", theme: "glass", dark: true }
            ]
        }
        function test_nestedSubmenuTheme(data) {
            bar.visible = false
            let config = ThemeConfig.defaultConfig
            if (data.theme === "glass") {
                const xhr = new XMLHttpRequest()
                xhr.open("GET", Qt.resolvedUrl("../qml/theme/configs/glass.json"), false)
                xhr.send()
                verify(xhr.status === 200 || xhr.status === 0)
                config = JSON.parse(xhr.responseText)
            }
            verify(ThemeConfig.applyTheme(data.theme, data.dark, config))
            const menu = createTemporaryObject(menuComponent, harness)
            verify(menu)
            menu.open()
            tryCompare(menu, "opened", true)
            const item = menu.itemAt(0)
            verify(item instanceof AppMenuItem)
            compare(item.subMenu, menu.menuAt(0))
            menu.currentIndex = 0
            tryCompare(item, "highlighted", true)
            compare(item.background.color, item._visualPalette.popupHover)
            compare(item.background.radius, Theme.radiusSmall)
            verify(item.arrow.visible)
            compare(item.arrow.icon, "chevron_right")
            compare(item.rightPadding, Theme.space32)
            verify(item.contentItem.x + item.contentItem.width <= item.arrow.x)
            menu.close()
        }
        function test_titleBarLayoutActions_data() {
            return [
                { tag: "horizontal-wide", layout: "horizontal", width: 1200, compact: true },
                { tag: "horizontal-narrow", layout: "horizontal", width: 800, compact: true },
                { tag: "vertical-wide", layout: "vertical", width: 1200, compact: false },
                { tag: "vertical-narrow", layout: "vertical", width: 800, compact: true }
            ]
        }
        function test_titleBarLayoutActions(data) {
            bar.visible = false
            controller.terminalTabLayout = data.layout
            titleHost.width = data.width
            const titleBar = createTemporaryObject(titleBarComponent, harness)
            verify(titleBar)
            waitForRendering(titleBar)
            const actions = findChild(titleBar, "titleBarTerminalActions")
            const actionButtons = findChild(titleBar, "terminalActionButtons")
            const loader = findChild(titleBar, "titleBarTerminalTabs")
            const divider = findChild(titleBar, "terminalTabsDivider")
            verify(actions && actionButtons && loader && divider)
            compare(actions.x, titleHost.titleBarHeight)
            compare(actions.height, 28)
            compare(actionButtons.visible, data.layout === "vertical")
            compare(loader.visible, data.layout === "horizontal")
            compare(divider.visible, false)
            const names = ["titleBarToggleTerminalSidebar", "titleBarNewTerminal",
                "titleBarSwitchTerminalLayout", "titleBarOpenTerminalExplorer"]
            const labels = ["收起侧栏", "新建终端", "水平标签", "打开目录"]
            for (let i = 0; i < names.length; ++i) {
                const button = findChild(titleBar, names[i])
                verify(button)
                compare(button.visible, data.layout === "vertical")
                if (data.layout !== "vertical")
                    continue
                compare(button.compact, data.compact)
                compare(button.showHoverTips, data.compact)
                compare(button.text, labels[i])
                compare(button.glyphSize, 20)
                compare(button.labelFontSize, Theme.fontSupporting)
                compare(button.height, 28)
                compare(button.radius, Theme.radiusSmall)
                compare(button.horizontalPadding, 8)
                if (i > 0) {
                    const previous = findChild(titleBar, names[i - 1])
                    verify(button.x >= previous.x + previous.width)
                }
                if (data.compact)
                    compare(button.width, 28)
                else
                    verify(button.width > 28)
                const tip = findChild(button, "primaryButtonHoverTip")
                verify(tip)
                compare(tip.available, data.compact)
                compare(tip.text, labels[i])
            }
            if (data.layout === "vertical") {
                compare(titleHost.titleBarActionsRect,
                    Qt.rect(actions.x, actions.y, actionButtons.width, actions.height))
                const switchButton = findChild(titleBar, "titleBarSwitchTerminalLayout")
                const horizontalBar = findChild(switchButton, "layoutIconHorizontalBar")
                verify(horizontalBar && horizontalBar.visible)
                compare(horizontalBar.parent.parent.width, 20)
                compare(horizontalBar.color, switchButton.contentColor)
                verify(horizontalBar.width > horizontalBar.height)
                compare(findChild(switchButton, "layoutIconVerticalBar"), null)
                mouseClick(switchButton)
                compare(controller.terminalTabLayout, "horizontal")
                tryCompare(loader, "visible", true)
                tryCompare(actionButtons, "visible", false)
            } else {
                verify(loader.item)
                compare(loader.x, 0)
                compare(loader.width, titleBar.maxTerminalBarWidth)
                compare(loader.height, 28)
                compare(loader.item.showStripControls, true)
                const trailing = findChild(loader.item, "terminalHorizontalTrailingActions")
                verify(trailing && trailing.visible)
                for (const name of ["terminalTabAddButton", "terminalSwitchVerticalButton", "terminalOpenExplorerButton"]) {
                    const button = findChild(trailing, name)
                    verify(button)
                    compare(button.glyphSize, 20)
                }
                const layoutIcon = findChild(trailing, "layoutIconVerticalBar")
                verify(layoutIcon)
                compare(layoutIcon.parent.parent.width, 20)
                compare(findChild(loader.item, "terminalTabIcon").iconSize, 20)
                compare(findChild(loader.item, "terminalTabClose_first").glyphSize, 20)
                compare(findChild(loader.item, "terminalTabScrollIcon").iconSize, 20)
                compare(titleHost.titleBarActionsRect, Qt.rect(actions.x, actions.y,
                    Math.min(titleBar.maxTerminalBarWidth, loader.item.interactiveWidth), actions.height))
                verify(titleHost.titleBarActionsRect.width < loader.width)
                const toastSpy = createTemporaryObject(toastSpyComponent, harness, { target: titleBar })
                verify(toastSpy && toastSpy.valid)
                controller.openDirectoryResult = false
                mouseClick(findChild(loader.item, "terminalOpenExplorerButton"))
                compare(controller.openedDirectory, controller.activeTerminalDirectory)
                compare(toastSpy.count, 1)
                compare(toastSpy.signalArguments[0][0], "无法打开目录：" + controller.activeTerminalDirectory)
                compare(toastSpy.signalArguments[0][1], true)
                mouseClick(findChild(loader.item, "terminalSwitchVerticalButton"))
                compare(controller.terminalTabLayout, "vertical")
                tryCompare(actionButtons, "visible", true)
                tryCompare(loader, "visible", false)
            }
        }
        function createProjectionBackend() {
            return createTemporaryQmlObject(`import QtQml; QtObject {
                signal stateChanged()
                property bool running: true
                property bool nativeVisible: false
                property bool inputBlocked: false
                property int hides: 0
                property bool scrcpyBackingActive: false
                property string scrcpyBackingImageUrl: ""
                property var scrcpyBackingRect
                property var selectedTool: ({ id: "preset.android.scrcpy", uses_android_device: true })
                property var androidDevices: [{ serial: "first" }, { serial: "other" }]
                property bool androidDeviceRefreshing: false
                property int deviceRefreshes: 0
                function refreshAndroidDevices() { ++deviceRefreshes }
                property var selectedAndroidDevice: ({ serial: "first", available: true, label: "First" })
                function updateScrcpyGeometry(x, y, w, h, visible, blocked) {
                    if (nativeVisible && !visible) ++hides
                    nativeVisible = visible
                    inputBlocked = !!blocked
                }
                property QtObject scrcpyDisplays: QtObject {
                    signal changed()
                    signal projectionRestored()
                    property string projectionState: "live"
                    property bool deviceAvailable: true
                    property string deviceSerial: "first"
                    function selectAndroidDevice(serial) { deviceSerial = serial; return true }
                    property string selectedId: "0"
                    property var displays: [{ id: "0", label: "Main" }, { id: "2", label: "HDMI" }]
                    property bool loading: false
                    property string error: ""
                    property int refreshes: 0
                    function refresh() { ++refreshes }
                    function selectDisplay(id) { selectedId = id; return true }
                    function setEnabled(enabled) {}
                }
            }`, harness)
        }
        function test_workspaceTitleBarDeviceSelectorAndNoStatusDot() {
            harness.bar.visible = false
            const backend = createProjectionBackend()
            const title = createTemporaryObject(titleBarComponent, harness, {
                terminalTabsVisible: false, workspaceCastActionsVisible: true,
                presetToolController: backend, androidBackend: backend
            })
            const actions = findChild(title, "titleBarWorkspaceCastActions")
            const toggle = findChild(actions, "titleBarWorkspaceCastToggle")
            const picker = findChild(actions, "titleBarWorkspaceDeviceSelector")
            const rotate = findChild(actions, "titleBarWorkspaceRotate")
            const lock = findChild(actions, "titleBarWorkspaceLock")
            verify(!findChild(actions, "titleBarWorkspaceRatioBadge"))
            verify(picker && picker.visible && picker.enabled)
            compare(actions.children[0], toggle)
            compare(actions.children[1], picker)
            compare(picker.controller, backend)
            compare(picker.selectionController, backend)
            verify(toggle.enabled)
            const connected = backend.selectedAndroidDevice
            backend.selectedAndroidDevice = { available: false, label: "未连接设备" }
            verify(!toggle.enabled)
            title.workspaceCastRunning = true
            verify(toggle.enabled)
            compare(picker.selectionController, backend.scrcpyDisplays)
            backend.selectedAndroidDevice = connected

            for (const width of [300, 420, 0]) {
                title.workspaceCastBarWidth = width
                verify(waitForPolish(harness.Window.window))
                compare(picker.iconOnly, false)
                verify(picker.width >= 120, "Device selector too narrow at width " + width)
                compare(picker.controlHeight, actions.height)
                compare(actions.width, width || actions.implicitWidth)
                compare(titleHost.titleBarDeviceRect, Qt.rect(actions.x, actions.y, actions.width, actions.height))
                let rightEdge = 0
                for (const control of [toggle, picker, rotate, lock]) {
                    verify(control && control.visible && control.width > 0)
                    verify(control.x >= rightEdge, control.objectName + " overlaps at width " + width)
                    rightEdge = control.x + control.width
                    verify(rightEdge <= actions.width, control.objectName + " overflows at width " + width)
                }
            }
            const controls = findChild(title, "captionControls")
            verify(titleHost.titleBarDeviceRect.x + titleHost.titleBarDeviceRect.width <= controls.x - 48)

            mouseMove(picker, 40, 12)
            tryCompare(picker, "toolTipVisible", true)
            verify(title.deviceOverlayVisible && !title.devicePopupVisible)
            const popup = findChild(picker, "toolDevicePopup")
            mouseClick(picker)
            tryCompare(popup, "opened", true)
            verify(title.devicePopupVisible && title.deviceOverlayVisible)
            mouseMove(harness, 5, 5)
            title.closeDevicePopups()
            tryCompare(title, "devicePopupVisible", false)
            tryCompare(title, "deviceOverlayVisible", false)

            tryCompare(popup, "dismissedThisEvent", false)
            mouseClick(picker)
            tryCompare(popup, "opened", true)
            mouseClick(findChild(popup.contentItem, "androidDeviceChoicesList").itemAtIndex(1))
            tryCompare(popup, "visible", false)
            compare(backend.scrcpyDisplays.deviceSerial, "other")
        }
        function test_workspaceTitleBarTerminalCompaction() {
            harness.bar.visible = false
            const title = createTemporaryObject(titleBarComponent, harness, {
                workspaceCastActionsVisible: true, androidBackend: createProjectionBackend(),
                workspaceSplitX: 680, workspaceCastBarWidth: 670
            })
            verify(title)
            verify(waitForPolish(harness.Window.window))
            const controls = findChild(title, "captionControls")
            const actions = findChild(title, "titleBarTerminalActions")
            const buttons = ["titleBarToggleTerminalSidebar", "titleBarNewTerminal",
                "titleBarSwitchTerminalLayout", "titleBarOpenTerminalExplorer"].map(name => findChild(actions, name))
            verify(titleHost.width >= 1020 && title.maxTerminalBarWidth < 410)
            for (const button of buttons) {
                verify(button && button.visible)
                compare(button.compact, true)
                compare(button.showHoverTips, true)
            }
            verify(titleHost.titleBarActionsRect.x + titleHost.titleBarActionsRect.width <= controls.x)

            title.workspaceSplitX = 960
            title.workspaceCastBarWidth = 950
            verify(actions.clip)
            compare(actions.width, title.maxTerminalBarWidth)
            verify(titleHost.titleBarActionsRect.x + titleHost.titleBarActionsRect.width <= controls.x)

            title.workspaceSplitX = 310
            title.workspaceCastBarWidth = 300
            verify(title.maxTerminalBarWidth >= 410)
            for (const button of buttons)
                compare(button.compact, false)
        }
        function test_inlineTerminalTopBarInBothLayouts() {
            harness.bar.visible = false
            controller.terminalTabLayout = "horizontal"
            const page = createTemporaryObject(consoleComponent, harness, {
                controller: controller, tabsInTitleBar: false
            })
            verify(page)
            verify(waitForPolish(harness.Window.window))
            const top = findChild(page, "inlineTerminalTopBar")
            const tabs = findChild(top, "inlineTerminalHorizontalTabs")
            const actions = findChild(top, "inlineTerminalVerticalActions")
            const content = findChild(page, "terminalContentSurface")
            const contentY = content.mapToItem(page, 0, 0).y
            verify(top.visible && tabs.visible && !actions.visible)
            compare(top.height, Theme.navigationRailWidth)

            controller.terminalSidebarCollapsed = true
            controller.terminalTabLayout = "vertical"
            verify(waitForPolish(harness.Window.window))
            verify(top.visible && !tabs.visible && actions.visible)
            compare(content.mapToItem(page, 0, 0).y, contentY)
            const buttons = ["inlineToggleTerminalSidebar", "inlineNewTerminal",
                "inlineSwitchTerminalLayout", "inlineOpenTerminalExplorer"].map(name => findChild(actions, name))
            for (const button of buttons) {
                verify(button && button.visible)
                compare(button.compact, false)
            }
            mouseClick(buttons[0])
            compare(controller.terminalSidebarCollapsed, false)
            const toastSpy = createTemporaryObject(toastSpyComponent, harness, { target: page })
            verify(toastSpy && toastSpy.valid)
            controller.openDirectoryResult = false
            mouseClick(buttons[3])
            compare(controller.openedDirectory, controller.activeTerminalDirectory)
            compare(toastSpy.count, 1)
            compare(toastSpy.signalArguments[0][0], "无法打开目录：" + controller.activeTerminalDirectory)
            compare(toastSpy.signalArguments[0][1], true)

            page.width = 400
            verify(waitForPolish(harness.Window.window))
            for (const button of buttons) {
                compare(button.compact, true)
                compare(button.showHoverTips, true)
            }
            mouseClick(buttons[2])
            compare(controller.terminalTabLayout, "horizontal")
            verify(top.visible && tabs.visible && !actions.visible)
        }
        function test_runningProjectionPickers_data() {
            return [{ tag: "title", inTitle: true }, { tag: "workspace", inTitle: false }]
        }
        function test_runningProjectionPickers(data) {
            harness.bar.visible = false
            const backend = createProjectionBackend()
            const title = createTemporaryObject(titleBarComponent, harness, {
                terminalTabsVisible: false, presetActionsVisible: data.inTitle,
                presetToolController: backend, androidBackend: backend
            })
            // The rail sits outside the harness so it never intercepts picker input.
            const rail = createTemporaryObject(projectionRail, harness, {
                x: harness.width, titleBar: title
            })
            const workspace = createTemporaryObject(projectionWorkspace, harness, {
                actionsInTitleBar: data.inTitle, controller: backend, androidController: backend,
                projectionPickerVisible: Qt.binding(() => title.deviceOverlayVisible || rail.hintsVisible)
            })
            // An open picker owns keyboard focus, so the rail escalates its
            // Alt shortcuts to the application scope while one is active.
            rail.pickerOpen = Qt.binding(() => title.deviceOverlayVisible
                                         || workspace.projectionPickerVisible)
            const host = data.inTitle ? title : workspace
            const selector = findChild(host, data.inTitle ? "titleBarDeviceSelector" : "toolDeviceSelector")
            verify(selector && selector.visible && selector.enabled)
            // Pickers are in-app overlay popups inside the main window.
            function verifyInAppPopup(menu, trigger) {
                compare(menu.contentItem.Window.window, harness.Window.window)
                verify(!menu.surface.fillsPopupWindow)
                compare(menu.height, menu.contentItem.implicitHeight + menu.topPadding + menu.bottomPadding)
                compare(menu.surface.width, menu.width)
                compare(menu.surface.height, menu.height)
                const origin = trigger.mapToItem(menu.parent, 0, 0)
                const expectedX = Math.max(8, Math.min(origin.x, menu.parent.width - menu.width - 8))
                fuzzyCompare(menu.x, expectedX, 1)
                verify(menu.x >= 8 && menu.x + menu.width <= menu.parent.width - 8)
                verify(menu.y >= origin.y)
                verify(backend.nativeVisible && backend.inputBlocked)
            }
            tryCompare(backend, "nativeVisible", true)
            const placeholder = findChild(workspace, "projectionPlaceholder")
            verify(!placeholder.visible)
            const backing = findChild(workspace, "projectionBackingFrame")
            verify(!!backing && !backing.visible)
            if (data.inTitle) {
                const nameTip = findChild(selector, "deviceNameToolTip")
                mouseMove(selector, 40, 12)
                tryCompare(nameTip, "opened", true)
                compare(nameTip.text, backend.selectedAndroidDevice.label)
                compare(nameTip.contentItem.Window.window, harness.Window.window)
                // The in-app tooltip also triggers the overlay handoff.
                verify(selector.toolTipVisible && selector.overlayVisible)
                tryCompare(backend, "inputBlocked", true)
                verify(backend.nativeVisible)
                mouseMove(workspace, 10, 100)
                tryCompare(nameTip, "visible", false)
                tryCompare(selector, "overlayVisible", false)
                tryCompare(backend, "inputBlocked", false)
            }
            // The same click that dismisses an in-app popup still reaches the
            // trigger; it must toggle the picker closed without reopening it.
            function dismissFromTrigger(menu, trigger) {
                mouseClick(trigger)
                tryCompare(menu, "opened", false)
                tryCompare(backend, "inputBlocked", false)
                verify(backend.nativeVisible)
                // The dismissal flag resets only when control returns to the
                // event loop; a real pointer's next click always arrives later.
                tryCompare(menu, "dismissedThisEvent", false)
                mouseClick(trigger)
                tryCompare(menu, "opened", true)
            }
            function clickOutside(menu) {
                const content = menu.contentItem
                // On a 1024x768 CI monitor the QWindow clamps the overlay's
                // width even though workspace.width stays 1200; clamp the click
                // point to the real overlay bounds so it never lands outside.
                const overlayWidth = menu.parent ? menu.parent.width : workspace.width
                const overlayHeight = menu.parent ? menu.parent.height : (workspace.y + workspace.height)
                const outsideX = Math.min(workspace.width, overlayWidth) - 50
                const outsideY = Math.min(workspace.height, overlayHeight - workspace.y) - 30
                const outside = workspace.mapToItem(content, outsideX, outsideY)
                verify(outside.x > content.width + menu.rightPadding
                       || outside.y > content.height + menu.bottomPadding)
                mouseClick(content, outside.x, outside.y)
                tryCompare(menu, "visible", false)
                wait(0)
                verify(backend.nativeVisible && !backend.inputBlocked)
            }
            mouseClick(findChild(host, "displayListButton"))
            const screens = findChild(host, "displaySelectorPopup")
            tryCompare(screens, "opened", true)
            verifyInAppPopup(screens, findChild(host, "displayIdInput").parent)
            compare(screens.width, 320)
            mouseClick(findChild(screens.contentItem, "displayPopupRefresh"))
            compare(backend.scrcpyDisplays.refreshes, 1)
            verify(screens.opened && backend.nativeVisible && backend.inputBlocked)
            // The backing frame image tracks the controller handoff while a picker
            // is open, pinned to the exact native rect reported by the controller.
            backend.scrcpyBackingRect = Qt.rect(40, 30, 260, 180)
            backend.scrcpyBackingImageUrl = "image://scrcpy/frame?v=1"
            verify(!backing.visible)
            backend.scrcpyBackingActive = true
            tryCompare(backing, "visible", true)
            const surface = findChild(workspace, "projectionSurface")
            verify(!!surface)
            const mappedOrigin = surface.mapFromItem(null, 40, 30)
            fuzzyCompare(backing.x, mappedOrigin.x, 0.01)
            fuzzyCompare(backing.y, mappedOrigin.y, 0.01)
            compare(backing.width, 260)
            compare(backing.height, 180)
            // Moving the reported rect re-pins the image without waiting for a poll.
            backend.scrcpyBackingRect = Qt.rect(60, 50, 200, 120)
            const remappedOrigin = surface.mapFromItem(null, 60, 50)
            fuzzyCompare(backing.x, remappedOrigin.x, 0.01)
            fuzzyCompare(backing.y, remappedOrigin.y, 0.01)
            compare(backing.width, 200)
            compare(backing.height, 120)
            backend.scrcpyBackingActive = false
            tryCompare(backing, "visible", false)
            backend.scrcpyBackingImageUrl = ""
            backend.scrcpyBackingRect = undefined
            dismissFromTrigger(screens, findChild(host, "displayListButton"))
            clickOutside(screens)
            compare(backend.scrcpyDisplays.selectedId, "0")
            const devices = findChild(selector, "toolDevicePopup")
            mouseClick(selector)
            tryCompare(devices, "opened", true)
            verifyInAppPopup(devices, selector)
            compare(backend.deviceRefreshes, 1)
            mouseClick(findChild(devices.contentItem, "devicePopupRefresh"))
            compare(backend.deviceRefreshes, 2)
            verify(devices.opened && backend.nativeVisible && backend.inputBlocked)
            dismissFromTrigger(devices, selector)
            clickOutside(devices)
            compare(backend.scrcpyDisplays.deviceSerial, "first")
            mouseClick(selector)
            tryCompare(devices, "opened", true)
            mouseClick(findChild(devices.contentItem, "androidDeviceChoicesList").itemAtIndex(1))
            tryCompare(devices, "visible", false)
            compare(backend.scrcpyDisplays.deviceSerial, "other")
            verify(backend.nativeVisible && !backend.inputBlocked)
            mouseClick(findChild(host, "displayListButton"))
            tryCompare(screens, "opened", true)
            mouseClick(findChild(screens.contentItem, "displayChoicesList").itemAtIndex(1))
            tryCompare(screens, "visible", false)
            compare(backend.scrcpyDisplays.selectedId, "2")
            verify(backend.nativeVisible && !backend.inputBlocked)
            // A pointer hover that expands a navigation tip into the overlay
            // also lowers the native video.
            rail.z = 5
            rail.x = 200
            waitForRendering(rail)
            const hoverButton = findChild(rail, "customNavButton")
            verify(hoverButton)
            mouseMove(hoverButton, hoverButton.width / 2, hoverButton.height / 2)
            tryCompare(rail, "hintsVisible", true)
            tryCompare(backend, "inputBlocked", true)
            verify(backend.nativeVisible)
            mouseMove(harness, 5, 5)
            tryCompare(rail, "hintsVisible", false)
            tryCompare(backend, "inputBlocked", false)
            rail.x = harness.width
            rail.z = 0
            // In-place Ctrl+digit keycaps inside the rail never lower the projection.
            rail.ctrlHeld = true
            tryCompare(rail, "shortcutHintsVisible", true)
            compare(rail.hintsVisible, false)
            compare(backend.inputBlocked, false)
            verify(backend.nativeVisible)
            rail.ctrlHeld = false
            tryCompare(rail, "shortcutHintsVisible", false)
            if (data.inTitle) {
                harness.Window.window.requestActivate()
                tryCompare(harness.Window.window, "active", true)
                selector.openDeviceMenu(true)
                tryCompare(devices, "opened", true)
                keyClick(Qt.Key_Down)
                compare(devices.contentItem.keyboardIndex, 0)
                rail.shortcutsEnabled = false
                keyClick(Qt.Key_2, Qt.ControlModifier)
                compare(rail.requests, 0)
                verify(devices.opened && backend.inputBlocked)
                rail.shortcutsEnabled = true
                keyClick(Qt.Key_2, Qt.ControlModifier)
                compare(rail.requests, 1)
                compare(rail.activePage, "custom")
                tryCompare(devices, "visible", false)
                compare(backend.scrcpyDisplays.deviceSerial, "other")
                verify(backend.nativeVisible && !backend.inputBlocked)
                mouseClick(findChild(host, "displayListButton"))
                tryCompare(screens, "opened", true)
                keyClick(Qt.Key_1, Qt.ControlModifier)
                compare(rail.requests, 2)
                compare(rail.activePage, "terminal")
                tryCompare(screens, "visible", false)
                compare(backend.scrcpyDisplays.selectedId, "2")
                verify(backend.nativeVisible && !backend.inputBlocked)
            }
            compare(backend.hides, 0)
            workspace.overlaysVisible = true
            tryCompare(backend, "nativeVisible", false)
            workspace.overlaysVisible = false
            tryCompare(backend, "nativeVisible", true)
            workspace.visible = false
            verify(backend.nativeVisible)
            workspace.visible = true
            verify(backend.nativeVisible && !placeholder.visible)
            verify(waitForRendering(workspace))
            compare(backend.hides, 1)
            workspace.visible = false
            verify(backend.nativeVisible)
            tryCompare(backend, "nativeVisible", false)
            workspace.visible = true
            verify(backend.nativeVisible && !placeholder.visible)
            backend.scrcpyDisplays.projectionState = "switching"
            verify(placeholder.visible)
            backend.scrcpyDisplays.projectionState = "live"
            verify(!placeholder.visible)
            backend.running = false
            verify(selector.enabled)
            compare(selector.selectionController, backend)
            mouseClick(findChild(host, "displayListButton"))
            tryCompare(screens, "opened", true)
            compare(screens.contentItem.Window.window, harness.Window.window)
            if (data.inTitle) {
                keyClick(Qt.Key_2, Qt.ControlModifier)
                compare(rail.requests, 3)
                tryCompare(screens, "visible", false)
            } else {
                screens.close()
            }
            if (data.inTitle) {
                const recording = createTemporaryQmlObject(`import QtQml; QtObject {
                    property bool recording: true
                    property bool exporting: false
                    property string recordingOutputDirectory: "output"
                }`, harness)
                title.recordingController = recording
                title.recordingSelected = true
                verify(!selector.enabled)
                recording.exporting = true
                recording.recording = false
                verify(!selector.enabled)
                recording.exporting = false
                verify(selector.enabled)
            }
        }
        function test_titleBarActionIconSizes() {
            const android = createTemporaryQmlObject(`import QtQml; QtObject {
                signal stateChanged()
                property var androidDevices: []
                property bool androidDeviceRefreshing: false
                property var selectedAndroidDevice: ({ available: false, label: "未连接设备" })
            }`, harness)
            const titleBar = createTemporaryObject(titleBarComponent, harness, {
                terminalTabsVisible: false, scriptActionsVisible: true, androidBackend: android
            })
            verify(titleBar)
            for (const name of ["titleBarImportScript", "titleBarCreateScript", "titleBarShareScript",
                                "titleBarEditScript", "titleBarDeleteScript", "titleBarRunScript"]) {
                const button = findChild(titleBar, name)
                verify(button && button.visible)
                compare(button.glyphSize, 20)
                compare(button.labelFontSize, Theme.fontSupporting)
            }
            titleBar.scriptActionsVisible = false
            titleBar.presetActionsVisible = true
            compare(findChild(titleBar, "titleBarStartPreset").glyphSize, 20)
            compare(findChild(titleBar, "displayListButton").glyphSize, 20)
            const picker = findChild(titleBar, "titleBarDeviceSelector")
            compare(findChild(picker, "deviceSelectorStatusIcon").iconSize, 20)
            compare(findChild(picker, "deviceSelectorChevron").iconSize, 20)
            compare(findChild(picker, "deviceSelectorLabel").font.pixelSize, Theme.fontSupporting)
            const scriptActions = findChild(titleBar, "titleBarScriptActions")
            for (const width of [960, 1099, 1100, 1114, 1200]) {
                titleHost.width = width
                titleBar.recordingSelected = false
                verify(waitForPolish(harness.Window.window))
                const projectionRect = titleHost.titleBarDeviceRect
                verify(projectionRect.x >= titleHost.titleBarActionsRect.x + titleHost.titleBarActionsRect.width)
                verify(projectionRect.x + projectionRect.width <= width - 3 * titleHost.captionControlWidth)
                titleBar.recordingSelected = true
                verify(waitForPolish(harness.Window.window))
                compare(titleHost.titleBarDeviceRect, projectionRect)
                titleBar.presetActionsVisible = false
                titleBar.scriptActionsVisible = true
                verify(waitForPolish(harness.Window.window))
                compare(titleHost.titleBarDeviceRect, projectionRect)
                compare(picker.x, scriptActions.x + scriptActions.width + Theme.space12)
                compare(picker.width, projectionRect.width)
                titleBar.scriptActionsVisible = false
                titleBar.presetActionsVisible = true
            }
            titleBar.presetActionsVisible = false
            compare(titleHost.titleBarDeviceRect.width, 0)
            titleBar.videoActionsVisible = true
            for (const name of ["videoOpenButton", "videoPlaylistButton"]) {
                const button = findChild(titleBar, name)
                verify(button && button.visible)
                compare(button.glyphSize, 20)
                compare(button.labelFontSize, Theme.fontSupporting)
            }
            for (let index = 0; index < 3; ++index) {
                const control = findChild(titleBar, "captionButton" + index)
                const glyph = findChild(control, "captionGlyph")
                verify(glyph)
                compare(glyph.width, 10)
                compare(glyph.height, 10)
            }
        }
        function test_horizontalTrailingActions_data() {
            return [
                { tag: "empty", width: 780, tabCount: 0, overflowing: false },
                { tag: "normal", width: 780, tabCount: 2, overflowing: false },
                { tag: "fitted", width: 620, tabCount: 3, overflowing: false },
                { tag: "narrow", width: 500, tabCount: 2, overflowing: false },
                { tag: "narrow-overflow", width: 200, tabCount: 2, overflowing: true },
                { tag: "wide-overflow", width: 780, tabCount: 10, overflowing: true }
            ]
        }
        function test_horizontalTrailingActions(data) {
            bar.vertical = false
            bar.width = data.width
            const tabs = controller.terminalTabs.slice(0, data.tabCount)
            for (let i = tabs.length; i < data.tabCount; ++i)
                tabs.push({ tabId: "tab" + i, title: "Shell " + i, groupId: "" })
            controller.terminalTabs = tabs
            controller.terminalTabLayout = "horizontal"
            waitForRendering(bar)
            const trailing = findChild(bar, "terminalHorizontalTrailingActions")
            const tabRow = findChild(bar, "terminalTabs")
            const flick = findChild(bar, "terminalTabFlick")
            const backward = findChild(bar, "terminalTabsScrollBackward")
            const forward = findChild(bar, "terminalTabsScrollForward")
            verify(trailing && tabRow && flick && backward && forward)
            verify(trailing.visible)
            compare(trailing.width, 92)
            compare(trailing.spacing, 4)
            compare(bar.trailingControlsReservedWidth, 92)
            compare(bar.tabsOverflowing, data.overflowing)
            compare(backward.visible, data.overflowing)
            compare(forward.visible, data.overflowing)
            compare(trailing.x, data.tabCount === 0 ? 0 : data.overflowing
                ? bar.width - trailing.width : tabRow.stripWidth + tabRow.spacing)
            compare(bar.interactiveWidth, trailing.x + trailing.width)
            verify(trailing.x + trailing.width <= bar.width)
            const names = ["terminalTabAddButton", "terminalSwitchVerticalButton", "terminalOpenExplorerButton"]
            const labels = ["新建终端", "垂直标签", "打开目录"]
            for (let i = 0; i < names.length; ++i) {
                const action = findChild(bar, names[i])
                verify(action && action.visible)
                compare(action.parent, trailing)
                compare(action.x, i * 32)
                compare(action.width, 28)
                compare(action.height, 28)
                compare(action.compact, true)
                compare(action.showHoverTips, true)
                compare(action.text, labels[i])
                compare(action.radius, Theme.radiusSmall)
                const tip = findChild(action, "primaryButtonHoverTip")
                verify(tip)
                compare(tip.available, true)
                compare(tip.text, labels[i])
            }
            const button = findChild(bar, "terminalSwitchVerticalButton")
            compare(button.iconName, "")
            const layoutBar = findChild(button, "layoutIconVerticalBar")
            verify(layoutBar && layoutBar.visible)
            compare(layoutBar.color, button.contentColor)
            verify(layoutBar.height > layoutBar.width)
            if (!data.overflowing) {
                verify(flick.contentWidth <= flick.width + 0.5)
            } else {
                verify(flick.contentWidth > flick.width)
                verify(flick.x + flick.width <= forward.x)
                verify(forward.x + forward.width <= trailing.x)
                mouseClick(forward)
                tryVerify(function() { return flick.contentX > 0 })
                compare(trailing.x, bar.width - trailing.width)
            }
            mouseClick(button)
            compare(controller.terminalTabLayout, "vertical")
            compare(terminalFocusSpy.count, 1)
            bar.vertical = true
            tryCompare(button, "visible", false)
        }
        function test_horizontalOpenDirectory_data() {
            return [
                { tag: "fitted", tabCount: 2, success: true },
                { tag: "overflow", tabCount: 10, success: true },
                { tag: "failure", tabCount: 2, success: false }
            ]
        }
        function test_horizontalOpenDirectory(data) {
            const tabs = controller.terminalTabs.slice()
            for (let i = tabs.length; i < data.tabCount; ++i)
                tabs.push({ tabId: "tab" + i, title: "Shell " + i, groupId: "" })
            controller.terminalTabs = tabs
            controller.openDirectoryResult = data.success
            const toastSpy = createTemporaryObject(toastSpyComponent, harness, { target: bar })
            verify(toastSpy && toastSpy.valid)
            waitForRendering(bar)
            const button = findChild(bar, "terminalOpenExplorerButton")
            verify(button && button.enabled && button.visible)
            mouseClick(button)
            compare(controller.openDirectoryCalls, 1)
            compare(controller.openedDirectory, controller.activeTerminalDirectory)
            compare(terminalFocusSpy.count, 1)
            compare(toastSpy.count, data.success ? 0 : 1)
            if (!data.success) {
                compare(toastSpy.signalArguments[0][0], "无法打开目录：" + controller.activeTerminalDirectory)
                compare(toastSpy.signalArguments[0][1], true)
            }
            controller.activeTerminalDirectory = ""
            tryCompare(button, "enabled", false)
            mouseClick(button)
            compare(controller.openDirectoryCalls, 1)
        }
        function test_horizontalWithoutStripControls_data() {
            return [
                { tag: "fitted", width: 780, tabCount: 2, overflowing: false },
                { tag: "overflow", width: 200, tabCount: 2, overflowing: true },
                { tag: "empty", width: 780, tabCount: 0, overflowing: false }
            ]
        }
        function test_horizontalWithoutStripControls(data) {
            bar.vertical = false
            bar.showStripControls = false
            bar.width = data.width
            controller.terminalTabLayout = "horizontal"
            controller.terminalTabs = controller.terminalTabs.slice(0, data.tabCount)
            waitForRendering(bar)
            const add = findChild(bar, "terminalTabAddButton")
            const switchLayout = findChild(bar, "terminalSwitchVerticalButton")
            const explorer = findChild(bar, "terminalOpenExplorerButton")
            const trailing = findChild(bar, "terminalHorizontalTrailingActions")
            const flick = findChild(bar, "terminalTabFlick")
            verify(add && switchLayout && explorer && trailing && flick)
            compare(add.visible, false)
            compare(switchLayout.visible, false)
            compare(explorer.visible, false)
            compare(trailing.visible, false)
            compare(bar.availableTabWidth, bar.width)
            compare(bar.tabsOverflowing, data.overflowing)
            // Horizontal contentWidth excludes the last tab's trailing gap.
            compare(bar.interactiveWidth,
                Math.min(bar.width, bar.tabsOverflowing ? bar.width : flick.contentWidth))
            if (!bar.tabsOverflowing)
                compare(flick.width, bar.width)
        }
        function test_sidebarCollapseAndReset() {
            bar.visible = false
            controller.terminalSidebarCollapsed = false
            controller.terminalSidebarWidth = 270
            const consolePage = createTemporaryObject(consoleComponent, harness, { controller: controller })
            verify(consolePage)
            const sidebar = findChild(consolePage, "verticalTerminalTabs")
            const divider = findChild(consolePage, "terminalSidebarDivider")
            const footer = findChild(sidebar, "terminalVerticalFooter")
            const flick = findChild(sidebar, "terminalTabFlick")
            const add = findChild(sidebar, "terminalTabAddButton")
            verify(sidebar && divider && footer && flick && add)
            const sidebarSurface = findChild(sidebar, "terminalSidebarSurface")
            const contentSurface = findChild(consolePage, "terminalContentSurface")
            verify(sidebarSurface && contentSurface)
            compare(sidebarSurface.border.width, 0)
            compare(contentSurface.border.width, 0)
            tryCompare(sidebar, "width", 270)
            compare(add.visible, false)
            compare(footer.width, 270)
            compare(flick.width, 258)
            compare(flick.y, 6)
            controller.toggleTerminalSidebar()
            tryCompare(consolePage, "sidebarReveal", 0)
            tryCompare(sidebar, "visible", false)
            tryCompare(divider, "visible", false)
            compare(sidebar.Layout.preferredWidth, 0)
            controller.toggleTerminalSidebar()
            tryCompare(consolePage, "sidebarReveal", 1)
            tryCompare(sidebar, "visible", true)
            tryCompare(sidebar, "width", 270)
            mouseDoubleClickSequence(divider, divider.width / 2, divider.height / 2)
            tryCompare(controller, "terminalSidebarWidth", 216)
            tryCompare(sidebar, "width", 216)
            compare(footer.width, 216)
            compare(flick.width, 204)
        }
        function test_terminalLayoutTransition() {
            const preferences = createTemporaryQmlObject(
                'import QtQuick; QtObject { property bool reducedMotion: false }', harness)
            const previousPreferences = Theme.motionPreferences
            Theme.motionPreferences = preferences
            try {
                bar.visible = false
                controller.terminalTabLayout = "horizontal"
                titleHost.width = 960
                for (let i = 1; i <= 8; ++i)
                    controller.terminalTabs = controller.terminalTabs.concat({
                        tabId: "extra" + i, title: "Extra " + i, active: false, groupId: ""
                    })
                const transition = createTemporaryObject(layoutTransitionComponent, harness, {controller: controller})
                verify(transition)
                const page = createTemporaryObject(consoleComponent, harness, {
                    y: titleHost.titleBarHeight,
                    controller: controller, tabsInTitleBar: true, tabLayoutTransition: transition
                })
                const title = createTemporaryObject(titleBarComponent, harness, {tabLayoutTransition: transition})
                verify(page && title)
                const terminal = findChild(page, "terminalView")
                const content = findChild(page, "terminalContentSurface")
                const loader = findChild(title, "titleBarTerminalTabs")
                const toHorizontal = findChild(title, "titleBarSwitchTerminalLayout")
                verify(terminal && content && loader && loader.item && toHorizontal)
                const toVertical = findChild(loader.item, "terminalSwitchVerticalButton")
                const strip = findChild(loader.item, "terminalTabFlick")
                const captionClip = findChild(loader.item, "terminalCaptionTabClip")
                verify(toVertical && strip && captionClip)
                waitForRendering(title)
                const fullWidth = terminal.width
                const top = content.mapToItem(harness, 0, 0).y
                const horizontalSwitchX = toVertical.mapToItem(title, 0, 0).x
                const horizontalStripWidth = strip.width
                mouseClick(toVertical, toVertical.width / 2, toVertical.height / 2)
                compare(controller.terminalTabLayout, "vertical")
                tryVerify(() => transition.progress > .12 && transition.progress < .8)
                verify(content.x > 0 && content.x < controller.terminalSidebarWidth + 10)
                compare(content.mapToItem(harness, 0, 0).y, top)
                compare(terminal.width, fullWidth)
                compare(terminal.sessionId, "first")
                const beforeReverse = transition.progress
                // The pointer can still be over the button's just-displayed position.
                mouseClick(toHorizontal, toHorizontal.width + Theme.space12, toHorizontal.height / 2)
                compare(controller.terminalTabLayout, "horizontal")
                verify(transition.progress > 0 && transition.progress < 1,
                    "progress on reverse: " + transition.progress + ", previous: " + beforeReverse)
                tryVerify(() => transition.progress < beforeReverse)
                tryCompare(transition, "progress", 0)
                tryCompare(content, "x", 0)

                mouseClick(findChild(loader.item, "terminalSwitchVerticalButton"))
                tryCompare(transition, "progress", 1)
                tryCompare(content, "x", controller.terminalSidebarWidth + 10)
                // The held viewport width is released one event-loop pass after
                // the animation reaches its final value, when switching flips.
                tryVerify(() => terminal.width < fullWidth)
                controller.activateTerminalTab("extra8")
                const verticalSwitchX = toHorizontal.mapToItem(title, 0, 0).x
                mouseClick(toHorizontal)
                tryVerify(() => transition.progress > .35 && transition.progress < .7)
                verify(strip.visible)
                verify(strip.opacity > .55, "horizontal tabs are readable before the sidebar is closed")
                compare(strip.width, horizontalStripWidth)
                verify(captionClip.width < strip.x + strip.width)
                const arrivingScroll = strip.contentX
                verify(arrivingScroll > 0, "the selected tab is already positioned in the overflowing strip")
                const returningSwitchX = toVertical.mapToItem(title, 0, 0).x
                verify(returningSwitchX > Math.min(horizontalSwitchX, verticalSwitchX)
                    && returningSwitchX < Math.max(horizontalSwitchX, verticalSwitchX),
                    "the layout button travels back while the sidebar is closing")
                preferences.reducedMotion = true
                compare(transition.progress, 0)
                compare(strip.opacity, 1)
                compare(strip.contentX, arrivingScroll)
                compare(transition.running, false)
                mouseClick(findChild(loader.item, "terminalSwitchVerticalButton"))
                compare(transition.progress, 1)
                compare(transition.running, false)
            } finally {
                Theme.motionPreferences = previousPreferences
            }
        }
        function test_sidebarContentKeepsStableWidthDuringCollapse() {
            bar.visible = false
            controller.terminalSidebarWidth = 270
            const consolePage = createTemporaryObject(consoleComponent, harness, { controller: controller })
            verify(consolePage)
            const sidebar = findChild(consolePage, "verticalTerminalTabs")
            const footer = findChild(sidebar, "terminalVerticalFooter")
            const flick = findChild(sidebar, "terminalTabFlick")
            const add = findChild(sidebar, "terminalTabAddButton")
            verify(sidebar && footer && flick && add)
            tryCompare(sidebar, "width", 270)
            compare(sidebar.stableVerticalWidth, 270)
            compare(add.visible, false)
            compare(footer.width, 270)
            compare(sidebar.clip, true)

            // Hold a reproducible intermediate reveal instead of racing the animation clock.
            controller.toggleTerminalSidebar()
            consolePage.sidebarReveal = 0.5
            tryCompare(consolePage, "sidebarReveal", 0.5)
            tryCompare(sidebar, "width", 135)
            waitForRendering(consolePage)
            compare(sidebar.stableVerticalWidth, 270)
            compare(footer.width, 270)
            compare(flick.width, 258)
            compare(footer.x, sidebar.width - 270)
            compare(flick.x, footer.x + 6)
            verify(footer.x < 0)
            consolePage.sidebarReveal = 0
            tryCompare(consolePage, "sidebarReveal", 0)
        }
        function test_smartDirectoryTitle_data() {
            return [{ tag: "horizontal", vertical: false }, { tag: "vertical", vertical: true }]
        }
        function test_smartDirectoryTitle(data) {
            bar.vertical = data.vertical
            controller.terminalTabs = [
                { tabId: "first", title: "PowerShell", directory: "D:\\Code\\FastCmd", active: true, groupId: "" },
                { tabId: "second", title: "Custom", hasCustomTitle: true, directory: "C:\\Work", groupId: "" }
            ]
            waitForRendering(bar)
            compare(bar.tabDisplayTitle(controller.terminalTabs[0]), "FastCmd")
            compare(bar.tabDisplayTitle(controller.terminalTabs[1]), "Custom")
            const tabTip = findChild(findChild(bar, "terminalTab_first"), "terminalTabHoverTip")
            compare(tabTip.text, data.vertical ? "FastCmd · D:\\Code\\FastCmd" : "FastCmd")
            compare(tabTip.available, false)
        }
        function test_selectedThemeColors_data() {
            return [{ tag: "horizontal", vertical: false }, { tag: "vertical", vertical: true }]
        }
        function test_selectedThemeColors(data) {
            bar.vertical = data.vertical
            waitForRendering(bar)
            const tab = findChild(bar, "terminalTab_first")
            const tip = findChild(tab, "terminalTabHoverTip")
            const close = findChild(tab, "terminalTabClose_first")
            compare(bar.selectedBackground, Qt.darker(Theme.navigationSelected, 1.05))
            verify(bar.selectedBackground !== bar.multiSelectedBackground)
            compare(tip.pillColor, bar.selectedBackground)
            compare(tip.textColor, Theme.navigationActiveIcon)
            compare(close.foregroundColor, Theme.navigationActiveIcon)
        }
        function test_hoverBackgroundFade_data() {
            return [{ tag: "horizontal", vertical: false }, { tag: "vertical", vertical: true }]
        }
        function test_hoverBackgroundFade(data) {
            bar.vertical = data.vertical
            waitForRendering(bar)
            const tab = findChild(bar, "terminalTab_second")
            mouseMove(harness, harness.width - 1, harness.height - 1)
            const hoverColor = bar.hoverBackground
            const idleColor = Qt.alpha(hoverColor, 0)
            tryCompare(tab, "color", idleColor)

            const samples = []
            tab.colorChanged.connect(() => {
                if (tab.color.a > 0)
                    samples.push(Qt.alpha(tab.color, 1).toString())
            })
            mouseMove(tab, 10, tab.height / 2)
            tryCompare(tab, "color", hoverColor)
            mouseMove(harness, harness.width - 1, harness.height - 1)
            tryCompare(tab, "color", idleColor)

            const hoverRgb = Qt.alpha(hoverColor, 1).toString()
            for (const rgb of samples)
                compare(rgb, hoverRgb)
        }
        function test_noVerticalSidebarSearchBox() {
            bar.vertical = true
            controller.terminalTabGroups = [{ groupId: "g", title: "Group", color: "blue", collapsed: true }]
            const tabs = []
            for (let i = 0; i < 7; ++i)
                tabs.push({ tabId: "tab" + i, title: "Shell " + i, groupId: i < 2 ? "g" : "" })
            controller.terminalTabs = tabs
            waitForRendering(bar)
            verify(findChild(bar, "terminalTabSearchBox") === null)
            verify(findChild(bar, "terminalVerticalHeader") === null)
            verify(findChild(bar, "terminalSearchEmptyState") === null)
            compare(findChild(bar, "terminalTabFlick").y, 6)
            compare(findChild(bar, "terminalTab_tab0").visible, false)
            compare(findChild(bar, "terminalTab_tab1").visible, false)
            compare(findChild(bar, "terminalTab_tab2").visible, true)
            compare(controller.terminalTabGroups[0].collapsed, true)
        }
        function test_blankAreaAdd() {
            bar.vertical = true
            controller.terminalTabGroups = [{ groupId: "g", title: "Group", color: "blue", collapsed: false }]
            controller.terminalTabs = [{ tabId: "first", title: "First", active: true, groupId: "g" }]
            waitForRendering(bar)
            const flick = findChild(bar, "terminalTabFlick")
            mouseDoubleClickSequence(flick, flick.width / 2, flick.height - 10)
            compare(controller.createdTabs, 1)
        }
        function test_groupAdd_data() {
            return [
                { tag: "vertical", vertical: true, title: "Group", collapsed: false },
                { tag: "horizontal", vertical: false, inTitleBar: true, title: "Group", collapsed: false },
                { tag: "horizontal-unnamed-collapsed", vertical: false, title: "", collapsed: true }
            ]
        }
        function test_groupAdd(data) {
            bar.vertical = data.vertical
            bar.inTitleBar = data.inTitleBar === true
            const groupInfo = { groupId: "g", title: data.title, color: "blue", collapsed: data.collapsed }
            controller.terminalTabGroups = [groupInfo]
            controller.terminalTabs = [{ tabId: "first", title: "First", active: true, groupId: "g" }]
            mouseMove(harness, harness.width - 1, harness.height - 1)
            waitForRendering(bar)
            const group = findChild(bar, "terminalGroup_g")
            const add = findChild(group, "terminalGroupAdd_g")
            verify(group && add && add.visible && add.enabled)
            const background = findChild(add, "primaryButtonBackground")
            verify(background)
            const inset = data.vertical ? 0 : 3
            compare(background.mapToItem(add, 0, 0), Qt.point(inset, inset))
            compare(background.width, add.width - 2 * inset)
            compare(background.height, add.height - 2 * inset)
            const headerWidth = group.width
            verify(add.mapToItem(group, add.width, 0).x <= headerWidth)
            compare(add.color, "#00000000")
            compare(add.foregroundColor, data.vertical ? Theme.terminalForeground : Theme.chromeForeground)
            const accent = bar.groupColor(groupInfo.color)
            const hoverColor = data.vertical ? Qt.alpha(accent, 0.18) : Theme.navigationHover
            const pressedColor = data.vertical ? Qt.alpha(accent, 0.32) : hoverColor
            if (!data.vertical) {
                const stripAdd = findChild(bar, "terminalTabAddButton")
                verify(stripAdd && stripAdd.visible)
                compare(add.iconName, stripAdd.iconName)
                compare(add.glyphSize, stripAdd.glyphSize)
                compare(add.width, stripAdd.width)
                compare(add.height, stripAdd.height)
                compare(add.radius, stripAdd.radius)
                compare(add.foregroundColor, stripAdd.foregroundColor)
                compare(add.hoverBackground, stripAdd.hoverBackground)
                compare(add.pressedBackground, stripAdd.pressedBackground)
            }
            const tip = findChild(add, "primaryButtonHoverTip")
            const foreground = findChild(tip, "hoverTipControlContent")
            verify(tip && foreground)
            mouseMove(add, add.width / 2, add.height / 2)
            tryCompare(add, "color", hoverColor)
            if (data.vertical) {
                compare(tip.canShow, false)
            } else {
                tryCompare(tip, "opened", true, 3000)
                const pill = foreground.parent
                compare(pill.objectName, "hoverTipReveal")
                compare(pill.height, background.height)
                verify(pill.width > background.width)
                if (!data.collapsed) {
                    const close = findChild(bar, "terminalTabClose_first")
                    verify(close)
                    compare(pill.height, close.height)
                }
            }
            compare(group.width, headerWidth)
            mousePress(add, 1, add.height / 2)
            compare(add.color, pressedColor)
            mouseRelease(add, 1, add.height / 2)
            compare(tip.reveal, 0)
            compare(controller.createdInGroup, "g")
            compare(controller.toggledGroup, "")
            mouseClick(group, 10, group.height / 2)
            compare(controller.toggledGroup, "g")

            controller.createdInGroup = ""
            controller.toggledGroup = ""
            add.forceActiveFocus()
            compare(add.color, hoverColor)
            keyClick(Qt.Key_Space)
            compare(controller.createdInGroup, "g")
            compare(controller.toggledGroup, "")
        }
        function test_clickClose_data() {
            return [
                { tag: "horizontal-active", vertical: false, tabId: "first" },
                { tag: "horizontal-inactive", vertical: false, tabId: "second" },
                { tag: "vertical-active", vertical: true, tabId: "first" },
                { tag: "vertical-inactive", vertical: true, tabId: "second" }
            ]
        }
        function test_clickClose(data) {
            bar.vertical = data.vertical
            waitForRendering(bar)
            const button = findChild(bar, "terminalTabClose_" + data.tabId)
            verify(button !== null)
            verify(button.width > 0 && button.height > 0)
            mouseMove(button, button.width / 2, button.height / 2)
            tryCompare(button, "enabled", true)
            mouseClick(button, button.width / 2, button.height / 2)
            compare(controller.closedTabId, data.tabId)
            compare(controller.terminalTabs.length, 1)
        }
        function test_closeTooltip() {
            bar.vertical = false
            controller.terminalTabs = [
                { tabId: "first", title: "A very long terminal title that must be truncated", active: true, groupId: "" },
                { tabId: "second", title: "Second", active: false, groupId: "" }
            ]
            waitForRendering(bar)
            const tab = findChild(bar, "terminalTab_first")
            const button = findChild(tab, "terminalTabClose_first")
            const tabTip = findChild(tab, "terminalTabHoverTip")
            const tip = findChild(button, "primaryButtonHoverTip")
            verify(tab && button && tabTip && tip)
            const foreground = findChild(tip, "hoverTipControlContent")
            verify(foreground)
            compare(button.width, button.height)
            const row = foreground.children[0]
            verify(row)
            compare(row.x, (button.width - row.width) / 2)
            compare(row.y, (button.height - row.height) / 2)
            mouseMove(tab, 10, tab.height / 2)
            tryCompare(tabTip, "canShow", true)
            mouseMove(button, button.width / 2, button.height / 2)
            tryCompare(button, "hovered", true)
            compare(tabTip.available, false)
            compare(tabTip.canShow, false)
            tryCompare(tip, "opened", true, 3000)
            verify(tip.resolvedDirection === "right" || tip.resolvedDirection === "left")
            // Locate the pill through its reparented foreground rather than another tab's overlay.
            const pill = foreground.parent
            compare(pill.objectName, "hoverTipReveal")
            compare(pill.height, tip.controlBounds.height)
            compare(pill.y, tip.controlBounds.y)
            compare(tabTip.reveal, 0)
        }
        function test_tabBody_data() {
            return [{ tag: "horizontal", vertical: false }, { tag: "vertical", vertical: true }]
        }
        function test_tabBody(data) {
            bar.vertical = data.vertical
            wait(50)
            waitForRendering(bar)
            const tab = findChild(bar, "terminalTab_second")
            mouseClick(tab, tab.width / 2, tab.height / 2)
            compare(controller.activeTerminalTabId, "second")
            mouseClick(tab, tab.width / 2, tab.height / 2, Qt.MiddleButton)
            compare(controller.closedTabId, "second")
        }

        function activateHostWindow(item) {
            const hostWindow = item.Window.window
            hostWindow.requestActivate()
            tryCompare(hostWindow, "active", true)
        }

        function test_altNumberShortcuts_data() {
            return [{ tag: "horizontal", vertical: false }, { tag: "vertical", vertical: true }]
        }
        function test_altNumberShortcuts(data) {
            bar.vertical = data.vertical
            controller.terminalTabs = ["one", "two", "three"].map((tabId, index) => ({
                tabId: tabId, title: tabId, active: index === 0, groupId: ""
            }))
            controller.activeTerminalTabId = "one"
            waitForRendering(bar)
            activateHostWindow(bar)
            // Alt+1..3 switch viewport-visible tabs in both layouts.
            keyClick(Qt.Key_2, Qt.AltModifier)
            compare(controller.activeTerminalTabId, "two")
            keyClick(Qt.Key_3, Qt.AltModifier)
            compare(controller.activeTerminalTabId, "three")
            keyClick(Qt.Key_1, Qt.AltModifier)
            compare(controller.activeTerminalTabId, "one")
            // Unmapped digits are silently consumed.
            keyClick(Qt.Key_9, Qt.AltModifier)
            compare(controller.activeTerminalTabId, "one")
            // The legacy Ctrl+digit bindings no longer switch tabs.
            keyClick(Qt.Key_2, Qt.ControlModifier)
            keyClick(Qt.Key_3, Qt.ControlModifier)
            compare(controller.activeTerminalTabId, "one")
        }

        function test_altHintTiming() {
            compare(Theme.shortcutHintDelay, 240)
            waitForRendering(bar)
            activateHostWindow(bar)
            // A short press of Alt never reveals the keycaps synchronously or after release.
            bar.altHeld = true
            compare(bar.altHintsVisible, false)
            bar.altHeld = false
            wait(Theme.shortcutHintDelay + 60)
            compare(bar.altHintsVisible, false)
            // A quick Alt+2 switches immediately, without waiting for hints.
            keyClick(Qt.Key_2, Qt.AltModifier)
            compare(controller.activeTerminalTabId, "second")
            compare(bar.altHintsVisible, false)
            // Holding Alt past the threshold reveals the inline keycaps 1..9.
            bar.altHeld = true
            tryCompare(bar, "altHintsVisible", true)
            for (const [tabId, digit] of [["first", "1"], ["second", "2"]]) {
                const badge = findChild(bar, "terminalTabShortcutBadge_" + tabId)
                verify(badge)
                tryCompare(badge, "visible", true)
                compare(badge.children[0].text, digit)
                compare(badge.children[0].font.weight, Font.Bold)
            }
            verify(findChild(bar, "terminalTabShortcutBadge_missing") === null)
            // The leading terminal glyph stays fully visible; the digit keycap
            // sits between it and the trailing close button with clear padding.
            const firstTab = findChild(bar, "terminalTab_first")
            const icon = findChild(firstTab, "terminalTabIcon")
            const badge = findChild(firstTab, "terminalTabShortcutBadge_first")
            const close = findChild(firstTab, "terminalTabClose_first")
            verify(icon && badge && close)
            compare(icon.visible, true)
            compare(icon.opacity, 1)
            tryCompare(badge, "opacity", 1)
            const iconRect = icon.mapToItem(bar, 0, 0, icon.width, icon.height)
            const badgeRect = badge.mapToItem(bar, 0, 0, badge.width, badge.height)
            const closeRect = close.mapToItem(bar, 0, 0, close.width, close.height)
            verify(badgeRect.x >= iconRect.x + iconRect.width,
                "badge at " + badgeRect.x + " must sit right of the icon at "
                + (iconRect.x + iconRect.width))
            verify(badgeRect.x + badgeRect.width <= closeRect.x,
                "badge right " + (badgeRect.x + badgeRect.width)
                + " must stay left of the close button at " + closeRect.x)
            // Releasing Alt hides the keycaps again.
            bar.altHeld = false
            tryCompare(bar, "altHintsVisible", false)
            tryCompare(badge, "visible", false)
        }

        function test_collapsedGroupNumbering() {
            bar.vertical = true
            controller.terminalTabGroups = [{ groupId: "work", title: "Work", color: "blue", collapsed: true }]
            controller.terminalTabs = [
                { tabId: "first", title: "First", active: true, groupId: "" },
                { tabId: "g1", title: "G1", groupId: "work" },
                { tabId: "g2", title: "G2", groupId: "work" },
                { tabId: "third", title: "Third", groupId: "" }
            ]
            waitForRendering(bar)
            // Scheme A: collapsed group members get no number; the remaining
            // visible tabs keep continuous numbers.
            compare(bar.shortcutNumberForTab("first"), 1)
            compare(bar.shortcutNumberForTab("g1"), 0)
            compare(bar.shortcutNumberForTab("g2"), 0)
            compare(bar.shortcutNumberForTab("third"), 2)
            activateHostWindow(bar)
            keyClick(Qt.Key_1, Qt.AltModifier)
            compare(controller.activeTerminalTabId, "first")
            keyClick(Qt.Key_2, Qt.AltModifier)
            compare(controller.activeTerminalTabId, "third")
            // Expanding the group renumbers immediately and continuously.
            bar.toggleGroup("work")
            compare(controller.terminalTabGroups[0].collapsed, false)
            compare(bar.shortcutNumberForTab("first"), 1)
            compare(bar.shortcutNumberForTab("g1"), 2)
            compare(bar.shortcutNumberForTab("g2"), 3)
            compare(bar.shortcutNumberForTab("third"), 4)
            keyClick(Qt.Key_2, Qt.AltModifier)
            compare(controller.activeTerminalTabId, "g1")
            // Collapsing again restores the compact numbering.
            bar.toggleGroup("work")
            compare(controller.terminalTabGroups[0].collapsed, true)
            compare(bar.shortcutNumberForTab("g1"), 0)
            compare(bar.shortcutNumberForTab("g2"), 0)
            compare(bar.shortcutNumberForTab("third"), 2)
        }

        function test_viewportNumberingHorizontalScrolled() {
            bar.vertical = false
            bar.width = 420
            const tabs = []
            for (let i = 0; i < 10; ++i)
                tabs.push({ tabId: "tab" + i, title: "Shell " + i, active: i === 0, groupId: "" })
            controller.terminalTabs = tabs
            controller.activeTerminalTabId = "tab0"
            waitForRendering(bar)
            const flick = findChild(bar, "terminalTabFlick")
            tryVerify(() => bar.tabsOverflowing)
            const extent = bar.responsiveTerminalTabWidth
            const stride = extent + 4
            // Leave only a clipped sliver of tab1 at the leading edge: it must
            // not steal Alt+1 from the first sufficiently visible tab.
            flick.contentX = stride + extent - 6
            waitForRendering(bar)
            compare(bar.viewportShortcutTabs[0].tabId, "tab2")
            compare(bar.shortcutNumberForTab("tab0"), 0)
            compare(bar.shortcutNumberForTab("tab1"), 0)
            compare(bar.shortcutNumberForTab("tab2"), 1)
            activateHostWindow(bar)
            keyClick(Qt.Key_1, Qt.AltModifier)
            compare(controller.activeTerminalTabId, "tab2")
            // Holding Alt never scrolls the strip.
            const scrolled = flick.contentX
            bar.altHeld = true
            tryCompare(bar, "altHintsVisible", true)
            compare(findChild(bar, "terminalTabShortcutBadge_tab2").children[0].text, "1")
            compare(flick.contentX, scrolled)
            bar.altHeld = false
            tryCompare(bar, "altHintsVisible", false)
            // Scrolling further renumbers the viewport continuously.
            flick.contentX = 3 * stride
            waitForRendering(bar)
            compare(bar.viewportShortcutTabs[0].tabId, "tab3")
            compare(bar.shortcutNumberForTab("tab3"), 1)
        }

        function test_viewportNumberingVerticalScrolled() {
            bar.vertical = true
            bar.height = 240
            const tabs = []
            for (let i = 0; i < 15; ++i)
                tabs.push({ tabId: "tab" + i, title: "Shell " + i, active: i === 0, groupId: "" })
            controller.terminalTabs = tabs
            controller.activeTerminalTabId = "tab0"
            waitForRendering(bar)
            const flick = findChild(bar, "terminalTabFlick")
            tryVerify(() => flick.contentHeight > flick.height)
            const stride = 34 + 4
            // Leave only a clipped sliver of tab3 at the leading edge.
            flick.contentY = 3 * stride + 34 - 8
            waitForRendering(bar)
            compare(bar.viewportShortcutTabs[0].tabId, "tab4")
            compare(bar.shortcutNumberForTab("tab3"), 0)
            compare(bar.shortcutNumberForTab("tab4"), 1)
            activateHostWindow(bar)
            keyClick(Qt.Key_1, Qt.AltModifier)
            compare(controller.activeTerminalTabId, "tab4")
            const scrolled = flick.contentY
            bar.altHeld = true
            tryCompare(bar, "altHintsVisible", true)
            compare(flick.contentY, scrolled)
            compare(findChild(bar, "terminalTabShortcutBadge_tab4").children[0].text, "1")
            bar.altHeld = false
            tryCompare(bar, "altHintsVisible", false)
        }

        function test_collapsedSidebarAltShortcuts() {
            bar.visible = false
            controller.terminalTabs = ["first", "second", "third"].map((tabId, index) => ({
                tabId: tabId, title: tabId, active: index === 0, groupId: ""
            }))
            const consolePage = createTemporaryObject(consoleComponent, harness, { controller: controller })
            verify(consolePage)
            waitForRendering(consolePage)
            const sidebar = findChild(consolePage, "verticalTerminalTabs")
            verify(sidebar)
            compare(consolePage.verticalTabs, true)
            compare(consolePage.hiddenSidebarShortcuts, false)
            compare(sidebar.shortcutsEnabled, true)
            // Ctrl+B collapses the vertical sidebar.
            activateHostWindow(consolePage)
            keyClick(Qt.Key_B, Qt.ControlModifier)
            tryCompare(consolePage, "sidebarFraction", 0)
            tryCompare(consolePage, "hiddenSidebarShortcuts", true)
            compare(sidebar.shortcutsEnabled, false)
            // Alt+1..9 now switch the collapsed sidebar's visible tabs.
            keyClick(Qt.Key_2, Qt.AltModifier)
            compare(controller.activeTerminalTabId, "second")
            keyClick(Qt.Key_3, Qt.AltModifier)
            compare(controller.activeTerminalTabId, "third")
            keyClick(Qt.Key_1, Qt.AltModifier)
            compare(controller.activeTerminalTabId, "first")
            // Reopening the sidebar hands the digits back to the strip.
            keyClick(Qt.Key_B, Qt.ControlModifier)
            tryCompare(consolePage, "sidebarFraction", 1)
            tryCompare(consolePage, "hiddenSidebarShortcuts", false)
            tryCompare(sidebar, "shortcutsEnabled", true)
            keyClick(Qt.Key_2, Qt.AltModifier)
            compare(controller.activeTerminalTabId, "second")
        }

        function test_altShortcutSuppression() {
            waitForRendering(bar)
            activateHostWindow(bar)
            // Renaming a tab disables the digit shortcuts and hides badges.
            bar.beginRename("first")
            compare(bar.shortcutsEnabled, false)
            bar.altHeld = true
            wait(Theme.shortcutHintDelay * 2)
            compare(bar.altHintsVisible, false)
            keyClick(Qt.Key_2, Qt.AltModifier)
            compare(controller.activeTerminalTabId, "first")
            bar.cancelRename("first")
            compare(bar.shortcutsEnabled, true)
            // An open group dialog blocks the shortcuts as well.
            controller.terminalTabGroups = [{ groupId: "work", title: "Work", color: "blue", collapsed: false }]
            bar.editGroup("work")
            const editor = findChild(bar, "terminalGroupEditor")
            tryCompare(editor, "opened", true)
            compare(bar.shortcutsEnabled, false)
            keyClick(Qt.Key_2, Qt.AltModifier)
            compare(controller.activeTerminalTabId, "first")
            editor.close()
            tryCompare(editor, "visible", false)
            tryCompare(bar, "shortcutsEnabled", true)
            // shortcutsAllowed = false silences the strip completely.
            bar.shortcutsAllowed = false
            compare(bar.shortcutsEnabled, false)
            bar.altHeld = true
            wait(Theme.shortcutHintDelay * 2)
            compare(bar.altHintsVisible, false)
            keyClick(Qt.Key_9, Qt.AltModifier)
            compare(controller.activeTerminalTabId, "first")
            bar.shortcutsAllowed = true
            bar.altHeld = false
            // Overflow: Alt+9 with only two tabs is consumed silently.
            failOnWarning(/.*/)
            compare(bar.shortcutsEnabled, true)
            bar.altHeld = true
            tryCompare(bar, "altHintsVisible", true)
            keyClick(Qt.Key_9, Qt.AltModifier)
            compare(controller.activeTerminalTabId, "first")
            bar.altHeld = false
            tryCompare(bar, "altHintsVisible", false)
        }
    }
}
