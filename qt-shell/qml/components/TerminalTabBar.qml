pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

Item {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root
    required property var controller
    property TerminalTabLayoutTransition tabLayoutTransition: null
    property bool vertical: false
    property bool inTitleBar: false
    property bool showStripControls: true
    property bool captionControlsVisible: true
    property real captionLayoutProgress: 0
    property real captionTabOpacity: 1
    property real captionActionOffset: 0
    property bool retainTabItems: false
    property bool altHeld: false
    property bool shortcutsAllowed: true
    readonly property real layoutSwitchX: horizontalTrailingActions.x + terminalSwitchVerticalButton.x
    readonly property real displayedLayoutSwitchX: layoutSwitchX + captionActionOffset + trailingMotion.offset
    readonly property Item layoutSwitchButton: terminalSwitchVerticalButton
    property real stableVerticalWidth: 0
    readonly property real effectiveVerticalWidth: vertical && stableVerticalWidth > 0 ? stableVerticalWidth : width
    readonly property real verticalContentX: !vertical ? 0
        : tabLayoutTransition?.switching ? -Theme.space12 * (1 - tabLayoutTransition.progress)
        : width - effectiveVerticalWidth
    readonly property int tabPadding: 5
    readonly property int horizontalTabVerticalPadding: 3
    readonly property int tabIconSize: inTitleBar ? Theme.captionGlyphSize : 16
    readonly property int tabCloseIconSize: inTitleBar ? Theme.captionGlyphSize : 14
    readonly property int stripActionIconSize: inTitleBar ? Theme.captionGlyphSize : 18
    readonly property color selectedBackground: Qt.darker(_visualPalette.navigationSelected,
        _visualPalette.glassMode && !_visualPalette.darkMode ? 1.4 : 1.05)
    readonly property color selectedForeground: _visualPalette.navigationActiveIcon
    readonly property color multiSelectedBackground: vertical
        ? Qt.alpha(_visualPalette.primary, _visualPalette.darkMode ? 0.18 : 0.12) : _visualPalette.terminalTabSelected
    readonly property color hoverBackground: vertical
        ? Qt.tint(_visualPalette.terminalBackground, Qt.rgba(_visualPalette.terminalForeground.r,
            _visualPalette.terminalForeground.g, _visualPalette.terminalForeground.b, 0.06)) : _visualPalette.terminalTabHover
    signal terminalFocusRequested()
    signal toastRequested(string message, bool error)
    implicitHeight: Theme.captionActionHeight
    readonly property real interactiveWidth: Math.min(width, root.vertical ? width
        : (root.showStripControls ? horizontalTrailingActions.x + root.captionActionOffset + horizontalTrailingActions.width
            : (root.tabsOverflowing ? width : terminalTabs.stripWidth)))
    readonly property string activeTerminalDirectory: root.controller?.activeTerminalDirectory || ""
    readonly property var groupColors: Theme.terminalGroupPalette
    // Keep both sets of delegates ready while the terminal page is open.
    readonly property var tabs: visible || retainTabItems ? root.controller.terminalTabs : []
    readonly property var groups: visible || retainTabItems ? (root.controller.terminalTabGroups || []) : []
    readonly property bool overlayVisible: blankMenu.visible || terminalTabContextMenu.visible
        || groupPicker.visible || groupMenu.visible || groupEditor.visible || groupConfirmation.visible
    readonly property bool shortcutsEnabled: visible && enabled && shortcutsAllowed
        && renamingTabId.length === 0 && !groupEditor.visible && !groupConfirmation.visible
    // Long-press Alt timing for the inline 1..9 keycap badges. Shortcuts stay
    // immediate; only the visual hints wait for the 240ms threshold.
    Timer {
        id: altHintDelay
        interval: Theme.shortcutHintDelay
        running: root.shortcutsEnabled && root.altHeld
        property bool elapsed: false
        onTriggered: elapsed = true
    }
    onAltHeldChanged: if (!altHeld) altHintDelay.elapsed = false
    onShortcutsEnabledChanged: if (!shortcutsEnabled) altHintDelay.elapsed = false
    readonly property bool altHintsVisible: root.shortcutsEnabled && altHintDelay.elapsed
    readonly property var groupsById: {
        var result = {}
        for (var group of root.groups)
            result[group.groupId] = group
        return result
    }
    readonly property var stripMetrics: {
        var count = 0
        var headers = 0
        var previousGroup = ""
        for (var tab of root.tabs) {
            var group = root.groupsById[tab.groupId]
            if (group && tab.groupId !== previousGroup)
                headers += root.groupHeaderWidth(group) + terminalTabs.spacing
            if (!group || !group.collapsed)
                ++count
            previousGroup = tab.groupId
        }
        return { count: count, extraWidth: Math.max(0, headers - (count ? 0 : terminalTabs.spacing)) }
    }
    readonly property real terminalTabMaximumWidth: Theme.terminalTabMaximumWidth
    readonly property real terminalTabMinimumWidth: Theme.terminalTabMinimumWidth
    readonly property int scrollButtonWidth: 24
    readonly property int groupAddSize: vertical ? 24 : Theme.captionActionHeight
    // A fixed reservation keeps the overflow decision independent of the action row's position.
    readonly property real trailingControlsReservedWidth: !vertical && showStripControls ? (28 * 3 + 4 * 2) : 0
    readonly property real availableTabWidth: Math.max(0,
        width - (showStripControls ? trailingControlsReservedWidth + terminalTabs.spacing : 0))
    // Decide overflow from minimum tab widths before reserving the bumpers,
    // so showing/hiding the buttons cannot cause a layout feedback loop.
    readonly property bool settledOverflow: !vertical && root.tabs.length > 0
        && (_heldTabWidth > 0 ? _heldOverflow
        : root.stripMetrics.count * terminalTabMinimumWidth + root.stripMetrics.extraWidth
            + Math.max(0, root.stripMetrics.count - 1) * terminalTabs.spacing
            > availableTabWidth + 0.5)
    readonly property real settledTabWidth: {
        if (_heldTabWidth > 0)
            return _heldTabWidth
        var tabCount = Math.max(1, root.stripMetrics.count)
        var bumperWidth = root.settledOverflow ? 2 * root.scrollButtonWidth : 0
        var totalSpacing = terminalTabs.spacing * (tabCount - 1)
        var fittedWidth = (root.availableTabWidth - bumperWidth - totalSpacing
            - root.stripMetrics.extraWidth) / tabCount
        return Math.max(root.terminalTabMinimumWidth,
            Math.min(root.terminalTabMaximumWidth, fittedWidth))
    }
    property string renamingTabId: ""
    property string lastPressedTabId: ""
    property real _heldTabWidth: 0
    property bool _heldOverflow: false
    property var _groupTransition: null
    property real _groupProgress: 1
    readonly property real bumperReservation: root.groupTween(
        _groupTransition?.startBumper, settledOverflow ? scrollButtonWidth : 0)
    readonly property bool tabsOverflowing: bumperReservation > 0
    readonly property real responsiveTerminalTabWidth: root.groupTween(
        _groupTransition?.startWidth, settledTabWidth)
    readonly property real groupTabStride: (vertical ? 34 : responsiveTerminalTabWidth) + terminalTabs.spacing
    readonly property real groupRevealExtent: _groupTransition ? root.groupTween(
        _groupTransition.startExtent, groupsById[_groupTransition.id]?.collapsed ? 0
            : _groupTransition.count * ((vertical ? 34 : settledTabWidth) + terminalTabs.spacing)) : 0
    property real _transitionViewportRight: 0
    property rect _selectionOrigin
    property real _selectionProgress: 1
    property double lastTabPressTime: 0
    property var selectedTabIds: []
    property string selectionAnchor: ""
    property string dragTabId: ""
    property string dragGroupId: ""
    property var dropTarget: null
    property point dragPoint

    readonly property var visibleTabs: tabs.filter(info => root.tabIsVisible(info))
    // Deterministic viewport-visible numbering (Scheme A: tabs inside collapsed
    // groups are skipped, so the remaining visible tabs get continuous 1..9).
    // Purely reactive on the strip geometry, so scrolling or group toggles
    // renumber the badges on the very same frame.
    readonly property var viewportShortcutTabs: {
        const spacing = terminalTabs.spacing
        const viewStart = root.vertical ? terminalTabFlick.contentY : terminalTabFlick.contentX
        const viewExtent = root.vertical ? terminalTabFlick.height : terminalTabFlick.width
        const viewEnd = viewStart + viewExtent
        const tabExtent = root.vertical ? 34 : root.responsiveTerminalTabWidth
        const primary = []
        const anyOverlap = []
        let pos = 0
        let previousGroup = ""
        for (const info of root.tabs) {
            const group = root.groupsById[info.groupId]
            if (group && info.groupId !== previousGroup)
                pos += (root.vertical ? 32 : root.groupHeaderWidth(group)) + spacing
            previousGroup = info.groupId
            if (group && group.collapsed)
                continue
            const itemStart = pos
            const itemEnd = pos + tabExtent
            pos += tabExtent + spacing
            if (viewExtent <= 0) {
                if (primary.length < 9)
                    primary.push(info)
                continue
            }
            const overlap = Math.max(0, Math.min(itemEnd, viewEnd) - Math.max(itemStart, viewStart))
            const leadingClipped = viewStart - itemStart
            if (overlap > 0 && anyOverlap.length < 9)
                anyOverlap.push(info)
            if (primary.length < 9 && tabExtent > 0 && overlap / tabExtent >= 0.5
                    && leadingClipped <= (root.vertical ? 10 : 14))
                primary.push(info)
        }
        if (primary.length > 0)
            return primary
        if (anyOverlap.length > 0)
            return anyOverlap.slice(0, 9)
        return root.visibleTabs.slice(0, 9)
    }
    function shortcutNumberForTab(tabId) {
        const numbered = root.viewportShortcutTabs
        for (let index = 0; index < numbered.length; ++index) {
            if (numbered[index].tabId === tabId)
                return index + 1
        }
        return 0
    }
    function tabDisplayTitle(info) {
        if (!info) return "终端"
        if (info.hasCustomTitle === true) return info.title || "终端"
        if (info.directory && String(info.directory).trim().length > 0) {
            var parts = String(info.directory).replace(/[\\/]+$/, "").split(/[\\/]/).filter(part => part.length > 0)
            return parts.length ? parts[parts.length - 1] : info.title || "PowerShell"
        }
        return info.title || "终端"
    }
    function groupTabCount(groupId) {
        return tabs.filter(info => info.groupId === groupId).length
    }
    function createGroup() {
        var ids = selectedTabIds.length ? selectedTabIds : [controller.activeTerminalTabId].filter(id => !!id)
        if (ids.length) editGroup(controller.createTerminalGroup(ids))
    }
    function groupColor(colorId) {
        return Theme.terminalGroupColor(colorId, root._visualPalette.darkMode)
    }
    function groupHeaderWidth(group) {
        return (group.title ? 96 : 28) + root.groupAddSize + Theme.space4
    }
    function tabIsVisible(info) {
        if (!info)
            return false
        var group = root.groupsById[info.groupId]
        return !group || !group.collapsed
    }
    function groupTween(from, to) {
        return _groupTransition ? from + (to - from) * _groupProgress : to
    }
    function finishGroupTransition() {
        if (!_groupTransition)
            return
        groupReveal.stop()
        _groupTransition = null
        _groupProgress = 1
        Qt.callLater(root.ensureActiveTerminalTabVisible)
    }
    function toggleGroup(groupId, pointer = false) {
        const group = root.groupsById[groupId]
        if (!group)
            return
        if (!pointer || Theme.reducedMotion || !root.visible || !root.enabled
                || root.tabLayoutTransition?.switching) {
            root.finishGroupTransition()
            root.controller.toggleTerminalGroup(groupId)
            return
        }
        const first = root.tabs.findIndex(info => info.groupId === groupId)
        const count = root.groupTabCount(groupId)
        if (!count)
            return
        if (root._groupTransition?.id !== groupId) {
            root.finishGroupTransition()
            root.stopTabTransitions()
        }
        const interrupted = !!root._groupTransition
        const startExtent = interrupted ? root.groupRevealExtent
            : group.collapsed ? 0 : count * root.groupTabStride
        const startWidth = root.responsiveTerminalTabWidth
        const startBumper = root.bumperReservation
        const scrollX = terminalTabFlick.contentX
        const scrollY = terminalTabFlick.contentY
        groupReveal.stop()
        terminalTabFlick.cancelFlick()
        root._groupProgress = 0
        root._groupTransition = {
            id: groupId, first: first, count: count, startExtent: startExtent,
            startWidth: startWidth, startBumper: startBumper,
            scrollX: scrollX, scrollY: scrollY
        }
        root._heldTabWidth = 0
        root.controller.toggleTerminalGroup(groupId)
        const updated = root.groupsById[groupId]
        if (!updated || updated.collapsed === group.collapsed) {
            root.finishGroupTransition()
            return
        }
        // Match the time left to travel after an interrupted toggle.
        const destination = updated.collapsed ? 0
            : count * ((root.vertical ? 34 : root.settledTabWidth) + terminalTabs.spacing)
        const distance = Math.abs(startExtent - destination)
        const openExtent = Math.max(count * root.groupTabStride, destination)
        groupReveal.duration = interrupted ? Math.round(Theme.motionStandard
            * Math.max(0.35, Math.min(1, distance / openExtent))) : Theme.motionStandard
        groupReveal.start()
    }
    function selectTab(tabId, modifiers) {
        var tabs = root.tabs
        if (modifiers & Qt.ShiftModifier) {
            root.lastPressedTabId = ""
            var anchor = root.tabIndex(root.selectionAnchor || root.controller.activeTerminalTabId)
            var end = root.tabIndex(tabId)
            if (anchor < 0 || !root.tabIsVisible(tabs[anchor]))
                anchor = end
            root.selectedTabIds = tabs.slice(Math.min(anchor, end), Math.max(anchor, end) + 1)
                .filter(root.tabIsVisible).map(tab => tab.tabId)
            root.selectionAnchor = tabs[anchor].tabId
        } else if (modifiers & Qt.ControlModifier) {
            root.lastPressedTabId = ""
            var selected = root.selectedTabIds.slice()
            var active = root.controller.activeTerminalTabId
            if (selected.length === 0 && active && root.tabIsVisible(tabs[root.tabIndex(active)]))
                selected.push(active)
            var index = selected.indexOf(tabId)
            if (index < 0)
                selected.push(tabId)
            else
                selected.splice(index, 1)
            root.selectedTabIds = selected
            root.selectionAnchor = tabId
        } else {
            root.selectedTabIds = []
            root.selectionAnchor = tabId
        }
    }
    function startDrag(tabId, groupId, item, point) {
        root.finishGroupTransition()
        root.dragTabId = tabId
        root.dragGroupId = groupId
        root.updateDrag(item, point)
    }
    function updateDrag(item, point) {
        root.dragPoint = item.mapToItem(terminalTabFlick, point.x, point.y)
        root.updateDropTarget()
    }
    function updateDropTarget() {
        root.dropTarget = null
        var point = root.dragPoint
        if (point.x < 0 || point.y < 0 || point.x > terminalTabFlick.width
                || point.y > terminalTabFlick.height)
            return
        point = terminalTabFlick.mapToItem(terminalTabs, point.x, point.y)
        for (var i = 0; i < tabRepeater.count; ++i) {
            var entry = tabRepeater.itemAt(i)
            if (!entry || !entry.visible)
                continue
            for (var item of [entry.headerItem, entry.tabItem]) {
                if (!item.visible)
                    continue
                var local = terminalTabs.mapToItem(item, point.x, point.y)
                var along = root.vertical ? local.y : local.x
                var across = root.vertical ? local.x : local.y
                var extent = root.vertical ? item.height : item.width
                var crossExtent = root.vertical ? item.width : item.height
                if (along < -2 || along > extent + 2 || across < 0 || across > crossExtent)
                    continue
                var position = along < extent * 0.25 ? -1 : along > extent * 0.75 ? 1 : 0
                if (root.dragGroupId && position === 0)
                    position = along < extent / 2 ? -1 : 1
                if (root.dragGroupId && entry.group) {
                    if (position < 0) {
                        while (!entry.firstInGroup)
                            entry = tabRepeater.itemAt(entry.index - 1)
                        item = entry.headerItem
                    } else if (entry.group.collapsed) {
                        item = entry.headerItem
                    } else {
                        while (!entry.lastInGroup)
                            entry = tabRepeater.itemAt(entry.index + 1)
                        item = entry.tabItem
                    }
                }
                root.dropTarget = { item: item, tabId: entry.tabInfo.tabId,
                    groupHeader: item === entry.headerItem, position: position }
                return
            }
        }
    }
    function finishDrag(commit) {
        var target = root.dropTarget
        var ids = root.selectedTabIds.includes(root.dragTabId)
            ? root.selectedTabIds : [root.dragTabId]
        var groupId = root.dragGroupId
        root.dropTarget = null
        root.dragTabId = ""
        root.dragGroupId = ""
        if (commit && target)
            root.controller.moveTerminalItems(ids, groupId, target.tabId,
                target.position, target.groupHeader)
    }
    function openGroupMenu(group, item, x, y, pointer = false) {
        groupMenu.groupId = group.groupId
        if (pointer)
            groupMenu.popupFromPointer(item, x, y)
        else
            groupMenu.popup(item, x, y)
    }
    function editGroup(groupId) {
        var group = root.groupsById[groupId]
        if (!group)
            return
        groupEditor.groupId = groupId
        groupEditor.colorId = group.color
        groupName.text = group.title
        groupEditor.open()
        groupName.forceActiveFocus()
        groupName.selectAll()
    }
    function confirmCloseGroup(group) {
        groupConfirmation.groupId = group.groupId
        groupConfirmation.groupName = group.title || "未命名分组"
        groupConfirmation.open()
    }

    function activateTab(tabId) {
        if (tabId !== root.controller.activeTerminalTabId)
            root.stopSelectionTransfer()
        root.controller.activateTerminalTab(tabId)
        root.terminalFocusRequested()
    }
    function activateTabFromPointer(tabId) {
        const activeId = root.controller.activeTerminalTabId
        const animate = tabId !== activeId && activeTabBackground.visible && !Theme.reducedMotion
        const origin = animate ? root.displayedSelectionBounds() : null
        root.activateTab(tabId)
        if (animate && root.controller.activeTerminalTabId !== activeId)
            root.transferSelectionFrom(origin)
    }
    function activateRelativeTab(offset) {
        root.stopSelectionTransfer()
        root.controller.activateRelativeTerminalTab(offset)
        root.terminalFocusRequested()
    }
    function createTab(pointer = false) {
        root.changeTabs(() => root.controller.createTerminalTab(), pointer)
        root.terminalFocusRequested()
    }
    function createTabInGroup(groupId, pointer = false) {
        root.changeTabs(() => root.controller.createTerminalTabInGroup(groupId), pointer)
        root.terminalFocusRequested()
    }
    function openActiveDirectory() {
        if (typeof root.controller.openDirectoryInExplorer === "function"
                && !root.controller.openDirectoryInExplorer(activeTerminalDirectory))
            root.toastRequested("无法打开目录：" + activeTerminalDirectory, true)
        root.terminalFocusRequested()
    }
    function closeTab(tabId, pointer = false, holdWidth = false) {
        root.changeTabs(() => root.controller.closeTerminalTab(tabId), pointer, holdWidth)
        root.terminalFocusRequested()
    }

    function tabStripItems() {
        const items = []
        for (let index = 0; index < tabRepeater.count; ++index) {
            const entry = tabRepeater.itemAt(index)
            if (entry?.showTab)
                items.push(entry.tabItem)
            if (entry?.showHeader)
                items.push(entry.headerItem)
        }
        return items
    }

    function tabStripPosition(item) {
        const point = item.mapToItem(root, 0, 0)
        return root.vertical ? point.y : point.x
    }

    function displayedSelectionBounds() {
        return terminalTabFlick.contentItem.mapToItem(root, activeTabBackground._visualRect)
    }

    function stopSelectionTransfer() {
        selectionTransfer.stop()
        root._selectionProgress = 1
    }

    function transferSelectionFrom(origin) {
        root._selectionOrigin = root.mapToItem(terminalTabFlick.contentItem, origin)
        root._selectionProgress = 0
        selectionTransfer.start()
    }

    function stopTabTransitions() {
        root.stopSelectionTransfer()
        trailingMotion.stop()
        viewportHold.stop()
        root._transitionViewportRight = 0
        for (const item of root.tabStripItems())
            item.transition.stop()
        for (const visual of leavingTabs.children)
            visual.destroy()
    }

    function changeTabs(action, pointer = false, holdWidth = false) {
        root.finishGroupTransition()
        if (!pointer || !root.visible || Theme.reducedMotion) {
            root.stopTabTransitions()
            root._heldTabWidth = 0
            return action()
        }

        terminalTabs.forceLayout()
        const previous = new Map()
        const oldIds = new Set(root.tabs.map(info => info.tabId))
        const activeId = root.controller.activeTerminalTabId
        const heldTabWidth = root._heldTabWidth
        const heldOverflow = root._heldOverflow
        const wasOverflowing = root.tabsOverflowing
        const oldViewportRight = terminalTabFlick.x + terminalTabFlick.width
        const oldActionsX = horizontalTrailingActions.x + trailingMotion.offset
        const selectionOrigin = activeTabBackground.visible ? root.displayedSelectionBounds() : null
        for (const item of root.tabStripItems()) {
            const position = root.tabStripPosition(item)
            previous.set(item.transition.key, { position, reveal: item.transition.reveal,
                departure: item.departureVisual ? item.departureVisual() : null })
        }
        if (holdWidth && !root.vertical && stripHover.hovered) {
            root._heldOverflow = root.tabsOverflowing
            root._heldTabWidth = root.responsiveTerminalTabWidth
        } else {
            root._heldTabWidth = 0
        }

        const result = action()
        const newIds = new Set(root.tabs.map(info => info.tabId))
        const changed = oldIds.size !== newIds.size || [...oldIds].some(id => !newIds.has(id))
        if (!changed) {
            root._heldOverflow = heldOverflow
            root._heldTabWidth = heldTabWidth
            return result
        }
        if (!root.tabs.length)
            root._heldTabWidth = 0

        root.stopSelectionTransfer()
        trailingMotion.stop()
        viewportHold.stop()
        root._transitionViewportRight = 0
        terminalTabs.forceLayout()
        if (!root.vertical && root.showStripControls && !wasOverflowing && !root.tabsOverflowing) {
            const offset = oldActionsX - horizontalTrailingActions.x
            trailingMotion.play(offset, 1, false)
            if (offset > 0) {
                // Keep outgoing tab positions visible while the controls slide left.
                root._transitionViewportRight = oldViewportRight
            }
        }
        if (root._transitionViewportRight > 0 || root._heldTabWidth > 0)
            viewportHold.start()
        const items = root.tabStripItems()
        for (const item of items)
            item.transition.stop()
        root.ensureActiveTerminalTabVisible()

        for (const item of items) {
            const old = previous.get(item.transition.key)
            if (old) {
                item.transition.play(old.position - root.tabStripPosition(item), old.reveal, false)
            } else if (item.tabInfo && !oldIds.has(item.tabInfo.tabId)) {
                item.transition.play(Theme.space4, 0, true)
            }
        }
        const next = activeTabBackground.currentItem
        if (selectionOrigin && next && activeId !== next.tabInfo.tabId)
            root.transferSelectionFrom(selectionOrigin)
        for (const old of previous.values()) {
            const visual = old.departure
            if (visual && !newIds.has(visual.tabId)) {
                visual.selected = visual.selected && !next
                departureFace.createObject(leavingTabs, { visual, opacity: old.reveal })
            }
        }
        return result
    }
    function beginRename(tabId) { root.renamingTabId = tabId }
    function handleTabPress(tabId) {
        var now = Date.now()
        if (root.lastPressedTabId === tabId && now - root.lastTabPressTime <= 500) {
            root.lastPressedTabId = ""
            root.lastTabPressTime = 0
            root.beginRename(tabId)
            return
        }
        root.lastPressedTabId = tabId
        root.lastTabPressTime = now
        root.activateTabFromPointer(tabId)
    }
    function finishRename(tabId, title) {
        if (root.renamingTabId !== tabId)
            return
        root.controller.renameTerminalTab(tabId, title)
        root.renamingTabId = ""
        root.terminalFocusRequested()
    }
    function cancelRename(tabId) {
        if (root.renamingTabId !== tabId)
            return
        root.renamingTabId = ""
        root.terminalFocusRequested()
    }
    function tabIndex(tabId) {
        var tabs = root.tabs
        for (var index = 0; index < tabs.length; ++index) {
            if (tabs[index].tabId === tabId)
                return index
        }
        return -1
    }
    function ensureActiveTerminalTabVisible() {
        if (!root.visible || root._groupTransition || root.dragTabId || root.dragGroupId)
            return
        var index = root.tabIndex(root.controller.activeTerminalTabId)
        var entry = tabRepeater.itemAt(index)
        if (!entry)
            return
        var item = entry.tabItem
        if (!item.visible) {
            while (index > 0
                    && root.tabs[index - 1].groupId === entry.tabInfo.groupId)
                --index
            item = tabRepeater.itemAt(index).headerItem
        }
        var position = item.mapToItem(terminalTabFlick.contentItem, 0, 0)
        if (root.vertical)
            position.y -= item.transition.offset
        else
            position.x -= item.transition.offset
        if (root.vertical) {
            var bottom = position.y + item.height
            var maximumY = Math.max(0, terminalTabFlick.contentHeight - terminalTabFlick.height)
            var y = Math.min(maximumY, terminalTabFlick.contentY)
            if (position.y < y)
                y = position.y
            else if (bottom > y + terminalTabFlick.height)
                y = bottom - terminalTabFlick.height
            terminalTabFlick.contentY = Math.max(0, Math.min(maximumY, y))
            return
        }
        var maximumContentX = Math.max(0,
            terminalTabFlick.contentWidth - terminalTabFlick.width)
        if (maximumContentX <= 0) {
            terminalTabFlick.contentX = 0
            return
        }
        terminalTabFlick.contentX = Math.max(0,
            Math.min(maximumContentX, terminalTabFlick.contentX))
        var tabLeft = position.x
        var tabRight = tabLeft + item.width
        var viewportLeft = terminalTabFlick.contentX
        var viewportRight = viewportLeft + terminalTabFlick.width
        if (tabLeft < viewportLeft)
            terminalTabFlick.contentX = Math.max(0, tabLeft)
        else if (tabRight > viewportRight)
            terminalTabFlick.contentX = Math.min(maximumContentX,
                tabRight - terminalTabFlick.width)
    }
    function scrollTerminalTabs(delta) {
        var maximumContentX = Math.max(0,
            terminalTabFlick.contentWidth - terminalTabFlick.width)
        terminalTabFlick.contentX = Math.max(0,
            Math.min(maximumContentX, terminalTabFlick.contentX + delta))
    }

    Shortcut { sequence: "Ctrl+Shift+T"; context: Qt.WindowShortcut; enabled: root.shortcutsEnabled && root.controller.canCreateTerminalTab; onActivated: root.createTab() }
    Shortcut { sequence: "Ctrl+Shift+W"; context: Qt.WindowShortcut; enabled: root.shortcutsEnabled; onActivated: root.closeTab(root.controller.activeTerminalTabId) }
    Shortcut { sequence: "Ctrl+Tab"; context: Qt.WindowShortcut; enabled: root.shortcutsEnabled; onActivated: root.activateRelativeTab(1) }
    Shortcut { sequence: "Ctrl+Shift+Tab"; context: Qt.WindowShortcut; enabled: root.shortcutsEnabled; onActivated: root.activateRelativeTab(-1) }

    Repeater {
        model: 9
        delegate: Item {
            id: numberShortcut
            required property int index
            Shortcut {
                // All nine digits stay enabled while shortcuts are on so
                // unmapped digits are swallowed silently and never leak an
                // ESC+digit escape sequence into PowerShell PSReadLine.
                sequence: "Alt+" + (numberShortcut.index + 1)
                context: Qt.WindowShortcut
                autoRepeat: false
                enabled: root.shortcutsEnabled
                onActivated: {
                    const target = root.viewportShortcutTabs[numberShortcut.index]
                    if (target)
                        root.activateTab(target.tabId)
                }
            }
        }
    }
    onWidthChanged: {
        root._heldTabWidth = 0
        Qt.callLater(root.ensureActiveTerminalTabVisible)
    }
    onHeightChanged: Qt.callLater(root.ensureActiveTerminalTabVisible)
    onVerticalChanged: {
        root._heldTabWidth = 0
        root.finishGroupTransition()
    }
    onEnabledChanged: if (!enabled) root.finishGroupTransition()
    onVisibleChanged: {
        if (visible) {
            Qt.callLater(root.ensureActiveTerminalTabVisible)
        } else {
            root._heldTabWidth = 0
            root.finishGroupTransition()
            root.stopTabTransitions()
            root.renamingTabId = ""
            root.selectedTabIds = []
            root.finishDrag(false)
        }
    }
    Connections {
        target: Theme
        function onReducedMotionChanged() {
            if (Theme.reducedMotion) {
                root._heldTabWidth = 0
                root.finishGroupTransition()
                root.stopTabTransitions()
            }
        }
    }
    Connections {
        target: root.controller
        function onTerminalGroupCreatedByDrop(groupId) {
            if (root.visible && root.enabled)
                root.editGroup(groupId)
        }
        function onTerminalTabsChanged() {
            root.selectedTabIds = root.selectedTabIds.filter(id => {
                var index = root.tabIndex(id)
                return index >= 0 && root.tabIsVisible(root.tabs[index])
            })
            Qt.callLater(root.ensureActiveTerminalTabVisible)
        }
    }

    NumberAnimation {
        id: groupReveal
        target: root
        property: "_groupProgress"
        from: 0
        to: 1
        easing.type: Easing.InOutCubic
        onFinished: root.finishGroupTransition()
    }
    NumberAnimation {
        id: selectionTransfer
        target: root
        property: "_selectionProgress"
        to: 1
        duration: Theme.motionStandard
        easing.type: Easing.BezierSpline
        easing.bezierCurve: Theme.motionEaseInOut
    }
    Timer {
        id: viewportHold
        interval: Theme.motionStandard
        onTriggered: {
            root._transitionViewportRight = 0
            if (!stripHover.hovered)
                root._heldTabWidth = 0
        }
    }

    component TabPositionMotion: QtObject {
        id: motion
        required property string key
        property real offset: 0
        property real reveal: 1
        onKeyChanged: stop()

        function stop() {
            move.stop()
            fade.stop()
            offset = 0
            reveal = 1
        }

        function play(distance, opacity, entering) {
            offset = distance
            reveal = opacity
            if (Math.abs(distance) > 0.01) {
                move.duration = entering ? Theme.motionFast : Theme.motionStandard
                move.easing.bezierCurve = entering ? Theme.motionEaseOut : Theme.motionEaseInOut
                move.start()
            } else {
                offset = 0
            }
            if (reveal < 1)
                fade.start()
        }

        property NumberAnimation moveAnimation: NumberAnimation {
            id: move
            target: motion
            property: "offset"
            to: 0
            easing.type: Easing.BezierSpline
        }
        property NumberAnimation fadeAnimation: NumberAnimation {
            id: fade
            target: motion
            property: "reveal"
            to: 1
            duration: Theme.motionFast
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.motionEaseOut
        }
    }

    function changeLayout(layout, fromPointer) {
        if (tabLayoutTransition)
            tabLayoutTransition.requestLayout(layout, fromPointer)
        else
            controller.setTerminalTabLayout(layout)
        terminalFocusRequested()
    }

    component StripDragHandler: DragHandler {
        id: handler
        required property Item sourceItem
        required property string tabId
        property string groupId: ""
        target: null
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        acceptedButtons: Qt.LeftButton
        acceptedModifiers: Qt.NoModifier
        grabPermissions: PointerHandler.CanTakeOverFromItems
        onGrabChanged: function(transition, point) {
            if (transition === PointerDevice.GrabExclusive)
                root.startDrag(tabId, groupId, sourceItem, centroid.position)
            else if (transition === PointerDevice.UngrabExclusive)
                root.finishDrag(true)
            else if (transition === PointerDevice.CancelGrabExclusive)
                root.finishDrag(false)
        }
        onActiveTranslationChanged: if (active)
            root.updateDrag(sourceItem, centroid.position)
    }

    component DropMark: Rectangle {
        id: mark
        required property Item item
        readonly property bool matches: root.dropTarget?.item === item
        readonly property int position: matches ? root.dropTarget.position : 0
        visible: matches
        z: 5
        x: root.vertical || position <= 0 ? 0 : item.width - 3
        y: !root.vertical || position <= 0 ? 0 : item.height - 3
        width: root.vertical || position === 0 ? item.width : 3
        height: !root.vertical || position === 0 ? item.height : 3
        radius: Theme.radiusTiny
        color: position === 0 ? "transparent" : _visualPalette.primary
        border.color: _visualPalette.primary
        border.width: position === 0 ? 2 : 0
    }

    Timer {
        interval: 40
        repeat: true
        running: root.dragTabId !== "" || root.dragGroupId !== ""
        onTriggered: {
            var point = root.dragPoint
            var position = root.vertical ? point.y : point.x
            var extent = root.vertical ? terminalTabFlick.height : terminalTabFlick.width
            if (position < 0 || position > extent)
                return
            var delta = position < 18 ? -12 : position > extent - 18 ? 12 : 0
            if (!delta)
                return
            if (root.vertical)
                terminalTabFlick.contentY = Math.max(0,
                    Math.min(terminalTabFlick.contentHeight - extent, terminalTabFlick.contentY + delta))
            else
                root.scrollTerminalTabs(delta)
            root.updateDropTarget()
        }
    }

    component AddTabButton: PrimaryButton {
        property color hoverBackground: _visualPalette.navigationHover
        property color pressedBackground: hoverBackground
        implicitWidth: Theme.captionActionHeight
        implicitHeight: Theme.captionActionHeight
        compact: true
        showHoverTips: false
        captionAction: !root.vertical && _visualPalette.glassMode
        captionSelected: activeFocus
        radius: Theme.radiusSmall
        border.width: 0
        tonal: true
        color: captionAction ? "transparent"
            : pressed ? pressedBackground : hovered || activeFocus ? hoverBackground : "transparent"
        foregroundColor: _visualPalette.chromeForeground
        iconName: "add"
        glyphSize: root.stripActionIconSize
        enabled: root.controller.canCreateTerminalTab
        disabledOpacity: 0.4
        Accessible.role: Accessible.Button
        Accessible.name: text
    }

    component TabScrollButton: Button {
        id: scrollButton
        property string glyph
        width: root.scrollButtonWidth
        height: 28
        anchors.verticalCenter: parent.verticalCenter
        visible: root.tabsOverflowing
        focusPolicy: Qt.NoFocus
        padding: 0
        autoRepeat: true
        autoRepeatDelay: 400
        autoRepeatInterval: 75
        opacity: enabled ? 1 : 0.35
        Accessible.name: text
        PressFeedback {
            id: pressFeedback
            pressed: scrollButton.pressed
        }
        contentItem: Item {}
        background: HoverTips {
            cornerRadius: Theme.radiusTiny
            hovered: scrollButton.hovered
            activationSource: scrollButton
            controlScale: pressFeedback.scale
            text: scrollButton.text
            background: Rectangle {
                anchors.fill: parent
                radius: Theme.radiusTiny
                color: scrollButton.hovered || scrollButton.down
                    ? _visualPalette.navigationHover : "transparent"
            }
            foreground: MaterialIcon {
                objectName: "terminalTabScrollIcon"
                anchors.fill: parent
                icon: scrollButton.glyph
                iconSize: root.inTitleBar ? Theme.captionGlyphSize : 12
                color: _visualPalette.chromeForeground
            }
        }
    }

    TabScrollButton {
        id: scrollBackwardButton
        objectName: "terminalTabsScrollBackward"
        visible: root.tabsOverflowing && root.captionLayoutProgress === 0
        opacity: root.bumperReservation / width * (enabled ? 1 : 0.35)
        x: 0
        text: "向左滚动标签"
        glyph: "chevron_left"
        enabled: terminalTabFlick.contentX > 0.5
        // Match the WinUI TabView bumpers' 50-DIP step, including press-and-hold.
        onClicked: root.scrollTerminalTabs(-50)
    }

    TabScrollButton {
        id: scrollForwardButton
        objectName: "terminalTabsScrollForward"
        visible: root.tabsOverflowing && root.captionLayoutProgress === 0
        opacity: root.bumperReservation / width * (enabled ? 1 : 0.35)
        x: root.showStripControls ? horizontalTrailingActions.x - terminalTabs.spacing - width
            : root.width - width
        text: "向右滚动标签"
        glyph: "chevron_right"
        enabled: terminalTabFlick.contentX
            < terminalTabFlick.contentWidth - terminalTabFlick.width - 0.5
        onClicked: root.scrollTerminalTabs(50)
    }

    Item {
        id: leavingTabs
        anchors.fill: parent
        z: -0.5
        enabled: false
        clip: true
        Accessible.ignored: true
    }

    Component {
        id: departureFace
        Item {
            id: departure
            required property var visual
            objectName: "terminalTabDeparture_" + visual.tabId
            x: visual.viewport.x; y: visual.viewport.y
            width: visual.viewport.width; height: visual.viewport.height
            clip: true

            Rectangle {
                x: departure.visual.bounds.x; y: departure.visual.bounds.y
                width: departure.visual.bounds.width; height: departure.visual.bounds.height
                radius: Theme.radiusSmall
                color: departure.visual.selected && !_visualPalette.glassMode
                    ? root.selectedBackground : departure.visual.background
                border.width: departure.visual.selected && !root.vertical && !_visualPalette.glassMode && _visualPalette.darkMode ? 1 : 0
                border.color: _visualPalette.terminalTabBorder
                GlassListHighlight {
                    anchors.fill: parent
                    cornerRadius: Theme.radiusSmall
                    selected: departure.visual.selected
                    hovered: departure.visual.hovered
                    hoverColor: _visualPalette.terminalForeground
                }
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: root.vertical ? root.tabPadding : 6
                    anchors.topMargin: root.vertical ? root.tabPadding : root.horizontalTabVerticalPadding
                    anchors.bottomMargin: anchors.topMargin
                    spacing: root.vertical ? 8 : 6
                    MaterialIcon { icon: "terminal"; iconSize: root.tabIconSize; color: departure.visual.foreground }
                    Text {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: departure.visual.title
                        color: departure.visual.foreground
                        font.pixelSize: Theme.fontSupporting
                        font.weight: departure.visual.fontWeight
                        elide: Text.ElideRight
                    }
                    Item {
                        Layout.preferredWidth: parent.height
                        Layout.preferredHeight: parent.height
                        Rectangle {
                            anchors.centerIn: parent
                            width: 6; height: 6; radius: 3
                            opacity: departure.visual.statusOpacity
                            color: departure.visual.statusColor
                        }
                        Rectangle {
                            anchors.fill: parent
                            radius: Theme.radiusTiny
                            opacity: departure.visual.closeOpacity
                            color: departure.visual.closeBackground
                            MaterialIcon {
                                anchors.centerIn: parent
                                icon: "close"; iconSize: root.tabCloseIconSize
                                color: departure.visual.closeForeground
                            }
                        }
                    }
                }
            }
            NumberAnimation on opacity {
                to: 0
                duration: Theme.motionFast
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.motionEaseOut
                onFinished: departure.destroy()
            }
        }
    }

    Item {
        id: captionTabClip
        objectName: "terminalCaptionTabClip"
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        // Reveal the settled viewport without changing the Flickable's scroll bounds.
        // Resizing it here would chase the active tab on every frame of an overflowing strip.
        width: Math.max(0, terminalTabFlick.x + terminalTabFlick.width + Math.min(0, root.captionActionOffset))
        clip: true
    }

    Flickable {
        id: terminalTabFlick
        objectName: "terminalTabFlick"
        parent: root.inTitleBar && !root.vertical ? captionTabClip : root
        x: root.vertical ? root.verticalContentX + 6 : root.bumperReservation
        anchors.top: parent.top
        anchors.topMargin: root.vertical ? 6 : 0
        anchors.bottom: parent.bottom
        anchors.bottomMargin: root.vertical ? 34 : 0
        width: root.vertical ? Math.max(0, root.effectiveVerticalWidth - 12)
            : Math.max(0, root._transitionViewportRight - x,
                (root.showStripControls ? horizontalTrailingActions.x - terminalTabs.spacing : root.width)
                    - root.bumperReservation - x)
        opacity: root.captionTabOpacity
        // Retain the current scroll range while the real content contracts.
        contentWidth: root.vertical ? width : Math.max(terminalTabs.stripWidth,
            root._groupTransition ? root._groupTransition.scrollX + width : 0)
        contentHeight: root.vertical ? Math.max(terminalTabs.stripHeight,
            root._groupTransition ? root._groupTransition.scrollY + height : 0) : height
        clip: true
        interactive: root.vertical ? contentHeight > height : contentWidth > width
        acceptedButtons: Qt.NoButton
        flickableDirection: root.vertical ? Flickable.VerticalFlick : Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        onWidthChanged: Qt.callLater(root.ensureActiveTerminalTabVisible)
        onContentWidthChanged: Qt.callLater(root.ensureActiveTerminalTabVisible)
        onContentHeightChanged: Qt.callLater(root.ensureActiveTerminalTabVisible)
        ScrollBar.vertical: ScrollBar { policy: root.vertical ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff }
        HoverHandler {
            id: stripHover
            onHoveredChanged: if (!hovered && !viewportHold.running) root._heldTabWidth = 0
        }
        MouseArea {
            objectName: "terminalTabBlankArea"
            z: -1
            width: terminalTabFlick.width
            height: Math.max(terminalTabFlick.height, terminalTabFlick.contentHeight)
            visible: root.vertical
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onDoubleClicked: if (root.controller.canCreateTerminalTab) root.createTab(true)
            onClicked: function(mouse) {
                if (mouse.button === Qt.RightButton)
                    blankMenu.popupFromPointer(this, mouse.x, mouse.y)
            }
        }
        SlidingSelection {
            id: activeTabBackground
            objectName: "terminalTabSelectionBackground"
            z: -0.5
            currentItem: terminalTabs.children.find(entry => entry.showTab
                && entry.tabInfo.tabId === root.controller.activeTerminalTabId)?.tabItem ?? null
            targetRect: currentItem ? currentItem.selectionStripRect : Qt.rect(0, 0, 0, 0)
            _visualRect: {
                if (!currentItem || root._selectionProgress >= 1)
                    return targetRect
                const from = root._selectionOrigin
                const to = currentItem.stripRect
                const t = root._selectionProgress
                return Qt.rect(from.x + (to.x - from.x) * t, from.y + (to.y - from.y) * t,
                    from.width + (to.width - from.width) * t, from.height + (to.height - from.height) * t)
            }
            opacity: currentItem && root._selectionProgress >= 1 ? currentItem.transition.reveal : 1
            visible: currentItem !== null && !currentItem.selectionInHoverTip
            color: _visualPalette.glassMode ? "transparent" : root.selectedBackground
            border.width: !_visualPalette.glassMode && !root.vertical && _visualPalette.darkMode ? 1 : 0
            border.color: _visualPalette.terminalTabBorder

            GlassListHighlight {
                anchors.fill: parent
                cornerRadius: activeTabBackground.radius
                selected: true
                tintColor: root.selectedBackground
                opacityFloor: 0.86
            }
        }
        Grid {
            id: terminalTabs
            objectName: "terminalTabs"
            columns: root.vertical ? 1 : Math.max(1, root.tabs.length)
            anchors.bottom: root.vertical ? undefined : parent.bottom
            anchors.top: root.vertical ? parent.top : undefined
            spacing: Theme.space4
            rowSpacing: 0
            columnSpacing: 0
            // Each entry owns its trailing gap so a partially revealed entry can
            // advance through the gap without the positioner inserting it in one frame.
            readonly property real trailingGap: {
                for (let i = children.length - 1; i >= 0; --i) {
                    if (children[i].visible && children[i].trailingGap !== undefined)
                        return children[i].trailingGap
                }
                return 0
            }
            readonly property real stripWidth: Math.max(0, implicitWidth - (root.vertical ? 0 : trailingGap))
            readonly property real stripHeight: Math.max(0, implicitHeight - (root.vertical ? trailingGap : 0))
            Repeater {
                id: tabRepeater
                model: root.tabs.length
                delegate: Item {
                    id: entry
                    required property int index
                    readonly property var tabInfo: root.tabs[index] || ({})
                    readonly property var group: root.groupsById[tabInfo.groupId]
                    readonly property bool firstInGroup: !!group && (index === 0
                        || root.tabs[index - 1]?.groupId !== tabInfo.groupId)
                    readonly property bool lastInGroup: !!group
                        && root.tabs[index + 1]?.groupId !== tabInfo.groupId
                    readonly property var groupTransition: group && root._groupTransition?.id === tabInfo.groupId
                        ? root._groupTransition : null
                    readonly property real tabSpan: groupTransition
                        ? Math.max(0, Math.min(root.groupTabStride,
                            root.groupRevealExtent - (index - groupTransition.first) * root.groupTabStride))
                        : root.tabIsVisible(tabInfo) ? root.groupTabStride : 0
                    readonly property bool showTab: tabSpan > 0
                    readonly property bool showHeader: firstInGroup
                    readonly property real headerSpan: !showHeader ? 0
                        : (root.vertical ? groupHeader.height : groupHeader.width) + terminalTabs.spacing
                    readonly property real trailingGap: showTab
                        ? Math.max(0, tabSpan - (root.groupTabStride - terminalTabs.spacing)) : terminalTabs.spacing
                    readonly property int verticalGroupInset: root.vertical && group ? Theme.space8 : 0
                    readonly property color accent: root.groupColor(group?.color)
                    readonly property alias headerItem: groupHeader
                    readonly property alias tabItem: tab
                    visible: showTab || showHeader
                    width: root.vertical ? terminalTabFlick.width : headerSpan + tabSpan
                    height: root.vertical ? headerSpan + tabSpan : root.height

                    Control {
                        id: groupHeader
                        property alias transition: headerMotion
                        TabPositionMotion { id: headerMotion; key: "group:" + (entry.group?.groupId || "") }
                        transform: Translate {
                            x: root.vertical ? 0 : headerMotion.offset
                            y: root.vertical ? headerMotion.offset : 0
                        }
                        objectName: entry.firstInGroup ? "terminalGroup_" + entry.group.groupId : ""
                        visible: entry.showHeader
                        width: root.vertical ? entry.width : entry.group ? root.groupHeaderWidth(entry.group) : 0
                        height: root.vertical ? 32 : root.height
                        padding: 0
                        hoverEnabled: true
                        activeFocusOnTab: true
                        readonly property bool collapsedActive: !!entry.group?.active && (entry.groupTransition
                            ? !activeTabBackground.currentItem?.visible : !!entry.group.collapsed)
                        readonly property string text: entry.group?.title || "未命名分组"
                        Accessible.role: Accessible.Button
                        Accessible.name: text + (collapsedActive ? "，当前终端所在分组" : "")
                        Accessible.description: entry.group?.collapsed ? "已折叠" : "已展开"
                        Accessible.onPressAction: toggleGroup()
                        function toggleGroup() { root.toggleGroup(entry.group.groupId) }
                        Keys.onReturnPressed: toggleGroup()
                        Keys.onSpacePressed: toggleGroup()
                        Keys.onPressed: function(event) {
                            if (event.key === Qt.Key_Menu) {
                                root.openGroupMenu(entry.group, groupHeader, 0, height)
                                event.accepted = true
                            }
                        }
                        background: Rectangle {
                            anchors.fill: parent
                            radius: Theme.radiusSmall
                            color: Qt.alpha(entry.accent, groupHeader.hovered || groupHeader.collapsedActive ? 0.24 : 0.12)
                            border.width: groupHeader.activeFocus || groupHeader.collapsedActive ? 1 : 0
                            border.color: entry.accent
                        }
                        contentItem: RowLayout {
                            spacing: 6
                            MaterialIcon {
                                Layout.leftMargin: 6
                                visible: root.vertical
                                icon: "expand_more"
                                rotation: {
                                    const motion = entry.groupTransition
                                    return motion ? -90 * (1 - root.groupRevealExtent / (motion.count * root.groupTabStride))
                                        : entry.group?.collapsed ? -90 : 0
                                }
                                iconSize: 14
                                color: entry.accent
                            }
                            Rectangle {
                                Layout.leftMargin: root.vertical ? 0 : entry.group?.title ? 8 : 10
                                Layout.preferredWidth: 8
                                Layout.preferredHeight: 8
                                radius: Theme.radiusTiny
                                color: entry.accent
                            }
                            Text {
                                Layout.fillWidth: true
                                Layout.rightMargin: 6
                                visible: root.vertical || !!entry.group?.title
                                text: groupHeader.text
                                color: root.vertical ? _visualPalette.terminalForeground : _visualPalette.chromeForeground
                                font.pixelSize: Theme.fontSupporting
                                elide: Text.ElideRight
                            }
                            Rectangle {
                                visible: root.vertical
                                Layout.preferredWidth: groupCount.implicitWidth + 8
                                Layout.preferredHeight: 18
                                radius: 9
                                color: Qt.alpha(entry.accent, 0.15)
                                Text {
                                    id: groupCount
                                    anchors.centerIn: parent
                                    text: entry.group ? root.groupTabCount(entry.group.groupId) : ""
                                    font.pixelSize: Theme.fontSmall
                                    color: _visualPalette.textSecondary
                                }
                            }
                            AddTabButton {
                                id: groupAdd
                                objectName: "terminalGroupAdd_" + (entry.group?.groupId || "")
                                Layout.preferredWidth: root.groupAddSize
                                Layout.preferredHeight: root.groupAddSize
                                Layout.rightMargin: Theme.space4
                                text: "在组内新建终端"
                                backgroundInset: root.vertical ? 0 : root.horizontalTabVerticalPadding
                                showHoverTips: !root.vertical
                                foregroundColor: root.vertical ? _visualPalette.terminalForeground : _visualPalette.chromeForeground
                                hoverBackground: root.vertical ? Qt.alpha(entry.accent, 0.18) : _visualPalette.navigationHover
                                pressedBackground: root.vertical ? Qt.alpha(entry.accent, 0.32) : hoverBackground
                                activeFocusOnTab: true
                                Accessible.onPressAction: if (enabled) clicked()
                                Keys.onSpacePressed: if (enabled) clicked()
                                Keys.onReturnPressed: if (enabled) clicked()
                                Keys.onEnterPressed: if (enabled) clicked()
                                onClicked: root.createTabInGroup(entry.group.groupId, pointerActivating)
                            }
                        }
                        TapHandler {
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            onTapped: function(eventPoint, button) {
                                if (button === Qt.RightButton) {
                                    root.openGroupMenu(entry.group, groupHeader,
                                        eventPoint.position.x, eventPoint.position.y, true)
                                } else if (!groupAdd.contains(groupAdd.mapFromItem(groupHeader, eventPoint.position))) {
                                    groupHeader.forceActiveFocus(Qt.MouseFocusReason)
                                    root.toggleGroup(entry.group.groupId, true)
                                }
                            }
                        }
                        StripDragHandler {
                            sourceItem: groupHeader
                            tabId: entry.tabInfo.tabId
                            groupId: entry.tabInfo.groupId || ""
                        }
                        DropMark { item: groupHeader }
                    }

                    Item {
                        id: tabClip
                        x: root.vertical ? 0 : entry.headerSpan
                        y: root.vertical ? entry.headerSpan : 0
                        width: root.vertical ? entry.width : entry.tabSpan
                        height: root.vertical ? entry.tabSpan : entry.height
                        clip: !!entry.groupTransition && entry.tabSpan < root.groupTabStride
                    }

                    Rectangle {
                        parent: tabClip
                        objectName: "terminalGroupIndicator_" + entry.tabInfo.tabId
                        z: 2
                        visible: !!entry.group && entry.showTab
                        x: root.vertical ? 1 : tab.x
                        y: root.vertical ? tab.y : tab.y + tab.height - height
                        width: root.vertical ? 3 : tab.width + (entry.lastInGroup ? 0 : terminalTabs.spacing)
                        height: root.vertical ? tab.height + (entry.lastInGroup ? 0 : terminalTabs.spacing) : 2
                        radius: Math.min(width, height) / 2
                        color: entry.accent
                        opacity: tab.transition.reveal
                        transform: Translate {
                            x: root.vertical ? 0 : tab.transition.offset
                            y: root.vertical ? tab.transition.offset : 0
                        }
                    }

                    Item {
                        id: tab
                        parent: tabClip
                        property alias radius: tabBackground.radius
                        property alias color: tabBackground.color
                        property alias transition: tabMotion
                        TabPositionMotion { id: tabMotion; key: "tab:" + (tab.tabInfo.tabId || "") }
                        readonly property var tabInfo: entry.tabInfo
                        readonly property bool selected: tabInfo.active === true
                        readonly property int shortcutNumber: root.shortcutNumberForTab(tabInfo.tabId)
                        readonly property bool multiSelected: root.selectedTabIds.includes(tabInfo.tabId)
                        readonly property bool selectionInHoverTip: selected && tabTip.inOverlay
                        readonly property rect stripRect: Qt.rect(terminalTabs.x + entry.x + tabClip.x + x,
                            terminalTabs.y + entry.y + tabClip.y + y, width, height)
                        readonly property rect visualStripRect: Qt.rect(stripRect.x + (root.vertical ? 0 : tabMotion.offset),
                            stripRect.y + (root.vertical ? tabMotion.offset : 0), width, height)
                        readonly property rect selectionStripRect: !entry.groupTransition ? visualStripRect
                            : Qt.rect(visualStripRect.x, visualStripRect.y,
                                root.vertical ? width : Math.min(width, entry.tabSpan),
                                root.vertical ? Math.min(height, entry.tabSpan) : height)
                        readonly property bool activeForeground: entry.groupTransition ? selected : activeTabBackground.visible
                            ? activeTabBackground.coversRect(visualStripRect) : selected
                        opacity: tabMotion.reveal
                        transform: Translate {
                            x: root.vertical ? 0 : tabMotion.offset
                            y: root.vertical ? tabMotion.offset : 0
                        }

                        function departureVisual() {
                            const bounds = tab.mapToItem(terminalTabFlick, Qt.rect(0, 0, width, height))
                            if (bounds.x >= terminalTabFlick.width || bounds.y >= terminalTabFlick.height
                                    || bounds.x + bounds.width <= 0 || bounds.y + bounds.height <= 0)
                                return null
                            return {
                                tabId: tabInfo.tabId, selected: selected, hovered: !selected && tabHover.hovered,
                                viewport: terminalTabFlick.mapToItem(root, Qt.rect(0, 0, terminalTabFlick.width, terminalTabFlick.height)),
                                bounds,
                                title: tabTitle.visible ? tabTitle.text : renameField.text, fontWeight: tabTitle.font.weight,
                                foreground: tabTitle.color, background: tabBackground.color,
                                statusOpacity: tabStatus.visible ? tabStatus.opacity : 0, statusColor: tabStatus.color,
                                closeOpacity: tabCloseButton.opacity, closeBackground: tabCloseButton.color,
                                closeForeground: tabCloseButton.contentColor
                            }
                        }
                        visible: entry.showTab
                        enabled: !entry.groupTransition || entry.tabSpan >= root.groupTabStride
                        x: entry.verticalGroupInset
                        width: root.vertical ? Math.max(0, entry.width - x) : root.responsiveTerminalTabWidth
                        height: root.vertical ? 34 : root.height
                        objectName: "terminalTab_" + tabInfo.tabId
                        Accessible.role: Accessible.PageTab
                        Accessible.name: root.tabDisplayTitle(tabInfo)
                        Accessible.onPressAction: root.activateTab(tabInfo.tabId)
                        HoverHandler { id: tabHover }
                        HoverTips {
                            id: tabTip
                            objectName: "terminalTabHoverTip"
                            // Keep embedded actions above the tab-wide selection area.
                            z: 1
                            hovered: tabHover.hovered
                            activationSource: tabHoverArea
                            available: tabTitle.truncated && root.renamingTabId.length === 0
                                && !root.dragTabId && !tabCloseButton.hovered
                            text: root.tabDisplayTitle(tab.tabInfo) + (root.vertical && tab.tabInfo.directory ? " · " + tab.tabInfo.directory : "")
                            pillColor: tab.selected ? root.selectedBackground : "transparent"
                            textColor: tab.selected ? root.selectedForeground : _visualPalette.textPrimary
                            background: Rectangle {
                                id: tabBackground
                                anchors.fill: parent
                                radius: Theme.radiusSmall
                                // Preserve the hover color's RGB as the highlight fades through transparency.
                                color: _visualPalette.glassMode ? "transparent"
                                    : tab.multiSelected && !tab.selected ? root.multiSelectedBackground
                                    : !tab.selected && tabHover.hovered ? root.hoverBackground : Qt.alpha(root.hoverBackground, 0)
                                GlassListHighlight {
                                    objectName: "terminalTabGlass_" + tab.tabInfo.tabId
                                    anchors.fill: parent; cornerRadius: parent.radius
                                    selected: !root.vertical && tab.multiSelected && !tab.selected
                                    hovered: !tab.selected && (tabHover.hovered || tab.multiSelected)
                                    pressed: !root.vertical && tabHoverArea.pressed
                                    hoverColor: _visualPalette.terminalForeground
                                    outlineVisible: selected || tab.multiSelected
                                }
                                Behavior on color { ColorAnimation { duration: Theme.motionFast; easing.type: Easing.OutCubic } }
                            }
                            foreground: RowLayout {
                                id: tabContent
                                objectName: "terminalTabContent"
                                z: 1
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: root.vertical ? root.tabPadding : 6
                                anchors.topMargin: root.vertical ? root.tabPadding : root.horizontalTabVerticalPadding
                                anchors.bottomMargin: anchors.topMargin
                                spacing: root.vertical ? 8 : 6
                                // Fixed-size leading slot: the terminal glyph stays
                                // put at full opacity; the numeric keycap gets its
                                // own slot next to the close button instead.
                                Item {
                                    Layout.preferredWidth: Math.max(root.tabIconSize, 18)
                                    Layout.preferredHeight: Math.max(root.tabIconSize, 18)
                                    MaterialIcon {
                                        objectName: "terminalTabIcon"
                                        anchors.centerIn: parent
                                        icon: "terminal"
                                        iconSize: root.tabIconSize
                                        color: tab.activeForeground ? root.selectedForeground
                                            : root.vertical ? _visualPalette.terminalMuted : _visualPalette.chromeForeground
                                    }
                                }
                                Text {
                                    id: tabTitle
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    visible: root.renamingTabId !== tab.tabInfo.tabId
                                    text: root.tabDisplayTitle(tab.tabInfo)
                                    color: tab.activeForeground
                                        ? root.selectedForeground
                                        : root.vertical ? _visualPalette.terminalMuted : _visualPalette.chromeForeground
                                    font.pixelSize: Theme.fontSupporting
                                    font.weight: root.vertical && tab.selected ? Font.DemiBold : Font.Normal
                                    elide: Text.ElideRight
                                }
                                AppTextField {
                                    id: renameField
                                    objectName: "terminalTabRename_" + tab.tabInfo.tabId
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    Layout.preferredHeight: tabContent.height
                                    visible: root.renamingTabId === tab.tabInfo.tabId
                                    color: _visualPalette.terminalForeground
                                    font.pixelSize: Theme.fontSupporting
                                    leftPadding: 6; rightPadding: 6; topPadding: 0; bottomPadding: 0
                                    selectByMouse: true
                                    background: Rectangle {
                                        radius: Theme.radiusTiny
                                        color: _visualPalette.terminalBackground
                                        border.color: _visualPalette.primary
                                        border.width: 1
                                    }
                                    onVisibleChanged: if (visible) {
                                        text = tab.tabInfo.title
                                        forceActiveFocus()
                                        selectAll()
                                    }
                                    onEditingFinished: root.finishRename(tab.tabInfo.tabId, text)
                                    Keys.onReturnPressed: function(event) {
                                        root.finishRename(tab.tabInfo.tabId, text)
                                        event.accepted = true
                                    }
                                    Keys.onEscapePressed: function(event) {
                                        root.cancelRename(tab.tabInfo.tabId)
                                        event.accepted = true
                                    }
                                }
                                // Shortcut digit slot: sits between the title and
                                // the trailing close/status area. The container
                                // yields its space smoothly while the 18x18 keycap
                                // itself stays perfectly square while fading.
                                Item {
                                    id: shortcutBadgeSlot
                                    property real badgeReveal: root.altHintsVisible
                                        && tab.shortcutNumber > 0
                                        && root.renamingTabId !== tab.tabInfo.tabId ? 1 : 0
                                    Behavior on badgeReveal {
                                        enabled: !Theme.reducedMotion
                                        NumberAnimation { duration: Theme.motionFast; easing.type: Easing.OutCubic }
                                    }
                                    Layout.preferredWidth: 18 * badgeReveal
                                    Layout.preferredHeight: 18
                                    Layout.alignment: Qt.AlignVCenter
                                    Layout.leftMargin: badgeReveal > 0 ? 4 : 0
                                    Layout.rightMargin: badgeReveal > 0 ? 2 : 0
                                    visible: badgeReveal > 0
                                    Rectangle {
                                        id: badge
                                        objectName: "terminalTabShortcutBadge_" + tab.tabInfo.tabId
                                        anchors.centerIn: parent
                                        width: 18
                                        height: 18
                                        radius: Theme.radiusTiny
                                        // Inverted keycap on the active tab, primary
                                        // keycap elsewhere: readable in both light
                                        // and dark terminals.
                                        color: tab.activeForeground ? _visualPalette.surface : _visualPalette.primary
                                        opacity: shortcutBadgeSlot.badgeReveal
                                        scale: 0.84 + 0.16 * shortcutBadgeSlot.badgeReveal
                                        visible: shortcutBadgeSlot.badgeReveal > 0
                                        Text {
                                            anchors.centerIn: parent
                                            text: tab.shortcutNumber
                                            color: tab.activeForeground
                                                ? _visualPalette.textPrimary : _visualPalette.primaryForeground
                                            font.pixelSize: Theme.fontSmall
                                            font.weight: Font.Bold
                                        }
                                    }
                                }
                                Item {
                                    Layout.preferredWidth: tabContent.height
                                    Layout.preferredHeight: tabContent.height
                                    Rectangle {
                                        id: tabStatus
                                        anchors.centerIn: parent
                                        visible: root.vertical && tabCloseButton.opacity < 0.99
                                        width: 6
                                        height: 6
                                        radius: 3
                                        color: tab.tabInfo.running !== false ? _visualPalette.success : _visualPalette.terminalMuted
                                        opacity: (1 - tabCloseButton.opacity) * (tab.tabInfo.running !== false ? 0.85 : 0.45)
                                    }
                                    PrimaryButton {
                                        id: tabCloseButton
                                        objectName: "terminalTabClose_" + tab.tabInfo.tabId
                                        anchors.fill: parent
                                        visible: true
                                        opacity: tab.selected || tabHover.hovered ? 1 : 0
                                        Behavior on opacity { enabled: root.vertical; NumberAnimation { duration: Theme.motionFast } }
                                        enabled: opacity > 0
                                        compact: true
                                        showHoverTips: !root.vertical
                                        text: "关闭终端标签"
                                        iconName: "close"
                                        glyphSize: root.tabCloseIconSize
                                        tonal: true
                                        foregroundColor: root.vertical && hovered ? _visualPalette.errorColor
                                            : tab.activeForeground ? root.selectedForeground
                                            : root.vertical ? _visualPalette.terminalMuted : _visualPalette.chromeForeground
                                        color: hovered
                                            ? (root.vertical ? _visualPalette.errorContainer
                                                : tab.activeForeground ? Qt.darker(root.selectedBackground, 1.15) : root.hoverBackground)
                                            : "transparent"
                                        border.width: 0
                                        radius: Theme.radiusTiny
                                        onClicked: root.closeTab(tab.tabInfo.tabId, pointerActivating, pointerActivating)
                                    }
                                }
                            }
                        }
                        MouseArea {
                            id: tabHoverArea
                            anchors.fill: parent
                            z: 0
                            hoverEnabled: true
                            acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                            cursorShape: Qt.PointingHandCursor
                            onClicked: function(mouse) {
                                if (mouse.button === Qt.LeftButton) {
                                    root.selectTab(tab.tabInfo.tabId, mouse.modifiers)
                                    if (!(mouse.modifiers & (Qt.ControlModifier | Qt.ShiftModifier)))
                                        root.handleTabPress(tab.tabInfo.tabId)
                                } else if (mouse.button === Qt.MiddleButton) {
                                    root.closeTab(tab.tabInfo.tabId, true, true)
                                } else if (mouse.button === Qt.RightButton) {
                                    if (!tab.multiSelected) {
                                        root.selectedTabIds = []
                                        root.activateTabFromPointer(tab.tabInfo.tabId)
                                    }
                                    terminalTabContextMenu.tabId = tab.tabInfo.tabId
                                    terminalTabContextMenu.popupFromPointer(tab, mouse.x, mouse.y)
                                }
                            }
                        }
                        Rectangle {
                            z: 2
                            anchors.right: parent.right
                            anchors.rightMargin: -Math.floor(terminalTabs.spacing / 2)
                            anchors.verticalCenter: parent.verticalCenter
                            width: 1
                            height: 20
                            color: _visualPalette.terminalTabDivider
                            opacity: 1
                            visible: !root.vertical && !tab.selected && !entry.group
                                && entry.index < root.tabs.length - 1
                                && !root.tabs[entry.index + 1].active
                        }
                        StripDragHandler { sourceItem: tab; tabId: tab.tabInfo.tabId || "" }
                        DropMark { item: tab }
                    }
                }
            }
        }
    }

    Item {
        id: verticalFooter
        objectName: "terminalVerticalFooter"
        visible: root.vertical
        x: root.verticalContentX
        anchors.bottom: parent.bottom
        width: root.effectiveVerticalWidth; height: 34
        Rectangle { width: parent.width; height: 1; color: _visualPalette.outlineVariant }
        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            Text { text: root.tabs.length + " 个终端"; color: _visualPalette.textSecondary; font.pixelSize: Theme.fontSmall }
            Item { Layout.fillWidth: true }
            Text { text: "双击空白新建"; color: _visualPalette.textSecondary; font.pixelSize: Theme.fontSmall }
        }
    }
    AppMenu {
        id: blankMenu
        PointerMenuItem { text: "新建终端"; enabled: root.controller.canCreateTerminalTab; onTriggered: root.createTab(fromPointer) }
        AppMenuItem { text: "新建分组"; enabled: !!root.controller.activeTerminalTabId; onTriggered: root.createGroup() }
        PointerMenuItem { text: "使用水平标签栏"; onTriggered: root.changeLayout("horizontal", fromPointer) }
    }

    Component {
        id: verticalLayoutIconComponent
        Item {
            width: terminalSwitchVerticalButton.glyphSize
            height: width
            Rectangle {
                anchors.centerIn: parent
                width: parent.width - 3
                height: parent.height - 6
                radius: 2.5
                color: "transparent"
                border.width: 1.5
                border.color: terminalSwitchVerticalButton.contentColor
                Rectangle {
                    x: 1.5
                    y: 1.5
                    width: parent.width * 3.5 / 15
                    height: parent.height - 3
                    radius: 1
                    color: Qt.alpha(terminalSwitchVerticalButton.contentColor, 0.35)
                }
                Rectangle {
                    objectName: "layoutIconVerticalBar"
                    x: parent.width / 3
                    y: 1
                    width: 1.5
                    height: parent.height - 2
                    color: terminalSwitchVerticalButton.contentColor
                }
            }
        }
    }

    Row {
        id: horizontalTrailingActions
        TabPositionMotion { id: trailingMotion; key: "terminalActions" }
        transform: Translate { x: trailingMotion.offset + root.captionActionOffset }
        objectName: "terminalHorizontalTrailingActions"
        visible: !root.vertical && root.showStripControls && root.captionControlsVisible
        z: 4
        spacing: 4
        anchors.verticalCenter: parent.verticalCenter
        x: root.tabs.length === 0 ? 0 : (root.tabsOverflowing && !root._groupTransition
            ? Math.max(0, root.width - width)
            : Math.max(0, Math.min(terminalTabs.stripWidth + terminalTabs.spacing
                + 2 * root.bumperReservation, root.width - width)))

        AddTabButton {
            id: terminalTabAddButton
            objectName: "terminalTabAddButton"
            showHoverTips: true
            text: "新建终端"
            Accessible.name: "新建终端 (Ctrl+Shift+T)"
            onClicked: root.createTab(pointerActivating)
        }

        PrimaryButton {
            id: terminalSwitchVerticalButton
            objectName: "terminalSwitchVerticalButton"
            width: 28
            height: 28
            compact: true
            showHoverTips: true
            captionAction: _visualPalette.glassMode
            radius: Theme.radiusSmall
            border.width: 0
            tonal: true
            color: (hovered || pressed) && !_visualPalette.glassMode ? _visualPalette.navigationHover : "transparent"
            foregroundColor: _visualPalette.chromeForeground
            iconName: ""
            iconComponent: verticalLayoutIconComponent
            glyphSize: root.stripActionIconSize
            text: "垂直标签"
            Accessible.name: "切换为垂直标签栏"
            onClicked: root.changeLayout("vertical", pointerActivating)
        }

        PrimaryButton {
            id: terminalOpenExplorerButton
            objectName: "terminalOpenExplorerButton"
            width: 28
            height: 28
            compact: true
            showHoverTips: true
            captionAction: _visualPalette.glassMode
            radius: Theme.radiusSmall
            border.width: 0
            tonal: true
            color: (hovered || pressed) && !_visualPalette.glassMode ? _visualPalette.navigationHover : "transparent"
            foregroundColor: _visualPalette.chromeForeground
            iconName: "open_in_new"
            glyphSize: root.stripActionIconSize
            text: "打开目录"
            Accessible.name: "在文件管理器中打开当前路径"
            enabled: root.activeTerminalDirectory.length > 0
            disabledOpacity: 0.4
            onClicked: root.openActiveDirectory()
        }
    }

    MouseArea {
        z: 3
        anchors.fill: parent
        acceptedButtons: Qt.NoButton
        onWheel: function(wheel) {
            if (root.vertical) { wheel.accepted = false; return }
            if (!terminalTabFlick.interactive) {
                wheel.accepted = false
                return
            }
            var delta = wheel.pixelDelta.x !== 0
                ? wheel.pixelDelta.x : wheel.pixelDelta.y
            if (delta === 0)
                delta = wheel.angleDelta.x !== 0
                    ? wheel.angleDelta.x : wheel.angleDelta.y
            root.scrollTerminalTabs(-delta)
            wheel.accepted = true
        }
    }

    AppMenu {
        id: terminalTabContextMenu
        objectName: "terminalTabContextMenu"
        property string tabId: ""
        readonly property var tabIds: root.selectedTabIds.includes(tabId) ? root.selectedTabIds : [tabId]
        readonly property bool containsGrouped: tabIds.some(id =>
            !!root.tabs[root.tabIndex(id)]?.groupId)
        delegate: AppMenuItem {
            id: submenuEntry
            property bool pointerActive: false
            HoverHandler {
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
                onHoveredChanged: submenuEntry.pointerActive = hovered
                onPointChanged: if (hovered) submenuEntry.pointerActive = true
            }
            Keys.onPressed: submenuEntry.pointerActive = false
        }
        AppMenuItem { text: "重命名"; onTriggered: root.beginRename(terminalTabContextMenu.tabId) }
        AppMenuItem {
            text: "恢复自动标题"
            enabled: {
                var index = root.tabIndex(terminalTabContextMenu.tabId)
                return index >= 0 && root.tabs[index].hasCustomTitle === true
            }
            onTriggered: root.controller.resetTerminalTabTitle(terminalTabContextMenu.tabId)
        }
        AppMenuSeparator {}
        AppMenu {
            animateOpening: terminalTabContextMenu.contentItem.currentItem?.pointerActive === true
            title: terminalTabContextMenu.tabIds.length > 1 ? "将所选标签加入分组" : "将标签加入分组"
            AppMenuItem {
                text: "新建分组"
                objectName: "createTerminalGroup"
                onTriggered: root.editGroup(root.controller.createTerminalGroup(terminalTabContextMenu.tabIds))
            }
            Instantiator {
                model: root.groups
                delegate: AppMenuItem {
                    required property var modelData
                    text: modelData.title || "未命名分组 · "
                        + (root.groupColors.find(color => color.id === modelData.color)?.name || "")
                    enabled: terminalTabContextMenu.tabIds.some(id =>
                        root.tabs[root.tabIndex(id)]?.groupId !== modelData.groupId)
                    onTriggered: root.controller.addTabsToTerminalGroup(
                        terminalTabContextMenu.tabIds, modelData.groupId)
                }
                onObjectAdded: (index, item) => parentMenu.insertItem(index + 1, item)
                onObjectRemoved: (index, item) => parentMenu.removeItem(item)
                property Menu parentMenu: groupPicker
            }
            id: groupPicker
        }
        AppMenuItem {
            text: "移出分组"
            enabled: terminalTabContextMenu.containsGrouped
            onTriggered: root.controller.removeTabsFromTerminalGroups(terminalTabContextMenu.tabIds)
        }
        AppMenuSeparator {}
        PointerMenuItem { text: "关闭"; onTriggered: root.closeTab(terminalTabContextMenu.tabId, fromPointer) }
        PointerMenuItem {
            text: "关闭其他标签"
            objectName: "terminalCloseOtherTabs"
            enabled: root.tabs.length > 1
            onTriggered: {
                root.changeTabs(() => root.controller.closeOtherTerminalTabs(terminalTabContextMenu.tabId), fromPointer)
                root.terminalFocusRequested()
            }
        }
        PointerMenuItem {
            text: root.vertical ? "关闭下方标签" : "关闭右侧标签"
            enabled: {
                var index = root.tabIndex(terminalTabContextMenu.tabId)
                return index >= 0 && index < root.tabs.length - 1
            }
            onTriggered: {
                root.changeTabs(() => root.controller.closeTerminalTabsToRight(terminalTabContextMenu.tabId), fromPointer)
                root.terminalFocusRequested()
            }
        }
        AppMenuSeparator {}
        PointerMenuItem {
            objectName: "toggleTerminalTabLayout"
            text: root.controller.terminalTabLayout === "vertical" ? "使用水平标签栏" : "使用垂直标签栏"
            onTriggered: {
                root.changeLayout(root.controller.terminalTabLayout === "vertical" ? "horizontal" : "vertical", fromPointer)
            }
        }
    }

    AppMenu {
        id: groupMenu
        objectName: "terminalGroupContextMenu"
        property string groupId: ""
        readonly property var group: root.groupsById[groupId]
        AppMenuItem { text: "编辑组名和颜色"; onTriggered: root.editGroup(groupMenu.groupId) }
        PointerMenuItem {
            text: "在组内新建终端"
            onTriggered: root.createTabInGroup(groupMenu.groupId, fromPointer)
        }
        PointerMenuItem {
            text: groupMenu.group?.collapsed ? "展开分组" : "折叠分组"
            onTriggered: root.toggleGroup(groupMenu.groupId, fromPointer)
        }
        AppMenuSeparator {}
        AppMenuItem {
            text: "解散分组"
            onTriggered: root.controller.ungroupTerminalGroup(groupMenu.groupId)
        }
        AppMenuItem {
            text: "关闭整组…"
            objectName: "confirmCloseTerminalGroup"
            destructive: true
            onTriggered: root.confirmCloseGroup(groupMenu.group)
        }
    }

    AppDialog {
        id: groupEditor
        objectName: "terminalGroupEditor"
        animatePresentation: true
        property string groupId: ""
        property string colorId: ""
        compactLayout: true
        width: Math.min(380, (root.Window.window?.width || 400) - 24)
        function save() {
            if (closing)
                return
            root.controller.editTerminalGroup(groupId, groupName.text, colorId)
            close()
        }
        contentItem: ColumnLayout {
            spacing: Theme.space12
            DialogHeading { Layout.fillWidth: true; title: "编辑终端分组"; iconName: "terminal" }
            AppTextField {
                id: groupName
                objectName: "terminalGroupName"
                Layout.fillWidth: true
                placeholderText: "分组名称（可选）"
                Accessible.name: "分组名称"
                maximumLength: 60
                onAccepted: groupEditor.save()
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 3
                Repeater {
                    model: root.groupColors
                    delegate: Button {
                        id: swatch
                        required property var modelData
                        readonly property color accent: root.groupColor(modelData.id)
                        readonly property bool selected: groupEditor.colorId === modelData.id
                        Layout.fillWidth: true
                        Layout.preferredHeight: 32
                        text: modelData.name
                        Accessible.name: text
                        Accessible.checkable: true
                        Accessible.checked: selected
                        onClicked: groupEditor.colorId = modelData.id
                        contentItem: Item {}
                        background: HoverTips {
                            hovered: swatch.hovered
                            activationSource: swatch
                            text: swatch.text
                            background: Rectangle {
                                anchors.fill: parent
                                radius: Theme.radiusSmall
                                color: swatch.hovered ? Qt.alpha(swatch.accent, 0.15) : "transparent"
                                border.width: swatch.selected || swatch.activeFocus ? 1 : 0
                                border.color: swatch.accent
                            }
                            foreground: Item {
                                anchors.fill: parent
                                Rectangle {
                                    anchors.centerIn: parent
                                    width: 16; height: 16; radius: width / 2
                                    color: swatch.accent
                                }
                            }
                        }
                    }
                }
            }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                DialogActionButton { text: "取消"; onClicked: groupEditor.close() }
                DialogActionButton { text: "保存"; onClicked: groupEditor.save() }
            }
        }
    }

    AppDialog {
        id: groupConfirmation
        objectName: "terminalGroupConfirmation"
        animatePresentation: true
        property string groupId: ""
        property string groupName: ""
        compactLayout: true
        width: Math.min(Theme.compactDialogWidth, (root.Window.window?.width || 400) - 24)
        contentItem: ColumnLayout {
            spacing: Theme.space12
            DialogHeading {
                Layout.fillWidth: true
                title: "关闭终端分组？"
                iconName: "close"
                destructive: true
                description: "关闭“" + groupConfirmation.groupName
                    + "”将停止组内 Shell 和正在运行的命令。"
            }
            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                DialogActionButton { text: "取消"; onClicked: groupConfirmation.close() }
                DialogActionButton {
                    text: "关闭整组"
                    objectName: "executeTerminalGroupAction"
                    destructive: true
                    onClicked: {
                        if (groupConfirmation.closing)
                            return
                        root.changeTabs(() => root.controller.closeTerminalGroup(groupConfirmation.groupId), pointerActivating)
                        groupConfirmation.close()
                        root.terminalFocusRequested()
                    }
                }
            }
        }
    }
}
