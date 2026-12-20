import QtQuick
import "../theme"
import "nav_icon_morph_data.js" as MorphData

// Vector morph between a Material Symbols glyph and its Ctrl+digit keycap.
// All solids wind CW and all holes wind CCW, so a single nonzero-winding
// ctx.fill() cuts every hole cleanly — no "evenodd" fill rule required.
Item {
    id: root

    property string iconName: ""
    property string shortcutKey: ""
    property bool morphed: false
    property color color: Theme.navigationIcon
    readonly property var spec: MorphData.morphSpec(iconName, shortcutKey)
    readonly property bool supported: spec !== null
    property real progress: morphed ? 1 : 0
    Behavior on progress {
        enabled: !Theme.reducedMotion
        NumberAnimation { duration: 280; easing.type: Easing.InOutCubic }
    }

    function easeInOutCubic(u) {
        return u < 0.5 ? 4 * u * u * u : 1 - Math.pow(-2 * u + 2, 3) / 2
    }
    function easeOutCubic(u) {
        return 1 - Math.pow(1 - u, 3)
    }
    // Lerp two aligned flat point arrays and append the subpath to ctx.
    function traceMorphed(ctx, from, to, t, offsetX, offsetY, scale) {
        for (let i = 0; i < from.length; i += 2) {
            const x = offsetX + (from[i] + (to[i] - from[i]) * t) * scale
            const y = offsetY + (from[i + 1] + (to[i + 1] - from[i + 1]) * t) * scale
            if (i === 0)
                ctx.moveTo(x, y)
            else
                ctx.lineTo(x, y)
        }
        ctx.closePath()
    }
    // Contract a subpath toward a single point as u goes 0 -> 1.
    function traceContracting(ctx, pts, target, u, offsetX, offsetY, scale) {
        for (let i = 0; i < pts.length; i += 2) {
            const x = offsetX + (pts[i] + (target[0] - pts[i]) * u) * scale
            const y = offsetY + (pts[i + 1] + (target[1] - pts[i + 1]) * u) * scale
            if (i === 0)
                ctx.moveTo(x, y)
            else
                ctx.lineTo(x, y)
        }
        ctx.closePath()
    }
    // Bloom a subpath outward from a single point as u goes 0 -> 1.
    function traceBlooming(ctx, pts, origin, u, offsetX, offsetY, scale) {
        for (let i = 0; i < pts.length; i += 2) {
            const x = offsetX + (origin[0] + (pts[i] - origin[0]) * u) * scale
            const y = offsetY + (origin[1] + (pts[i + 1] - origin[1]) * u) * scale
            if (i === 0)
                ctx.moveTo(x, y)
            else
                ctx.lineTo(x, y)
        }
        ctx.closePath()
    }

    Canvas {
        id: canvas
        anchors.fill: parent
        antialiasing: true
        renderStrategy: Canvas.Cooperative

        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onVisibleChanged: requestPaint()
        Connections {
            target: root
            function onProgressChanged() { canvas.requestPaint() }
            function onColorChanged() { canvas.requestPaint() }
            function onSpecChanged() { canvas.requestPaint() }
        }

        onPaint: {
            if (!root.spec || width <= 0 || height <= 0)
                return
            const ctx = getContext("2d")
            ctx.reset()
            ctx.clearRect(0, 0, width, height)
            const t = Math.max(0, Math.min(1, root.progress))
            const scale = Math.min(width, height) / 24
            const offsetX = (width - 24 * scale) / 2
            const offsetY = (height - 24 * scale) / 2
            ctx.fillStyle = root.color

            // Pass 1: the main solid plus its holes in one nonzero fill.
            ctx.beginPath()
            root.traceMorphed(ctx, root.spec.mainFrom, root.spec.mainTo, t, offsetX, offsetY, scale)
            if (t < 0.62 && root.spec.shrinkHoles.length > 0) {
                const shrinkU = root.easeInOutCubic(t / 0.62)
                for (const hole of root.spec.shrinkHoles)
                    root.traceContracting(ctx, hole.pts, hole.to, shrinkU, offsetX, offsetY, scale)
            }
            if (t > 0.34 && root.spec.bloomHoles.length > 0) {
                const bloomU = root.easeOutCubic((t - 0.34) / 0.66)
                for (const hole of root.spec.bloomHoles)
                    root.traceBlooming(ctx, hole.pts, hole.from, bloomU, offsetX, offsetY, scale)
            }
            ctx.fill()

            // Pass 2: auxiliary solids fill separately so they can never
            // invert the main pass while they shrink away.
            if (root.spec.auxSolids.length > 0 && t < 0.68) {
                const auxU = root.easeInOutCubic(t / 0.68)
                ctx.globalAlpha = Math.max(0, 1 - auxU * auxU)
                for (const aux of root.spec.auxSolids) {
                    ctx.beginPath()
                    root.traceContracting(ctx, aux.pts, aux.to, auxU, offsetX, offsetY, scale)
                    ctx.fill()
                }
                ctx.globalAlpha = 1
            }
        }
    }
}
