pragma ComponentBehavior: Bound
import QtQuick

// Cover only the four outside corners, keeping scrolling content and input
// untouched, without adding a full-page rendering layer.
Item {
    id: root
    required property real cornerRadius
    required property color outsideColor
    clip: true

    Repeater {
        model: 4
        delegate: Canvas {
            required property int index
            readonly property real size: Math.min(root.cornerRadius, root.width / 2, root.height / 2)
            readonly property color fillColor: root.outsideColor
            // Overdraw into the clip by one logical pixel. At fractional DPI
            // the clip can round outwards while a canvas edge rounds inwards.
            width: size + 1
            height: size + 1
            x: index === 1 || index === 2 ? root.width - size : -1
            y: index >= 2 ? root.height - size : -1
            rotation: index * 90
            antialiasing: true
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            onFillColorChanged: requestPaint()
            onPaint: {
                const ctx = getContext("2d");
                ctx.clearRect(0, 0, width, height);
                if (size <= 0)
                    return;
                ctx.fillStyle = fillColor;
                ctx.beginPath();
                ctx.moveTo(0, 0);
                ctx.lineTo(width, 0);
                ctx.arc(width, height, size, -Math.PI / 2, -Math.PI, true);
                ctx.lineTo(0, height);
                ctx.closePath();
                ctx.fill();
            }
        }
    }
}
