pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import "../theme"

// Floating edge launcher. "panel" shows only the compact notch whose click
// toggles the command palette; "card" keeps the classic edge drawer with the
// expand/collapse animation, drag, pin and quick-launch script list.
Item {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root
    required property var controller
    // Fixed presentation constants shared with the controller placement math.
    readonly property int tipWidth: 40
    readonly property int tipHeight: 56
    readonly property int panelWidth: 304
    readonly property int panelHeight: 440
    readonly property bool isPanelMode: controller.style === "panel"
    property string searchQuery: ""
    property bool searchFocusPending: false

    function focusSearch() {
        searchFocusPending = true
        if (!controller.expanded) controller.toggleExpanded()
        finishSearchFocus()
    }
    function finishSearchFocus() {
        if (!controller.visible || !controller.expanded) {
            searchFocusPending = false
            return
        }
        if (!searchFocusPending || panel.revealProgress !== 1) return
        searchFocusPending = false
        scripts.focusSearch()
    }

    Component.onCompleted: {
        controller.attachDrawerWindow(panel, root.tipWidth, root.tipHeight,
            root.panelWidth, root.panelHeight)
        panel.updateReveal()
        controller.setDrawerProgress(panel.revealProgress)
    }

    ApplicationWindow {
        id: panel
        objectName: "floatingScriptPanelWindow"
        transientParent: null
        title: "自定义脚本快捷运行"
        width: root.tipWidth
        height: root.tipHeight
        readonly property bool glassBackgroundReady: desktopBackground.ready
        // Popup.Item lives in the window overlay, outside the drawer body.
        readonly property Item popupBackgroundSource: panelSurface
        DesktopBackground {
            id: desktopBackground; hostWindow: panel; drawBackground: false
            // DWM's whole-HWND material also fills the transparent animation
            // canvas and the gap below the tip. This irregular alpha window
            // must keep its material on the visible QML surfaces instead.
            enabledForWindow: false
            anchors.fill: parent; z: -10
        }
        readonly property bool revealRequested: root.controller.visible && root.controller.expanded
        property real revealProgress: 0
        property bool pendingMaskSettlement: false
        property bool dragMaskActive: false
        visible: root.controller.visible
        flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint
        color: "transparent"
        palette.text: _visualPalette.textPrimary
        palette.windowText: _visualPalette.textPrimary
        palette.highlight: _visualPalette.primary
        palette.highlightedText: _visualPalette.primaryForeground
        palette.toolTipBase: Qt.alpha(_visualPalette.popupSurface, 1)
        palette.toolTipText: _visualPalette.textPrimary
        contentItem.clip: true

        onVisibleChanged: {
            if (visible)
                // Windows geometry and mask must match the freshly shown surface.
                root.controller.reposition()
            else {
                root.searchFocusPending = false
                scripts.closeMenus()
            }
        }
        onRevealProgressChanged: root.finishSearchFocus()
        onFrameSwapped: {
            if (pendingMaskSettlement && !panelSlide.running && !root.controller.dragging) {
                root.controller.setDrawerAnimating(false);
                pendingMaskSettlement = false;
            }
        }

        function updateReveal() {
            const requested = root.controller.visible && root.controller.expanded;
            if (!requested)
                scripts.closeMenus();
            if (!root.controller.visible) {
                panelSlide.stop();
                revealProgress = 0;
                root.controller.setDrawerProgress(0);
                pendingMaskSettlement = false;
                root.controller.setDrawerAnimating(false);
                return;
            }
            const targetProgress = requested ? 1 : 0;
            if (panelSlide.running && panelSlide.to === targetProgress)
                return;
            panelSlide.stop();
            if (revealProgress === targetProgress)
                return;
            panelSlide.from = revealProgress;
            panelSlide.to = targetProgress;
            panelSlide.easing.type = Easing.BezierSpline;
            panelSlide.easing.bezierCurve = Theme.motionEaseOut;
            panelSlide.start();
        }
        Connections {
            target: root.controller
            function onSearchFocusRequested() {
                root.searchFocusPending = true
                root.finishSearchFocus()
            }
            function onStateChanged() {
                if (root.controller.dragging) {
                    panel.dragMaskActive = true;
                    panel.pendingMaskSettlement = false;
                    root.controller.setDrawerAnimating(true);
                } else if (panel.dragMaskActive) {
                    panel.dragMaskActive = false;
                    // Restore the precise native region only after the final
                    // dragged tip position has reached the rendered frame.
                    panel.pendingMaskSettlement = true;
                    panel.update();
                }
                panel.updateReveal();
            }
        }
        NumberAnimation {
            id: panelSlide
            objectName: "floatingPanelSlideAnimation"
            target: panel
            property: "revealProgress"
            duration: Theme.reducedMotion ? 0 : Theme.motionStandard
            onRunningChanged: {
                if (running) {
                    panel.pendingMaskSettlement = false;
                    root.controller.setDrawerAnimating(true);
                } else {
                    root.controller.setDrawerProgress(panel.revealProgress);
                    panel.pendingMaskSettlement = true;
                    panel.update();
                }
            }
        }

        Item {
            id: drawerSurface
            objectName: "floatingDrawerSurface"
            x: (panel.width - root.tipWidth) * (1 - panel.revealProgress)
            width: panel.width
            height: panel.height

            Rectangle {
                id: tip
                objectName: "floatingDrawerTip"
                x: 0
                y: root.controller.drawerTipOffset
                width: root.tipWidth
                height: root.tipHeight
                topLeftRadius: Theme.radiusLarge
                bottomLeftRadius: Theme.radiusLarge
                color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainerLow
                GlassSurface {
                    anchors.fill: parent
                    cornerRadius: Theme.radiusLarge
                    variant: "prominent"
                    elevated: false
                    tintColor: _visualPalette.surfaceContainerLow
                    z: -0.5
                }
                border.width: 1
                border.color: _visualPalette.outlineVariant
                opacity: grip.containsMouse || root.controller.dragging || root.controller.expanded
                    ? 1 : 0.72
                Behavior on opacity {
                    NumberAnimation { duration: Theme.reducedMotion ? 0 : Theme.motionStandard }
                }
                Column {
                    anchors.centerIn: parent
                    spacing: 5
                    Image {
                        objectName: "floatingTipAppIcon"
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 22
                        height: 22
                        source: "../../../resources/icons/app-icon-ui.png"
                        sourceSize: Qt.size(width * Screen.devicePixelRatio,
                                            height * Screen.devicePixelRatio)
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                    }
                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 14; height: 3; radius: height / 2
                        color: _visualPalette.textSecondary
                        opacity: 0.45
                    }
                }
                Rectangle {
                    objectName: "floatingTipActiveDot"
                    visible: root.isPanelMode
                        ? root.controller.runningScriptCount > 0
                        : root.controller.openCardCount > 0 || root.controller.runningScriptCount > 0
                    x: 6; y: 6
                    width: 6; height: 6; radius: 3
                    color: _visualPalette.primary
                }
                Accessible.role: Accessible.Button
                Accessible.name: root.isPanelMode ? "打开自定义脚本"
                    : root.controller.expanded ? "收起自定义脚本" : "展开自定义脚本"
                Accessible.description: "点击打开或收起自定义脚本，拖动调整屏幕边缘的位置"
                Accessible.onPressAction: if (!panelSlide.running) root.controller.toggleExpanded()
                MouseArea {
                    id: grip
                    objectName: "floatingDragGrip"
                    anchors.fill: parent
                    hoverEnabled: true
                    preventStealing: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: dragStarted ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                    property point pressPosition: Qt.point(0, 0)
                    property bool dragStarted: false
                    onPressed: function(mouse) {
                        if (panelSlide.running) {
                            mouse.accepted = false;
                            return;
                        }
                        if (mouse.button === Qt.RightButton) {
                            menu.popupFromPointer(grip, mouse.x, mouse.y)
                            root.controller.setMenuOpen(true)
                            return
                        }
                        pressPosition = mapToGlobal(mouse.x, mouse.y);
                        dragStarted = false;
                    }
                    onPositionChanged: function(mouse) {
                        // `mouse.button` is always Qt.NoButton in onPositionChanged,
                        // so test the live button mask instead.
                        if (!pressed || !(mouse.buttons & Qt.LeftButton))
                            return;
                        if (!dragStarted) {
                            const position = mapToGlobal(mouse.x, mouse.y);
                            if (Math.max(Math.abs(position.x - pressPosition.x),
                                Math.abs(position.y - pressPosition.y)) < Theme.space8)
                                return;
                            dragStarted = true;
                            root.controller.beginDrag();
                        }
                        root.controller.updateDrag();
                    }
                    onReleased: {
                        if (mouse.button !== Qt.LeftButton)
                            return;
                        if (dragStarted)
                            root.controller.endDrag();
                        else if (!panelSlide.running)
                            root.controller.toggleExpanded();
                        dragStarted = false;
                    }
                    onCanceled: {
                        if (dragStarted)
                            root.controller.endDrag();
                        dragStarted = false;
                    }
                }
                AppMenu {
                    id: menu
                    objectName: "floatingTipMenu"
                    // The compact 40x56 edge window would clip an Item-mode popup;
                    // render the menu in its own native popup window instead.
                    popupType: Popup.Window
                    onClosed: root.controller.setMenuOpen(false)
                    AppMenuItem {
                        text: "打开自定义脚本"
                        onTriggered: {
                            if (root.isPanelMode)
                                root.controller.openPalette()
                            else
                                root.controller.toggleExpanded()
                        }
                    }
                    AppMenuItem {
                        text: "显示主界面"
                        onTriggered: root.controller.showMainWindow()
                    }
                    AppMenuItem {
                        text: "隐藏悬浮窗"
                        onTriggered: root.controller.hideFloatingLauncher()
                    }
                    AppMenuSeparator {}
                    AppMenuItem {
                        text: "设置"
                        onTriggered: root.controller.openSettings()
                    }
                }
            }

            Rectangle {
                id: panelSurface
                objectName: "floatingPanelSurface"
                visible: !root.isPanelMode
                enabled: panel.revealRequested
                x: root.tipWidth
                y: 0
                width: drawerSurface.width - root.tipWidth
                height: panel.height
                radius: Theme.radiusMedium
                topLeftRadius: tip.y < radius ? Theme.radiusNone : radius
                bottomLeftRadius: tip.y + tip.height > height - radius ? Theme.radiusNone : radius
                color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainerLow
                GlassSurface {
                    anchors.fill: parent; cornerRadius: parent.radius
                    variant: "prominent"
                    elevated: false
                    tintColor: _visualPalette.surfaceContainerLow; z: -0.5
                }
                border.width: 1
                border.color: _visualPalette.outlineVariant

                // Join the grip to the panel without an internal border or corner gap.
                Rectangle {
                    visible: !_visualPalette.glassMode
                    x: -1
                    y: tip.y + panelSurface.border.width
                    width: 2
                    height: tip.height - 2 * panelSurface.border.width
                    color: panelSurface.color
                }

                ColumnLayout {
                    id: mainColumn
                    anchors.fill: parent
                    spacing: 0
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.topMargin: Theme.space12
                        Layout.leftMargin: Theme.space12
                        Layout.rightMargin: Theme.space8
                        Layout.bottomMargin: Theme.space8
                        spacing: Theme.space4
                        Text {
                            text: "自定义脚本"
                            color: _visualPalette.textPrimary
                            font.pixelSize: 14
                            font.weight: Font.DemiBold
                        }
                        Rectangle {
                            objectName: "floatingOpenCountBadge"
                            visible: root.controller.openCardCount > 0
                            implicitWidth: openCountText.implicitWidth + 12
                            implicitHeight: 20
                            radius: height / 2
                            color: _visualPalette.primaryContainer
                            Text {
                                id: openCountText
                                anchors.centerIn: parent
                                text: root.controller.openCardCount + " 张已打开"
                                color: _visualPalette.primaryText
                                font.pixelSize: Theme.fontSmall
                            }
                        }
                        Item { Layout.fillWidth: true }

                        PrimaryButton {
                            objectName: "floatingPinButton"
                            Layout.preferredWidth: 30
                            Layout.preferredHeight: 30
                            width: 30
                            height: 30
                            compact: true
                            showHoverTips: false
                            text: root.controller.pinned ? "取消置顶" : "置顶抽屉"
                            iconName: "push_pin"
                            tonal: true
                            radius: Theme.radiusSmall
                            border.width: root.controller.pinned ? 1 : 0
                            border.color: _visualPalette.primary
                            color: root.controller.pinned ? _visualPalette.primaryContainer
                                : hovered ? _visualPalette.surfaceContainer : "transparent"
                            foregroundColor: root.controller.pinned ? _visualPalette.primaryText
                                : hovered ? _visualPalette.textPrimary : _visualPalette.textSecondary
                            Accessible.role: Accessible.CheckBox
                            Accessible.name: text
                            Accessible.checked: root.controller.pinned
                            Accessible.onPressAction: root.controller.togglePinned()
                            onClicked: root.controller.togglePinned()
                        }
                        PrimaryButton {
                            objectName: "floatingRecallAllButton"
                            Layout.preferredWidth: 30
                            Layout.preferredHeight: 30
                            width: 30
                            height: 30
                            compact: true
                            showHoverTips: false
                            text: "关闭全部脚本弹窗"
                            iconName: "layers_clear"
                            tonal: true
                            radius: Theme.radiusSmall
                            border.width: 0
                            disabledOpacity: 0.45
                            enabled: root.controller.openCardCount > 0
                            color: hovered ? _visualPalette.surfaceContainer : "transparent"
                            foregroundColor: enabled && hovered ? _visualPalette.textPrimary : _visualPalette.textSecondary
                            Accessible.role: Accessible.Button
                            Accessible.name: text
                            Accessible.onPressAction: if (enabled) root.controller.recallAllCards()
                            onClicked: root.controller.recallAllCards()
                        }
                        PrimaryButton {
                            objectName: "floatingCollapseButton"
                            Layout.preferredWidth: 30
                            Layout.preferredHeight: 30
                            width: 30
                            height: 30
                            compact: true
                            showHoverTips: false
                            text: "收起"
                            iconName: "chevron_right"
                            tonal: true
                            radius: Theme.radiusSmall
                            border.width: 0
                            color: hovered ? _visualPalette.surfaceContainer : "transparent"
                            foregroundColor: hovered ? _visualPalette.textPrimary : _visualPalette.textSecondary
                            disabledOpacity: 0.45
                            onClicked: root.controller.collapse()
                        }
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: _visualPalette.outlineVariant
                    }
                    CustomScriptList {
                        id: scripts
                        objectName: "floatingScriptList"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        controller: root.controller
                        listModel: root.controller.toolsModel
                        quickLaunch: true
                        showSearchAndFilters: true
                        searchQuery: root.searchQuery
                        onSearchEdited: function(query) {
                            root.searchQuery = query;
                            root.controller.setToolSearchQuery(query);
                        }
                        onToolActivated: function(toolId) { root.controller.launchTool(toolId); }
                        onToolActivatedAt: function(toolId) { root.controller.launchTool(toolId); }
                        onMenuOpenChanged: root.controller.setMenuOpen(menuOpen)
                    }
                }
            }
        }
        HoverHandler {
            onHoveredChanged: root.controller.pointerChanged()
        }
        Shortcut {
            sequence: "Ctrl+F"
            context: Qt.WindowShortcut
            autoRepeat: false
            enabled: panel.visible && !root.isPanelMode
            onActivated: root.focusSearch()
        }
        Shortcut {
            sequence: "Esc"
            context: Qt.WindowShortcut
            autoRepeat: false
            enabled: root.controller.expanded
            onActivated: {
                if (scripts.menuOpen)
                    scripts.closeMenus()
                else
                    root.controller.collapse()
            }
        }
    }
}
