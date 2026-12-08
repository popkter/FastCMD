import QtQuick
import QtQuick.Window
import "../theme"

// DWM composites the desktop. Controls share a texture of the in-app background.
Item {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root
    required property var hostWindow
    property bool drawBackground: true
    property bool drawWallpaper: false
    property bool enabledForWindow: true
    readonly property Item glassScene: drawBackground ? film : null
    readonly property Item glassTexture: glassScene ? backdropTexture : null
    readonly property var backend: typeof systemBackdropController !== "undefined"
        ? systemBackdropController : null
    readonly property bool showFilm: drawBackground && enabledForWindow && _visualPalette.glassMode
    readonly property bool active: enabledForWindow && _visualPalette.glassMode && !Theme.reducedTransparency
        && !!hostWindow && hostWindow.visible
        && hostWindow.visibility !== Window.Minimized
    property bool ready: false
    property string error: ""
    property bool configured: false

    function synchronize() {
        if (!active) {
            ready = false
            error = ""
            if (backend && configured && hostWindow) backend.configure(hostWindow, false, _visualPalette.darkMode)
            configured = false
            return
        }
        if (!backend) {
            ready = false
            error = active ? "系统背景服务不可用" : ""
            return
        }
        error = backend.configure(hostWindow, true, _visualPalette.darkMode)
        ready = error.length === 0
        configured = ready
    }
    onActiveChanged: {
        synchronize()
        if (active)
            refreshSnapshot()
    }
    Component.onCompleted: synchronize()
    Component.onDestruction: { if (backend && configured) backend.release(hostWindow) }
    Connections {
        target: Theme
        function onDarkModeChanged() { if (root.active) root.synchronize() }
    }

    function refreshSnapshot() {
        if (drawWallpaper && backdropTexture?.sourceItem)
            backdropTexture.scheduleUpdate()
    }

    Rectangle {
        id: film
        anchors.fill: parent
        visible: root.showFilm
        readonly property color desktopTint: Theme.glassPalette.desktopTint || _visualPalette.surface
        color: wallpaper.visible || !root.ready ? _visualPalette.surface
            : Qt.alpha(desktopTint, Math.max(0.72, desktopTint.a))
        onColorChanged: root.refreshSnapshot()
        onWidthChanged: root.refreshSnapshot()
        onHeightChanged: root.refreshSnapshot()

        Rectangle {
            anchors.fill: parent
            visible: !Theme.reducedTransparency && !wallpaper.visible
            gradient: Gradient {
                GradientStop { position: 0; color: Qt.alpha(_visualPalette.primary, _visualPalette.darkMode ? 0.15 : 0.10) }
                GradientStop { position: 0.60; color: "transparent" }
                GradientStop { position: 1; color: Qt.alpha(_visualPalette.tertiary, _visualPalette.darkMode ? 0.06 : 0.09) }
            }
        }
        Rectangle {
            anchors.fill: parent
            visible: !Theme.reducedTransparency && !wallpaper.visible
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0; color: Qt.alpha(_visualPalette.surface, 0.28) }
                GradientStop { position: 1; color: "transparent" }
            }
        }
        Image {
            id: wallpaper
            objectName: "glassWallpaper"
            anchors.fill: parent
            fillMode: Image.PreserveAspectCrop
            clip: true
            asynchronous: true
            source: root.drawWallpaper && root.showFilm && !Theme.reducedTransparency
                ? (_visualPalette.darkMode ? "../../../resources/wallpapers/glass-dark.jpg"
                                          : "../../../resources/wallpapers/glass-light.jpg")
                : ""
            visible: status === Image.Ready
            // Tone down the dark folds for labels drawn directly over the wallpaper.
            opacity: _visualPalette.darkMode ? 0.58 : 0.92
            onStatusChanged: root.refreshSnapshot()
        }
    }
    ShaderEffectSource {
        id: backdropTexture
        visible: false
        sourceItem: root.showFilm && !Theme.reducedTransparency && GraphicsInfo.api !== GraphicsInfo.Software
            ? film : null
        textureSize: Qt.size(Math.max(1, Math.ceil(root.width / 2)), Math.max(1, Math.ceil(root.height / 2)))
        smooth: true
        live: !root.drawWallpaper
        onSourceItemChanged: root.refreshSnapshot()
        onTextureSizeChanged: root.refreshSnapshot()
    }
}
