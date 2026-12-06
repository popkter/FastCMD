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
    property bool selected: false
    property bool compact: false
    property bool dense: false
    readonly property bool labelExpanded: compact && navTip.opened
    signal clicked()

    implicitHeight: compact ? Theme.navigationItemHeight : (dense ? Theme.controlHeightLarge : 52)

    HoverTips {
        id: navTip
        objectName: "navItemHoverTip"
        anchors.fill: parent
        anchors.margins: root.compact ? Theme.navigationItemInset : 0
        hovered: mouseArea.containsMouse
        available: root.compact
        activationSource: mouseArea
        cornerRadius: root.compact ? Theme.radiusSmall : Theme.radiusMedium
        text: root.label + (root.shortcutText.length > 0 ? " (" + root.shortcutText + ")" : "")
        pillColor: root.selected ? (_visualPalette.glassMode
            ? Qt.darker(_visualPalette.navigationSelected, _visualPalette.darkMode ? 1 : 1.4)
            : _visualPalette.navigationSelected) : "transparent"
        textColor: root.selected ? _visualPalette.navigationActiveIcon : _visualPalette.textPrimary

        background: Rectangle {
            id: iconBackground
            objectName: "navItemBackground"
            anchors.fill: parent
            radius: root.compact ? Theme.radiusSmall : Theme.radiusMedium
            color: _visualPalette.glassMode ? "transparent" : root.selected ? _visualPalette.navigationSelected
                : (mouseArea.containsMouse ? _visualPalette.navigationHover : "transparent")

            GlassSurface {
                anchors.fill: parent
                cornerRadius: parent.radius
                visible: _visualPalette.glassMode && (root.selected || mouseArea.containsMouse)
                variant: root.selected ? "tinted" : "clear"
                tintColor: root.selected ? Qt.darker(_visualPalette.navigationSelected, _visualPalette.darkMode ? 1 : 1.4)
                                         : _visualPalette.navigationHover
                elevated: root.selected
                interactive: true
                hovered: mouseArea.containsMouse
                pressed: mouseArea.pressed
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
                color: root.selected ? (_visualPalette.navigationActiveIcon)
                                     : (_visualPalette.navigationIcon)
                Layout.preferredWidth: root.compact ? _visualPalette.navigationIconSize : 24
                Layout.preferredHeight: root.compact ? _visualPalette.navigationIconSize : 32
                Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
            }
            Text {
                visible: !root.compact
                text: root.label
                color: root.selected ? (_visualPalette.glassMode ? _visualPalette.navigationActiveIcon : _visualPalette.primary) : _visualPalette.textPrimary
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
