import QtQuick
import QtQuick.Window
import QtQuick.Effects
import "../theme"
import "glass/LiquidGlass" as Liquid

Item {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root
    property real cornerRadius: Theme.radiusMedium
    property real cornerPower: -1
    property color tintColor: _visualPalette.surfaceContainerLow
    property string variant: "regular"
    property bool interactive: false
    property bool hovered: false
    property bool focused: false
    property bool elevated: false
    property bool lensActive: false
    property real specularIntensity: -1
    property real tintStrength: variantOpacity
    property real opacityFloor: 0
    property real blurRadius: -1
    property color backgroundBaseColor: _visualPalette.surface
    property real minimumTintOpacity: 0
    property bool pressed: false
    property bool pointerReactive: false
    property bool overlay: false

    function materialNumber(key, fallback) {
        const value = Theme.glassMaterial[key]
        return typeof value === "number" && isFinite(value) ? value : fallback
    }

    readonly property real variantOpacity: {
        const dark = _visualPalette.darkMode
        switch (variant) {
        case "surface": return materialNumber(dark ? "surfaceDarkOpacity" : "surfaceLightOpacity", dark ? 0.18 : 0.14)
        case "clear": return materialNumber(dark ? "clearDarkOpacity" : "clearLightOpacity", dark ? 0.20 : 0.16)
        case "tinted": return materialNumber(dark ? "tintedDarkOpacity" : "tintedLightOpacity", dark ? 0.78 : 0.74)
        case "well": return materialNumber(dark ? "wellDarkOpacity" : "wellLightOpacity", dark ? 0.30 : 0.24)
        case "prominent": return materialNumber(dark ? "prominentDarkOpacity" : "prominentLightOpacity", dark ? 0.56 : 0.44)
        default: return materialNumber(dark ? "controlDarkOpacity" : "controlLightOpacity", dark ? 0.28 : 0.36)
        }
    }
    readonly property real effectiveTintOpacity: Math.min(1, Math.max(0, opacityFloor,
        minimumTintOpacity, tintColor.a * tintStrength + (focused ? 0.06 : 0),
        !systemBackdropActive && !overlay && !safeBackgroundSource ? (_visualPalette.darkMode ? 0.84 : 0.82) : 0))
    readonly property bool reactive: pointerReactive || interactive
    readonly property real touchAmount: lensActive ? 1 : reactive
        ? (pressed ? 1 : hovered || hover.hovered ? 0.45 : 0) : 0
    readonly property real specular: Math.max(0, Math.min(1,
        (specularIntensity >= 0 ? specularIntensity
         : materialNumber(_visualPalette.darkMode ? "specularDark" : "specularLight", 0.62))
        * (variant === "surface" ? 0.22 : variant === "well" ? 0.45 : 1)
        * (enabled ? 1 : 0.45) + touchAmount * 0.18))
    readonly property real opticalRadius: Math.max(0, Math.min(cornerRadius, width / 2, height / 2))
    readonly property var host: root.Window.window
    property bool systemBackdropActive: host && host.glassBackgroundReady !== undefined
        && host.glassBackgroundReady
    readonly property bool windowBackdropTinted: host && host.systemBackdropTinted !== undefined
        && host.systemBackdropTinted
    readonly property Item windowBackgroundSource: {
        let candidate = host
        while (candidate) {
            if (candidate.glassBackgroundSource !== undefined && candidate.glassBackgroundSource)
                return candidate.glassBackgroundSource
            candidate = candidate.transientParent || null
        }
        return null
    }
    property Item backgroundSource: windowBackgroundSource
    // A texture source must never contain the effect that samples it.
    readonly property Item safeBackgroundSource: {
        let node = root
        while (node) {
            if (node === backgroundSource) return null
            node = node.parent
        }
        return backgroundSource
    }
    readonly property point sourcePosition: {
        let node = root
        let geometryRevision = 0
        while (node) {
            geometryRevision += node.x + node.y + node.width + node.height
            node = node.parent
        }
        return safeBackgroundSource ? root.mapToItem(safeBackgroundSource, 0, 0) : Qt.point(0, 0)
    }
    readonly property color nativeBorderColor: Qt.alpha("white",
        (_visualPalette.darkMode ? 0.14 : 0.42)
        * (enabled ? 1 : 0.45) * (variant === "surface" ? 0.45 : 1))
    readonly property bool effectsAvailable: GraphicsInfo.api !== GraphicsInfo.Software
    visible: _visualPalette.glassMode

    Loader {
        anchors.fill: parent
        active: root.visible && root.effectsAvailable && root.width > 0 && root.height > 0
        sourceComponent: root.safeBackgroundSource ? opticalComponent : nativeComponent
    }
    Component {
        id: opticalComponent
        Liquid.GlassSurface {
            anchors.fill: parent
            backdrop: root.safeBackgroundSource
            backdropColor: root.backgroundBaseColor
            radius: root.opticalRadius
            dark: root._visualPalette.darkMode
            variant: root.variant
            cornerPower: root.cornerPower >= 0 ? root.cornerPower : root.materialNumber("cornerPower", 4)
            hiChroma: root.materialNumber("hiChroma", 0.45)
            specular: root.specular
            fresnel: root.specular * 0.35
            innerShadow: root.variant === "well" ? 0.20 : 0.04
            outerContour: Qt.point(0.15, 0.35)
            held: root.lensActive
            heldGlow: 1.3
            blurRadius: root.blurRadius
            toneLift: dark ? root.materialNumber("darkLift", 0) : 0
            tintAmount: root.materialNumber("tintAmount", 35)
            tint: [root.tintColor.r, root.tintColor.g, root.tintColor.b, root.effectiveTintOpacity]
            touch: hover.point.position
            touchAmount: root.touchAmount
            Behavior on touchAmount { NumberAnimation { duration: 140 } }
            followsMovement: root.visible && root.safeBackgroundSource !== null
        }
    }
    Component {
        id: nativeComponent
        Item {
            // Render the body and its Gaussian shadow together, without a second
            // translucent fill or a separate stack of hard-edged rectangles.
            layer.enabled: root.visible && root.effectsAvailable && root.elevated
                && root.variant !== "well" && root.variant !== "surface"
            layer.effect: MultiEffect {
                shadowEnabled: true
                shadowBlur: 0.42
                shadowVerticalOffset: root.pressed ? 1 : 3
                shadowColor: Qt.alpha("black", root._visualPalette.darkMode ? 0.32 : 0.14)
            }
            ShaderEffect {
                anchors.fill: parent
                fragmentShader: "glass/LiquidGlass/shaders/nativeglass.frag.qsb"
                property point uSize: Qt.point(width, height)
                property real uRadius: root.opticalRadius
                property vector4d uTint: Qt.vector4d(root.tintColor.r, root.tintColor.g,
                    root.tintColor.b, root.effectiveTintOpacity)
                property point uTouch: hover.point.position
                property real uTouchAmount: root.touchAmount
                Behavior on uTouchAmount { NumberAnimation { duration: 140 } }
            }
            Rectangle {
                anchors.fill: parent
                visible: root.variant === "well"
                radius: root.opticalRadius
                gradient: Gradient {
                    GradientStop { position: 0; color: Qt.alpha("black", 0.08) }
                    GradientStop { position: 0.5; color: "transparent" }
                }
            }
            Rectangle {
                anchors.fill: parent
                radius: root.opticalRadius
                color: "transparent"
                border.width: 1
                border.color: root.nativeBorderColor
            }
        }
    }
    Rectangle {
        anchors.fill: parent
        visible: !root.effectsAvailable
        radius: root.opticalRadius
        color: Qt.alpha(root.tintColor, root.effectiveTintOpacity)
        border.width: 1
        border.color: root.nativeBorderColor
    }
    Rectangle {
        anchors.fill: parent
        visible: root.focused
        radius: root.opticalRadius
        color: "transparent"
        border.width: 2
        border.color: root._visualPalette.primary
    }
    HoverHandler { id: hover; enabled: root.reactive; blocking: false }
}
