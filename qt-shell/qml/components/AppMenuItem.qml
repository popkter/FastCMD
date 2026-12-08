import QtQuick
import QtQuick.Window
import QtQuick.Controls
import "../theme"

MenuItem {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: control

    property bool destructive: false

    implicitHeight: Theme.menuItemHeight
    leftPadding: Theme.space12
    rightPadding: control.subMenu !== null ? Theme.space32 : Theme.space12

    arrow: MaterialIcon {
        x: control.mirrored ? control.padding : control.width - width - Theme.space8
        y: (control.height - height) / 2
        width: 16
        height: 16
        visible: control.subMenu !== null
        icon: "chevron_right"
        iconSize: 16
        color: _visualPalette.textSecondary
        opacity: control.enabled ? 0.9 : 0.42
    }

    contentItem: Text {
        text: control.text
        color: control.destructive ? _visualPalette.errorColor
              : control.enabled ? _visualPalette.textPrimary : _visualPalette.textSecondary
        opacity: control.enabled ? 1 : 0.48
        font.pixelSize: Theme.fontSupporting
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }

    background: Rectangle {
        radius: Theme.radiusSmall
        color: !_visualPalette.glassMode && control.highlighted ? _visualPalette.popupHover : "transparent"
        GlassListHighlight {
            objectName: "menuItemGlass"
            anchors.fill: parent
            cornerRadius: parent.radius
            hovered: control.highlighted
            pressed: control.down
            hoverColor: _visualPalette.popupHover
            contentColor: control.destructive ? _visualPalette.errorColor
                : control.enabled ? _visualPalette.textPrimary : _visualPalette.textSecondary
        }
    }
}
