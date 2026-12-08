import QtQuick
import QtQuick.Window
import QtQuick.Controls
import "../theme"

Slider {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: control
    property real plainHandleSize: 20
    property bool handleHeld: pressed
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
        width: _visualPalette.glassMode ? (control.handleHeld && !Theme.reducedMotion ? 32 : 26) : control.plainHandleSize
        height: _visualPalette.glassMode ? (control.handleHeld && !Theme.reducedMotion ? 22 : 18) : control.plainHandleSize
        radius: height / 2
        Behavior on width { enabled: _visualPalette.glassMode && !Theme.reducedMotion; NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
        Behavior on height { enabled: _visualPalette.glassMode && !Theme.reducedMotion; NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
        color: _visualPalette.glassMode ? "transparent" : control.enabled ? _visualPalette.primary : _visualPalette.outline
        border.color: _visualPalette.textPrimary; border.width: !_visualPalette.glassMode && control.activeFocus ? 2 : 0
        GlassSurface {
            anchors.fill: parent; cornerRadius: parent.radius; pressed: control.handleHeld
            overlay: true
            tintColor: "#ffffff"
            variant: control.handleHeld ? "clear" : "tinted"
            tintStrength: control.handleHeld ? variantOpacity : 0.90
            opacityFloor: control.handleHeld ? 0.72 : 0
            strokeColor: _visualPalette.outline
            interactive: true
            elevated: control.enabled
            hovered: control.hovered
            focused: control.activeFocus
            lensActive: control.handleHeld
        }
    }
}
