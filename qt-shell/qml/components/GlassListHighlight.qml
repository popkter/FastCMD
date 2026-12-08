import QtQuick
import QtQuick.Window
import "../theme"

GlassSurface {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root
    property bool selected: false
    property color hoverColor: _visualPalette.textPrimary
    property bool outlineVisible: selected
    overlay: true
    visible: _visualPalette.glassMode && (selected || hovered)
    tintColor: selected ? Qt.alpha(_visualPalette.primaryContainer, 1) : hoverColor
    variant: selected ? "tinted" : "clear"
    interactive: true
    elevated: selected
    specularIntensity: outlineVisible ? -1 : 0.35
}
