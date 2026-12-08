import QtQuick

GlassSurface {
    id: root
    property bool selected: false
    property color hoverColor: _visualPalette.navigationHover
    property bool outlineVisible: selected
    overlay: true
    contentColor: _visualPalette.textPrimary
    visible: _visualPalette.glassMode && (selected || hovered)
    tintColor: selected ? Qt.alpha(_visualPalette.primaryContainer, 1) : hoverColor
    variant: selected ? "tinted" : "regular"
    interactive: true
    specularIntensity: outlineVisible ? -1 : 0.35
}
