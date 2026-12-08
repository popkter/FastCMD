import QtQuick
import QtQuick.Effects

Item {
    id: root
    required property Item source
    required property rect bounds
    required property real blurRadius
    required property real refractionMargin

    // Keep samples outside the visible outline available to both the blur and
    // refraction. The crop is local to a popup and never includes the popup.
    readonly property real frostRadius: Math.min(64, blurRadius)
    readonly property real padding: Math.ceil(frostRadius * 1.5 + refractionMargin)
    readonly property rect captureRect: Qt.rect(bounds.x - padding, bounds.y - padding,
        bounds.width + 2 * padding, bounds.height + 2 * padding)
    readonly property Item texture: blurRadius > 0 ? blurredTexture : crop
    width: captureRect.width
    height: captureRect.height

    ShaderEffectSource {
        id: crop
        sourceItem: root.source
        sourceRect: root.captureRect
        textureSize: Qt.size(Math.ceil(root.width * 0.65), Math.ceil(root.height * 0.65))
        smooth: true
        visible: false
    }

    MultiEffect {
        id: blur
        anchors.fill: parent
        source: crop
        visible: root.blurRadius > 0
        autoPaddingEnabled: false
        blurEnabled: true
        blurMax: 64
        blur: root.frostRadius / blurMax
    }
    ShaderEffectSource {
        id: blurredTexture
        sourceItem: root.blurRadius > 0 ? blur : null
        textureSize: crop.textureSize
        hideSource: true
        smooth: true
        visible: false
    }
}
