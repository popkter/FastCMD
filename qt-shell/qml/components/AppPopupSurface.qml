import QtQuick
import QtQuick.Effects
import QtQuick.Window
import "../theme"

Item {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root

    property color fillColor: _visualPalette.popupSurface
    property color outlineColor: _visualPalette.outlineVariant
    property int cornerRadius: Theme.radiusMedium
    property bool dialogSurface: false
    property bool resizableShadow: false
    property bool compositeOverWindow: false
    // Hosts without an isolated optical texture (e.g. floating cards) need an
    // almost opaque popup so controls below it cannot bleed through.
    property real minimumOpacity: 0.97
    property bool tooltipSurface: false
    readonly property var hostWindow: root.Window.window
    readonly property Item pageBackgroundSource: _visualPalette.glassMode && hostWindow
        && hostWindow.popupBackgroundSource !== undefined ? hostWindow.popupBackgroundSource : null
    property Item backgroundSource: compositeOverWindow ? null
        : pageBackgroundSource || glassLens.windowBackgroundSource
    readonly property bool hasOpticalBackdrop: root.backgroundSource !== null
    readonly property bool usesPageBackground: !!pageBackgroundSource && backgroundSource === pageBackgroundSource
    readonly property real pagePopupOpacity: _visualPalette.darkMode
        ? Theme.glassMaterial.darkPagePopupOpacity || 0.72
        : Theme.glassMaterial.pagePopupOpacity || 0.62
    DesktopBackground {
        id: popupBackdrop
        hostWindow: root.hostWindow
        drawBackground: false
        // Popup.Item shares the main window; only a separate Popup.Window
        // needs another native backdrop, with its own lifetime.
        enabledForWindow: !root.compositeOverWindow && !root.usesPageBackground && root.visible && !!root.hostWindow
            && root.hostWindow.glassBackgroundReady === undefined
    }

    Loader {
        anchors.fill: surface
        active: glassLens.effectsAvailable && (!root.resizableShadow || !_visualPalette.glassMode)
        sourceComponent: root.resizableShadow || _visualPalette.glassMode ? roundedShadow : surfaceShadow
    }
    Component {
        id: roundedShadow
        // Resizing the dialog only updates geometry and shader uniforms.
        RectangularShadow {
            radius: root.cornerRadius
            blur: root.dialogSurface ? 32 : 20
            offset.y: root.dialogSurface ? 18 : 10
            color: root.dialogSurface ? root._visualPalette.dialogShadow : root._visualPalette.popupShadow
        }
    }
    Component {
        id: surfaceShadow
        MultiEffect {
            source: surface
            autoPaddingEnabled: true
            shadowEnabled: true
            shadowColor: root.dialogSurface ? root._visualPalette.dialogShadow : root._visualPalette.popupShadow
            shadowBlur: root.dialogSurface ? 0.9 : 0.65
            shadowVerticalOffset: root.dialogSurface ? 18 : 10
            shadowHorizontalOffset: 0
        }
    }

    GlassSurface {
        id: glassLens
        objectName: "popupGlassLens"
        anchors.fill: parent; cornerRadius: root.cornerRadius
        variant: "prominent"
        elevated: false
        tintColor: root.fillColor
        contentColor: _visualPalette.textSecondary
        strokeColor: root.outlineColor
        overlay: root.compositeOverWindow
        opacityFloor: root.compositeOverWindow ? root.pagePopupOpacity : root.hasOpticalBackdrop
            ? (root.tooltipSurface ? Theme.glassMaterial.pageTooltipOpacity || 0.88
                : root.dialogSurface
                    ? (_visualPalette.darkMode ? Theme.glassMaterial.darkDialogPopupOpacity || 0.78
                        : Theme.glassMaterial.lightDialogPopupOpacity || 0.72)
                    : root.pagePopupOpacity) : root.minimumOpacity
        minimumTintOpacity: root.hasOpticalBackdrop ? opacityFloor
            : _visualPalette.darkMode ? (windowBackdropTinted ? Theme.glassMaterial.surfaceOpacity || 0.16 : 0.55)
                : (windowBackdropTinted ? Theme.glassMaterial.lightSurfaceOpacity || 0.1 : 0.4)
        backgroundBaseColor: root.hasOpticalBackdrop && !_visualPalette.darkMode
            ? Theme.glassMaterial.lightPageBackdropColor || _visualPalette.glassPopupBackdrop : _visualPalette.surface
        tintStrength: root.hasOpticalBackdrop ? opacityFloor
            : _visualPalette.darkMode ? Theme.glassMaterial.darkTintStrength || 0.32
                : Theme.glassMaterial.lightTintStrength || 0.25
        // Frost the page behind the lens so labels on different layers stay distinct.
        blurRadius: root.hasOpticalBackdrop
            ? Math.max(1, root.dialogSurface ? Theme.glassMaterial.dialogBlurRadius || 48
                : Theme.glassMaterial.popupBlurRadius || 36) : -1
        backgroundSource: root.backgroundSource
        systemBackdropActive: root.hostWindow && root.hostWindow.glassBackgroundReady !== undefined
            ? root.hostWindow.glassBackgroundReady : popupBackdrop.ready
    }
    Rectangle {
        id: surface
        anchors.fill: parent
        radius: root.cornerRadius
        color: _visualPalette.glassMode ? "transparent" : root.fillColor
        border.color: _visualPalette.glassMode ? "transparent" : root.outlineColor
        border.width: 1
    }
}
