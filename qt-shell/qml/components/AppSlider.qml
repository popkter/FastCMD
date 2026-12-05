import QtQuick
import QtQuick.Window
import QtQuick.Controls
import "../theme"

Slider {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: control
    implicitHeight: Theme.controlHeight
    background: Rectangle {
        x: control.leftPadding; y: (control.height - height) / 2
        width: control.availableWidth; height: Theme.space4; radius: height / 2
        color: _visualPalette.glassMode ? "transparent" : _visualPalette.outlineVariant
        GlassSurface {
            anchors.fill: parent; cornerRadius: parent.radius
            tintColor: _visualPalette.darkMode ? _visualPalette.outlineVariant : Qt.alpha(_visualPalette.outline, 1)
            variant: "well"
            opacityFloor: _visualPalette.darkMode ? 0 : 0.58
        }
        Rectangle {
            width: control.visualPosition * parent.width; height: parent.height; radius: height / 2; color: _visualPalette.glassMode ? "transparent" : _visualPalette.primary
            GlassSurface {
                anchors.fill: parent; cornerRadius: parent.radius; tintColor: _visualPalette.primary
                variant: "tinted"
            }
        }
    }
    handle: Rectangle {
        x: control.leftPadding + control.visualPosition * (control.availableWidth - width)
        y: (control.height - height) / 2
        width: _visualPalette.glassMode ? (control.pressed ? 32 : 26) : 20
        height: _visualPalette.glassMode ? (control.pressed ? 22 : 18) : 20
        radius: height / 2
        Behavior on width { enabled: _visualPalette.glassMode; NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
        Behavior on height { enabled: _visualPalette.glassMode; NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
        color: _visualPalette.glassMode ? "transparent" : control.enabled ? _visualPalette.primary : _visualPalette.outline
        border.color: _visualPalette.textPrimary; border.width: !_visualPalette.glassMode && control.activeFocus ? 2 : 0
        GlassSurface {
            anchors.fill: parent; cornerRadius: parent.radius; pressed: control.pressed
            overlay: true
            tintColor: "#ffffff"
            variant: control.pressed ? "clear" : "tinted"
            tintStrength: control.pressed ? variantOpacity : 0.90
            interactive: true
            elevated: control.enabled
            hovered: control.hovered
            focused: control.activeFocus
            lensActive: control.pressed
        }
    }
}
