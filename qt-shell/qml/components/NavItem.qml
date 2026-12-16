import QtQuick
import QtQuick.Window
import QtQuick.Layouts
import "../theme"

Item {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root
    clip: !compact
    required property string label
    required property string iconName
    property string shortcutText: ""
    property Item shortcutLayer: null
    property bool selected: false
    property bool compact: false
    property bool dense: false
    property bool sharedSelectionBackground: false
    property bool selectedForeground: selected
    readonly property bool _drawSelectedBackground: selected && !sharedSelectionBackground
    readonly property bool hovered: mouseArea.containsMouse
    readonly property bool pressed: mouseArea.pressed
    readonly property int selectionInset: compact ? Theme.navigationItemInset : 0
    readonly property real selectionRadius: compact ? Theme.radiusSmall : Theme.radiusMedium
    readonly property real selectionScale: pressFeedback.scale
    readonly property bool selectionInHoverTip: navTip.inOverlay
    readonly property color glassSelectionTint: Qt.darker(_visualPalette.navigationSelected, _visualPalette.darkMode ? 1 : 1.4)
    readonly property bool labelExpanded: compact && navTip.opened
    signal clicked()

    Accessible.role: Accessible.Button
    Accessible.name: label
    Accessible.description: shortcutText
    Accessible.selected: selected
    Accessible.onPressAction: root.clicked()

    implicitHeight: compact ? Theme.navigationItemHeight : (dense ? Theme.controlHeightLarge : 52)

    PressFeedback {
        id: pressFeedback
        pressed: mouseArea.pressed
    }

    HoverTips {
        id: navTip
        objectName: "navItemHoverTip"
        anchors.fill: parent
        anchors.margins: root.selectionInset
        hovered: root.hovered
        forceOpen: !!root.shortcutLayer && root.shortcutText.length > 0
        overlayTarget: root.shortcutLayer
        available: root.compact
        activationSource: mouseArea
        controlScale: pressFeedback.scale
        cornerRadius: root.selectionRadius
        text: root.label + (root.shortcutText.length > 0 ? " (" + root.shortcutText + ")" : "")
        pillColor: root.selected ? (_visualPalette.glassMode
            ? root.glassSelectionTint
            : _visualPalette.navigationSelected) : "transparent"
        textColor: root.selected ? _visualPalette.navigationActiveIcon : _visualPalette.textPrimary

        background: Rectangle {
            id: iconBackground
            objectName: "navItemBackground"
            anchors.fill: parent
            radius: root.selectionRadius
            color: _visualPalette.glassMode ? "transparent"
                : root._drawSelectedBackground ? _visualPalette.navigationSelected
                : !root.selected && root.hovered ? _visualPalette.navigationHover : "transparent"

            GlassSurface {
                anchors.fill: parent
                cornerRadius: parent.radius
                visible: _visualPalette.glassMode && (root._drawSelectedBackground || (!root.selected && root.hovered))
                variant: root._drawSelectedBackground ? "tinted" : "clear"
                tintColor: root._drawSelectedBackground ? root.glassSelectionTint : _visualPalette.navigationHover
                elevated: root._drawSelectedBackground
                interactive: true
                hovered: root.hovered
                pressed: root.pressed
            }
        }

        foreground: RowLayout {
            anchors.fill: parent
            anchors.leftMargin: root.compact ? 0 : Theme.space16
            anchors.rightMargin: root.compact ? 0 : Theme.space12
            spacing: root.compact ? 0 : Theme.space12

            Item { visible: root.compact; Layout.fillWidth: true }
            MaterialIcon {
                icon: root.iconName
                iconSize: root.compact ? _visualPalette.navigationIconSize : 21
                renderType: Text.QtRendering
                color: root.selectedForeground ? (_visualPalette.navigationActiveIcon)
                                     : (_visualPalette.navigationIcon)
                Layout.preferredWidth: root.compact ? _visualPalette.navigationIconSize : 24
                Layout.preferredHeight: root.compact ? _visualPalette.navigationIconSize : 32
                Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
            }
            Text {
                visible: !root.compact
                text: root.label
                color: root.selectedForeground ? (_visualPalette.glassMode ? _visualPalette.navigationActiveIcon : _visualPalette.primary) : _visualPalette.textPrimary
                font.pixelSize: Theme.fontComponentTitle
                font.weight: root.selected ? Font.Bold : Font.Medium
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                elide: Text.ElideRight
            }
            Item { visible: root.compact; Layout.fillWidth: true }
        }
    }

    MouseArea {
        id: mouseArea
        z: 0
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
