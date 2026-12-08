import QtQuick
import QtQuick.Window
import QtQuick.Effects
import "../theme"

Item {
    id: root
    readonly property var _visualPalette: Theme.paletteFor(this)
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
    property color contentColor: "transparent"
    property color strokeColor: "transparent"
    property var adjustments: Theme.glassPreferences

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
    readonly property real frostScale: Theme.glassAdjustment(adjustments, "frost") / 100
    readonly property real effectiveBlurRadius: {
        const radius = Math.max(0, Math.min(64, blurRadius))
        return frostScale <= 1 ? radius * frostScale
            : radius + Math.min(radius, 64 - radius) * (frostScale - 1)
    }
    readonly property real effectiveTintOpacity: {
        const fallback = !systemBackdropActive && !overlay && !safeBackgroundSource
            ? (_visualPalette.darkMode ? 0.84 : 0.82) : 0
        const nominal = Math.min(1, Math.max(fallback, opacityFloor, minimumTintOpacity,
            tintColor.a * tintStrength + (focused ? 0.06 : 0)))
        const scale = Theme.glassAdjustment(adjustments, "tint") / 100
        const tint = scale <= 1 ? nominal * scale : nominal + (1 - nominal) * (scale - 1)
        // A less frosted backdrop needs a stronger film to suppress text and detail behind the label.
        const film = blurRadius > 0 && contentColor.a > 0 && frostScale < 1
            ? tint + Math.max(0, 0.9 - tint) * (1 - frostScale) : tint
        return Math.max(fallback, film)
    }
    readonly property bool reactive: pointerReactive || interactive
    readonly property real touchAmount: Theme.reducedMotion ? 0 : lensActive ? 1 : reactive
        ? (pressed ? 1 : hovered || hover.hovered ? 0.45 : 0) : 0
    readonly property real specular: {
        const nominal = Math.max(0, Math.min(1,
            (specularIntensity >= 0 ? specularIntensity
             : materialNumber(_visualPalette.darkMode ? "specularDark" : "specularLight", 0.62))
            * (variant === "surface" ? 0.22 : variant === "well" ? 0.55 : 1)
            * (enabled ? 1 : 0.45) + touchAmount * 0.18))
        const scale = Theme.glassAdjustment(adjustments, "highlights") / 100
        return scale <= 1 ? nominal * scale : nominal + Math.min(nominal, 1 - nominal) * (scale - 1)
    }
    readonly property real opticalRadius: Math.max(0, Math.min(cornerRadius, width / 2, height / 2))
    readonly property real opticalPower: cornerPower >= 0 ? Math.max(2, Math.min(6, cornerPower))
        : opticalRadius >= Math.min(width, height) / 2 ? 2
        : Math.max(2, Math.min(6, materialNumber("cornerPower", 4)
            + 2 * (1 - Theme.glassAdjustment(adjustments, "corner_roundness") / 100)))
    readonly property real opticalRefraction: Math.min(12, Math.min(width, height) * 0.23)
        * (variant === "well" || variant === "surface" ? 0.42 : 1)
        * Theme.glassAdjustment(adjustments, "refraction") / 100
    readonly property var host: root.Window.window
    property bool systemBackdropActive: !!host && host.glassBackgroundReady === true
    readonly property bool windowBackdropTinted: !!host && host.systemBackdropTinted === true
    readonly property Item windowBackgroundSource: host && host.glassBackgroundSource !== undefined
        ? host.glassBackgroundSource : null
    property Item backgroundSource: windowBackgroundSource
    readonly property Item safeBackgroundSource: {
        for (let item = root; item; item = item.parent) {
            if (item === backgroundSource)
                return null
        }
        return backgroundSource
    }
    readonly property Item sharedBackdrop: safeBackgroundSource === windowBackgroundSource && host
        && host.glassBackgroundTexture !== undefined ? host.glassBackgroundTexture : null
    readonly property bool effectsAvailable: GraphicsInfo.api !== GraphicsInfo.Software
    readonly property bool shaderAllowed: visible && effectsAvailable && width > 0 && height > 0
    readonly property Item sampleSource: shaderAllowed && !Theme.reducedTransparency ? safeBackgroundSource : null

    function linear(channel) {
        return channel <= 0.04045 ? channel / 12.92 : Math.pow((channel + 0.055) / 1.055, 2.4)
    }

    function srgb(channel) {
        return channel <= 0.0031308 ? channel * 12.92 : 1.055 * Math.pow(channel, 1 / 2.4) - 0.055
    }

    function luminance(color) {
        return 0.2126 * linear(color.r) + 0.7152 * linear(color.g) + 0.0722 * linear(color.b)
    }

    // Text stays above the lens. Bound luminance after refraction and lighting
    // so a bright video or a dark terminal cannot wash out foreground labels.
    readonly property real contentLuminance: luminance(contentColor)
    readonly property real contrastDirection: contentColor.a === 0 ? 0 : contentLuminance < 0.179 ? 1 : -1
    readonly property real contrastLimit: contrastDirection > 0
        ? Math.min(1, 4.6 * (contentLuminance + 0.05) - 0.05)
        : Math.max(0, (contentLuminance + 0.05) / 4.6 - 0.05)
    readonly property bool solidBase: Theme.reducedTransparency || contrastDirection !== 0
    readonly property color materialOutline: focused ? _visualPalette.primary
        : strokeColor.a > 0 ? strokeColor : Qt.alpha(_visualPalette.outline,
            variant === "well" ? 0.58 : variant === "clear" || variant === "surface" ? 0.12 : 0.32)

    function fallbackColor() {
        let opacity = Math.min(1, Theme.reducedTransparency ? 1 : effectiveTintOpacity)
        if (contrastDirection === 0)
            return Qt.alpha(tintColor, opacity)

        const base = backgroundBaseColor
        const color = Qt.rgba(
            base.r * (1 - opacity) + tintColor.r * opacity,
            base.g * (1 - opacity) + tintColor.g * opacity,
            base.b * (1 - opacity) + tintColor.b * opacity, 1)
        const current = luminance(color)
        if (contrastDirection > 0 && current < contrastLimit) {
            const lift = (contrastLimit - current) / (1 - current)
            return Qt.rgba(srgb(linear(color.r) * (1 - lift) + lift),
                srgb(linear(color.g) * (1 - lift) + lift), srgb(linear(color.b) * (1 - lift) + lift), 1)
        }
        if (contrastDirection < 0 && current > contrastLimit) {
            const gain = contrastLimit / current
            return Qt.rgba(srgb(linear(color.r) * gain), srgb(linear(color.g) * gain),
                srgb(linear(color.b) * gain), 1)
        }
        return color
    }

    // Both coordinates can move independently as pages scroll and controls
    // animate. Track the item chains so the texture stays in scene space.
    function trackGeometry(item) {
        for (; item; item = item.parent) {
            item.x; item.y; item.width; item.height; item.scale; item.rotation; item.transformOrigin
        }
    }

    readonly property var textureMapping: {
        const source = sampleSource
        if (!source || source.width <= 0 || source.height <= 0)
            return null
        trackGeometry(root)
        trackGeometry(source)
        return {
            origin: source.mapFromItem(root, 0, 0),
            across: source.mapFromItem(root, root.width, 0),
            down: source.mapFromItem(root, 0, root.height),
            bounds: source.mapFromItem(root, 0, 0, root.width, root.height)
        }
    }

    visible: _visualPalette.glassMode

    Loader {
        id: capture
        active: root.textureMapping !== null && !root.sharedBackdrop
        sourceComponent: Component {
            GlassBackdropCapture {
                source: root.sampleSource
                bounds: root.textureMapping ? root.textureMapping.bounds : Qt.rect(0, 0, 1, 1)
                blurRadius: root.effectiveBlurRadius
                refractionMargin: Math.max(16, Math.ceil(root.opticalRefraction * 1.28 + 2))
            }
        }
    }

    Loader {
        anchors.fill: parent
        active: root.shaderAllowed && root.elevated && !Theme.reducedTransparency
            && root.variant !== "well" && root.variant !== "surface"
        sourceComponent: Component {
            RectangularShadow {
                radius: root.opticalRadius
                blur: 8
                offset.y: root.pressed ? 1 : 2
                color: Qt.alpha("black", root._visualPalette.darkMode ? 0.33 : 0.16)
            }
        }
    }

    ShaderEffect {
        id: lens
        anchors.fill: parent
        visible: root.shaderAllowed && status !== ShaderEffect.Error
        fragmentShader: backdropTexture ? "glass/glasssurface.frag.qsb" : "glass/glasssurface-solid.frag.qsb"
        property var backdropTexture: root.sampleSource
            ? root.sharedBackdrop || (capture.item ? capture.item.texture : null) : null
        readonly property rect imageRect: capture.item ? capture.item.captureRect
            : root.sampleSource ? Qt.rect(0, 0, root.sampleSource.width, root.sampleSource.height) : Qt.rect(0, 0, 1, 1)
        readonly property var mapping: root.textureMapping

        function uv(point) {
            return Qt.point((point.x - imageRect.x) / Math.max(1, imageRect.width),
                (point.y - imageRect.y) / Math.max(1, imageRect.height))
        }

        property point size: Qt.point(Math.max(1, width), Math.max(1, height))
        property vector4d tint: Qt.vector4d(root.tintColor.r, root.tintColor.g, root.tintColor.b,
            Theme.reducedTransparency ? 1 : root.effectiveTintOpacity)
        property vector4d baseColor: Qt.vector4d(root.backgroundBaseColor.r, root.backgroundBaseColor.g,
            root.backgroundBaseColor.b, root.solidBase ? 1 : 0)
        property vector4d outlineColor: Qt.vector4d(root.materialOutline.r, root.materialOutline.g,
            root.materialOutline.b, root.materialOutline.a)
        property point uvOrigin: mapping ? uv(mapping.origin) : Qt.point(0, 0)
        property point uvAcross: mapping
            ? Qt.point(uv(mapping.across).x - uvOrigin.x, uv(mapping.across).y - uvOrigin.y) : Qt.point(1, 0)
        property point uvDown: mapping
            ? Qt.point(uv(mapping.down).x - uvOrigin.x, uv(mapping.down).y - uvOrigin.y) : Qt.point(0, 1)
        property point touch: hover.hovered ? hover.point.position : Qt.point(width / 2, height / 2)
        property real radius: root.opticalRadius
        property real cornerPower: root.opticalPower
        property real refraction: mapping ? root.opticalRefraction : 0
        property real specular: Theme.reducedTransparency ? root.specular * 0.35 : root.specular
        property real interaction: root.touchAmount
        property real outlineWidth: root.focused ? 2 : 1
        property real contrastLimit: root.contrastLimit
        property real contrastDirection: root.contrastDirection
        property real dark: root._visualPalette.darkMode ? 1 : 0
        Behavior on interaction {
            enabled: !Theme.reducedMotion
            NumberAnimation { duration: Theme.motionFast; easing.type: Easing.OutCubic }
        }
    }

    Rectangle {
        anchors.fill: parent
        visible: !root.shaderAllowed || lens.status === ShaderEffect.Error
        radius: root.opticalRadius
        color: visible ? root.fallbackColor() : "transparent"
        border.width: root.focused ? 2 : 1
        border.color: root.materialOutline
    }

    HoverHandler { id: hover; enabled: root.reactive && !Theme.reducedMotion; blocking: false }
}
