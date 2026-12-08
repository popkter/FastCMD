import QtQuick
import QtQuick.Window
import QtQuick.Controls
import "../theme"

CheckBox {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: control
    spacing: Theme.space8
    padding: Theme.space4
    font.pixelSize: Theme.fontBody
    implicitHeight: Math.max(Theme.controlHeight, contentItem.implicitHeight + topPadding + bottomPadding)
    indicator: Rectangle {
        x: control.leftPadding
        y: (control.height - height) / 2
        width: 22; height: 22; radius: Theme.radiusTiny
        opacity: control.enabled ? 1 : 0.5
        color: _visualPalette.glassMode ? "transparent" : control.checked ? _visualPalette.primary : _visualPalette.inputDefault
        scale: _visualPalette.glassMode && !Theme.reducedMotion && control.down ? 0.94 : 1
        Behavior on scale { enabled: _visualPalette.glassMode && !Theme.reducedMotion; NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
        border.color: control.activeFocus ? _visualPalette.primary : _visualPalette.outline
        border.width: _visualPalette.glassMode ? 0 : control.activeFocus ? 2 : 1
        GlassSurface {
            anchors.fill: parent; cornerRadius: parent.radius; pressed: control.down
            tintColor: control.checked ? _visualPalette.primary : _visualPalette.darkMode
                ? _visualPalette.surfaceContainerLow : Qt.alpha(_visualPalette.outline, 1)
            opacityFloor: !control.checked && !_visualPalette.darkMode ? 0.48 : 0
            variant: control.checked ? "tinted" : "well"
            contentColor: control.checked ? _visualPalette.primaryForeground : "transparent"
            interactive: true
            elevated: control.checked
            hovered: control.hovered
            focused: control.activeFocus
        }
        MaterialIcon {
            anchors.centerIn: parent; icon: "check"; iconSize: 18
            visible: control.checked; color: _visualPalette.primaryForeground
        }
    }
    contentItem: Text {
        text: control.text; font: control.font
        leftPadding: control.indicator.width + control.spacing
        color: control.enabled ? _visualPalette.textPrimary : _visualPalette.textSecondary
        verticalAlignment: Text.AlignVCenter; wrapMode: Text.Wrap
    }
}
