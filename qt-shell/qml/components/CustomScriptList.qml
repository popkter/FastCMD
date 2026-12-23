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
    property bool quickLaunch: false
    property bool showSearchAndFilters: true
    readonly property bool modernDrawer: quickLaunch
    readonly property StandardScriptList collectionView: viewLoader.item as StandardScriptList
    readonly property bool menuOpen: sortButton.menuOpen
    readonly property int visibleCount: listModel ? listModel.count : 0
    signal searchEdited(string query)
    signal toolActivated(string toolId)
    signal toolActivatedAt(string toolId, rect sourceRect)
    signal toolRunRequested(string toolId)
    signal reorderFailed()
    signal searchSubmitRequested()

    function focusSearch() {
        searchField.forceActiveFocus();
        searchField.selectAll();
    }
    function closeMenus() {
        sortButton.closeMenu();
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
            quickLaunch: root.quickLaunch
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
            function submitSearch(event) {
                event.accepted = false
                if (inputMethodComposing || (event.modifiers & ~Qt.KeypadModifier) !== Qt.NoModifier)
                    return
                event.accepted = true
                if (!event.isAutoRepeat)
                    root.searchSubmitRequested()
            }
            Keys.onReturnPressed: function(event) { submitSearch(event) }
            Keys.onEnterPressed: function(event) { submitSearch(event) }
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

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 24
            Layout.topMargin: 3
            Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.leftMargin: 0
                text: root.collectionView ? root.collectionView.headingText : ""
                color: _visualPalette.textSecondary
                font.pixelSize: Theme.fontCaption
                font.weight: Font.Normal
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
                radius: Theme.radiusSmall
            }
        }

        Loader {
            id: viewLoader
            Layout.fillWidth: true
            Layout.fillHeight: true
            sourceComponent: standardView
        }
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: footerRow.implicitHeight
            color: "transparent"
            radius: Theme.radiusTiny
            RowLayout {
                id: footerRow
                anchors.fill: parent
                Text {
                    Layout.fillWidth: true
                    text: root.visibleCount + (root.collectionView ? root.collectionView.countSuffix : "")
                    color: _visualPalette.textSecondary
                    font.pixelSize: Theme.fontCaption
                }
                Text {
                    text: root.collectionView ? root.collectionView.actionText : ""
                    color: _visualPalette.textSecondary
                    font.pixelSize: Theme.fontCaption
                }
            }
        }
    }
}
