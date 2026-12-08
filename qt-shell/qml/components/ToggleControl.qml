import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

Rectangle {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: toggle

    property bool checked: false
    signal toggled(bool value)

    implicitWidth: 52
    implicitHeight: 28
    Layout.preferredWidth: 52
    Layout.preferredHeight: 28
    radius: height / 2
    opacity: enabled ? 1 : 0.48
    color: _visualPalette.glassMode ? "transparent" : !enabled ? _visualPalette.surfaceContainerHigh : (checked ? _visualPalette.primary : _visualPalette.outline)

    GlassSurface {
        anchors.fill: parent
        cornerRadius: toggle.radius
        tintColor: !toggle.enabled ? _visualPalette.surfaceContainerHigh
                   : toggle.checked ? _visualPalette.primary : _visualPalette.darkMode
                       ? _visualPalette.surfaceContainerHigh : Qt.alpha(_visualPalette.outline, 1)
        opacityFloor: toggle.enabled && !toggle.checked && !_visualPalette.darkMode ? 0.58 : 0
        variant: toggle.checked ? "tinted" : "well"
        interactive: true
        hovered: mouseArea.containsMouse
        pressed: mouseArea.pressed
    }

    Rectangle {
        objectName: "toggleThumb"
        width: 22
        height: 22
        radius: height / 2
        x: toggle.checked ? toggle.width - width - 3 : 3
        anchors.verticalCenter: parent.verticalCenter
        color: _visualPalette.glassMode ? "transparent" : _visualPalette.toggleThumb
        GlassSurface {
            objectName: "switchThumbGlass"
            anchors.fill: parent
            cornerRadius: parent.radius
            overlay: true
            tintColor: "#ffffff"
            variant: "tinted"
            tintStrength: 0.90
            interactive: true
            elevated: true
            hovered: mouseArea.containsMouse
            pressed: mouseArea.pressed
            lensActive: mouseArea.pressed
        }
        Behavior on x {
            enabled: !Theme.reducedMotion
            NumberAnimation {
                duration: 140
                easing.type: Easing.OutCubic
            }
        }
    }

    MouseArea {
        id: mouseArea
        hoverEnabled: _visualPalette.glassMode
        anchors.fill: parent
        enabled: toggle.enabled
        cursorShape: toggle.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: if (toggle.enabled) toggle.toggled(!toggle.checked)
    }
}
