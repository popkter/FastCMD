import QtQuick
import QtQuick.Window
import QtQuick.Controls
import "../theme"

Switch {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: control
    spacing: Theme.space12
    font.pixelSize: Theme.fontBody
    indicator: Rectangle {
        x: control.leftPadding; y: (control.height - height) / 2
        width: 52; height: 28; radius: height / 2
        opacity: control.enabled ? 1 : 0.5
        color: _visualPalette.glassMode ? "transparent" : control.checked ? _visualPalette.primary : _visualPalette.outline
        border.width: !_visualPalette.glassMode && control.activeFocus ? 2 : 0
        border.color: _visualPalette.textPrimary
        GlassSurface {
            anchors.fill: parent; cornerRadius: parent.radius; pressed: control.down
            tintColor: control.checked ? _visualPalette.primary : _visualPalette.darkMode
                ? _visualPalette.surfaceContainerHigh : Qt.alpha(_visualPalette.outline, 1)
            opacityFloor: !control.checked && !_visualPalette.darkMode ? 0.58 : 0
            variant: control.checked ? "tinted" : "well"
            interactive: true
            hovered: control.hovered
            focused: control.activeFocus
        }
        Rectangle {
            objectName: "switchThumb"
            width: _visualPalette.glassMode && control.down ? 28 : 22
            height: _visualPalette.glassMode && control.down ? 24 : 22
            radius: height / 2
            x: control.checked ? parent.width - width - 3 : 3
            anchors.verticalCenter: parent.verticalCenter
            color: _visualPalette.glassMode ? "transparent" : _visualPalette.primaryForeground
            GlassSurface {
                anchors.fill: parent; cornerRadius: parent.radius
                overlay: true
                tintColor: "#ffffff"
                variant: control.down ? "clear" : "tinted"
                tintStrength: control.down ? variantOpacity : 0.90
                interactive: true
                elevated: true
                hovered: control.hovered
                pressed: control.down
                lensActive: control.down
            }
            Behavior on width { enabled: _visualPalette.glassMode; NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
            Behavior on height { enabled: _visualPalette.glassMode; NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
            Behavior on x { NumberAnimation { duration: Theme.motionFast } }
        }
    }
    contentItem: Text {
        text: control.text; font: control.font
        leftPadding: control.indicator.width + control.spacing
        color: control.enabled ? _visualPalette.textPrimary : _visualPalette.textSecondary
        verticalAlignment: Text.AlignVCenter
    }
}
