pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import QtQuick.Layouts
import "../theme"

// Shared search, filters and sorting. Only this boundary selects a presentation.
Item {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root
    required property var controller
    required property var listModel
    property string searchQuery: ""
    property string kindFilter: "all"
    property bool quickLaunch: false
    property bool showSearchAndFilters: true
    property bool showKindFilters: true
    onShowSearchAndFiltersChanged: if (!showSearchAndFilters) kindFilter = "all"
    onShowKindFiltersChanged: if (!showKindFilters) kindFilter = "all"
    property alias cardStore: sharedCards
    property bool continuousRecall: false
    property real deckCardWidth: 0
    readonly property bool deckMode: quickLaunch && LauncherStyle.decade
    readonly property bool modernDrawer: quickLaunch && !LauncherStyle.mechanical
    readonly property bool layoutSettling: collectionView ? collectionView.settling : false
    readonly property int pendingLaunchCount: collectionView ? collectionView.pendingLaunchCount : 0
    readonly property ScriptCollectionView collectionView: viewLoader.item as ScriptCollectionView
    readonly property bool menuOpen: sortButton.menuOpen
    readonly property int visibleCount: {
        const count = listModel.count;
        return listModel.countForKind(kindFilter);
    }
    signal searchEdited(string query)
    signal toolActivated(string toolId)
    signal toolActivatedAt(string toolId, rect sourceRect)
    signal toolRunRequested(string toolId)
    signal reorderFailed()
    signal searchSubmitRequested()

    // Keep face ownership outside the replaceable view, including while a card
    // is in a native execution window or the user switches themes.
    ScriptCardStore {
        id: sharedCards
    }
    function takeCardFace(id) {
        return sharedCards.borrow(id);
    }
    function cancelCardLaunch(id) {
        sharedCards.unlend(id);
    }
    function returnCardRect(id) {
        return collectionView ? collectionView.returnCardRect(id) : Qt.rect(0, 0, 0, 0);
    }
    function dockCardFace(id, face) {
        if (!face)
            return;
        sharedCards.accept(id, face);
        controller.setCardOpen(id, false);
        if (collectionView) collectionView.dockCardFace(id, face);
    }
    function activateTool(id, row) {
        collectionView.activateTool(id, row);
    }
    function cancelPendingLaunches() {
        if (collectionView) collectionView.cancelPendingLaunches();
    }
    function closeMenus() {
        sortButton.closeMenu();
    }
    function focusSearch() {
        searchField.forceActiveFocus();
        searchField.selectAll();
    }
    function navigateTo(id) {
        if (quickLaunch)
            listModel.select(id);
        else
            toolActivated(id);
    }
    Component {
        id: standardView
        StandardScriptList {
            controller: root.controller
            listModel: root.listModel
            kindFilter: root.kindFilter
            quickLaunch: root.quickLaunch
        }
    }
    Component {
        id: decadeView
        DecadeScriptDeck {
            cardWidthLimit: root.deckCardWidth
            controller: root.controller
            listModel: root.listModel
            kindFilter: root.kindFilter
            cardStore: sharedCards
            continuousRecall: root.continuousRecall
        }
    }
    Connections {
        target: root.collectionView
        function onToolActivated(id) {
            root.toolActivated(id);
        }
        function onToolActivatedAt(id, rect) {
            root.toolActivatedAt(id, rect);
        }
        function onToolRunRequested(id) { root.toolRunRequested(id); }
        function onReorderFailed() { root.reorderFailed(); }
        function onNavigationRequested(id) {
            root.navigateTo(id);
        }
    }
    ColumnLayout {
        anchors.fill: parent
        anchors.margins: root.modernDrawer ? Theme.space12 : Theme.space16
        spacing: Theme.space8
        AppTextField {
            id: searchField
            visible: root.showSearchAndFilters
            objectName: "scriptListSearch"
            FilePathDropArea {
                target: searchField
            }
            Layout.fillWidth: true
            Layout.preferredHeight: root.modernDrawer ? 34 : 36
            leftPadding: 42
            baseRightPadding: 14
            clearButtonEnabled: true
            placeholderText: "搜索名称、说明或标签..."
            text: root.searchQuery
            color: _visualPalette.textPrimary
            font.pixelSize: Theme.fontSupporting
            onTextChanged: if (root.searchQuery !== text)
                root.searchEdited(text)
            Keys.onUpPressed: function(event) {
                if (root.collectionView) {
                    event.accepted = true
                    root.collectionView.selectAdjacent(-1)
                }
            }
            Keys.onDownPressed: function(event) {
                if (root.collectionView) {
                    event.accepted = true
                    root.collectionView.selectAdjacent(1)
                }
            }
            Keys.onReturnPressed: function(event) {
                event.accepted = true
                root.searchSubmitRequested()
            }
            Keys.onEnterPressed: function(event) {
                event.accepted = true
                root.searchSubmitRequested()
            }
            background: Rectangle {
                radius: Theme.radiusSmall
                color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainer
                GlassSurface { anchors.fill: parent; cornerRadius: parent.radius; tintColor: _visualPalette.surfaceContainer; z: -0.5 }
                border.color: searchField.activeFocus ? _visualPalette.primary : "transparent"
                border.width: searchField.activeFocus ? 1 : 0
                MaterialIcon {
                    anchors.left: parent.left
                    anchors.leftMargin: 13
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "search"
                    iconSize: 20
                    color: _visualPalette.textSecondary
                }
            }
        }

        Item {
            id: filterStrip
            property bool pointerSelecting: false
            visible: root.showSearchAndFilters && root.showKindFilters
            Layout.fillWidth: true
            implicitHeight: filterOptions.implicitHeight

            Item { id: filterBaseLayer; anchors.fill: parent }

            SlidingSelection {
                id: filterSelection
                objectName: "scriptFilterSelectionBackground"
                currentItem: filterOptions.children.find(item => item.filterValue === root.kindFilter) ?? null
                animateChange: filterStrip.pointerSelecting
                radius: currentItem?.cornerRadius ?? Theme.radiusSmall
                color: !root.modernDrawer && _visualPalette.glassMode ? "transparent" : _visualPalette.primaryContainer
                border.color: root.modernDrawer ? _visualPalette.primary : _visualPalette.listSelected
                GlassSurface {
                    anchors.fill: parent
                    cornerRadius: filterSelection.radius
                    visible: !root.modernDrawer && _visualPalette.glassMode
                    tintColor: _visualPalette.primaryContainer
                }
            }

            Flow {
                id: filterOptions
                width: parent.width
                spacing: 6
                Repeater {
                    model: [
                        { label: "全部", value: "all", width: 52 },
                        { label: "ADB", value: "batch", width: 54 },
                        { label: "PowerShell", value: "powershell", width: 95 },
                        { label: "Python", value: "python", width: 69 }
                    ]
                    delegate: Item {
                        id: filterChip
                        required property var modelData
                        readonly property string filterValue: modelData.value
                        readonly property real cornerRadius: root.modernDrawer ? height / 2 : Theme.radiusSmall
                        objectName: "scriptFilter_" + filterValue
                        width: root.modernDrawer ? Math.ceil(labelMetrics.advanceWidth) + 18 : modelData.width
                        height: root.modernDrawer ? 24 : 28

                        TextMetrics {
                            id: labelMetrics
                            text: filterLabel.text
                            font.pixelSize: Theme.fontCaption
                            font.weight: Font.DemiBold
                        }
                        Rectangle {
                            parent: filterBaseLayer
                            x: filterChip.x; y: filterChip.y
                            width: filterChip.width; height: filterChip.height
                            radius: filterChip.cornerRadius
                            color: root.modernDrawer ? (filterMouse.containsMouse ? _visualPalette.surfaceContainer : "transparent")
                                : _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainerLow
                            border.color: root.modernDrawer ? _visualPalette.outlineVariant : _visualPalette.outline
                            GlassSurface {
                                anchors.fill: parent; cornerRadius: filterChip.cornerRadius
                                visible: !root.modernDrawer && _visualPalette.glassMode
                                tintColor: _visualPalette.surfaceContainerLow
                            }
                        }
                        Text {
                            id: filterLabel
                            anchors.centerIn: parent
                            text: filterChip.modelData.label
                            color: filterSelection.covers(filterChip)
                                ? (root.modernDrawer ? _visualPalette.primaryText : _visualPalette.primary) : _visualPalette.textSecondary
                            font.weight: root.modernDrawer && root.kindFilter === filterChip.filterValue ? Font.DemiBold : Font.Normal
                            font.pixelSize: Theme.fontCaption
                        }
                        MouseArea {
                            id: filterMouse
                            hoverEnabled: root.modernDrawer
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                filterStrip.pointerSelecting = true
                                root.kindFilter = filterChip.filterValue
                                filterStrip.pointerSelecting = false
                            }
                        }
                    }
                }
            }
        }

        RowLayout {
            visible: !root.deckMode
            Layout.fillWidth: true
            Layout.preferredHeight: 24
            Layout.topMargin: 3
            Row {
                visible: root.deckMode
                spacing: 2
                Repeater {
                    model: 7
                    Rectangle {
                        required property int index
                        width: index % 3 === 0 ? 3 : 1
                        height: 11
                        color: index % 3 === 0 ? _visualPalette.primary : _visualPalette.primaryText
                    }
                }
            }
            Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.leftMargin: 0
                text: root.collectionView ? root.collectionView.headingText : ""
                color: root.deckMode ? LauncherStyle.decadePackText : _visualPalette.textSecondary
                font.pixelSize: Theme.fontCaption
                font.weight: root.deckMode ? Font.DemiBold : Font.Normal
            }
            ToolSortButton {
                id: sortButton
                cycleOnClick: root.quickLaunch
                Layout.preferredWidth: 28
                Layout.preferredHeight: 24
                glyphSize: 20
                controller: root.controller
                objectName: "scriptListSort"
                backgroundColor: "transparent"
                border.width: 0
                radius: root.deckMode ? Theme.radiusTiny : Theme.radiusSmall
            }
        }

        Loader {
            id: viewLoader
            Layout.fillWidth: true
            Layout.fillHeight: true
            sourceComponent: root.deckMode ? decadeView : standardView
        }
        Rectangle {
            visible: !root.deckMode
            Layout.fillWidth: true
            Layout.preferredHeight: root.deckMode ? 24 : footerRow.implicitHeight
            color: "transparent"
            radius: Theme.radiusTiny
            RowLayout {
                id: footerRow
                anchors.fill: parent
                Text {
                    Layout.fillWidth: true
                    text: root.visibleCount + (root.collectionView ? root.collectionView.countSuffix : "")
                    color: root.deckMode ? LauncherStyle.decadePackText : _visualPalette.textSecondary
                    font.pixelSize: Theme.fontCaption
                }
                MaterialIcon {
                    visible: root.deckMode
                    icon: "north_west"; iconSize: 13; color: _visualPalette.primaryText
                }
                Text {
                    text: root.collectionView ? root.collectionView.actionText : ""
                    color: root.deckMode ? _visualPalette.primaryText : _visualPalette.textSecondary
                    font.pixelSize: Theme.fontCaption
                }
            }
        }
    }
}
