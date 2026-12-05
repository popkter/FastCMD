import QtQuick
import QtQuick.Controls
import QtQuick.Window
import "../theme"

Item {
    id: root
    readonly property var _visualPalette: Theme.paletteFor(this)
    property string text: ""
    property bool hovered: false
    property bool available: true
    property Item activationSource: null
    property int maximumWidth: 360
    property int expansionDirection: Qt.Vertical
    property color textColor: _visualPalette.textPrimary
    property alias background: surface.data
    property alias foreground: controlContent.data
    readonly property bool sideways: expansionDirection === Qt.Horizontal
    readonly property bool opened: reveal === 1
    readonly property bool canShow: hovered && available && visible && enabled
        && text.length > 0 && !dismissed
    property bool dismissed: false
    property real reveal: 0

    anchors.fill: parent

    readonly property Item hostLayer: Overlay.overlay || (root.Window.window ? root.Window.window.contentItem : null)
    readonly property real edgeMargin: 8
    readonly property real gap: 6
    readonly property rect controlBounds: {
        if (!hostLayer || reveal === 0)
            return Qt.rect(0, 0, width, height)
        // Track ancestor geometry and scale as well as the control itself.
        let item = root
        while (item && item !== hostLayer) {
            item.x
            item.y
            item.width
            item.height
            item.scale
            item.rotation
            item = item.parent
        }
        return root.mapToItem(hostLayer, 0, 0, root.width, root.height)
    }

    onHoveredChanged: if (!hovered) dismissed = false
    onCanShowChanged: {
        if (canShow)
            showDelay.restart()
        else
            collapse(false)
    }
    onVisibleChanged: if (!visible) collapse(true)

    function collapse(immediate) {
        showDelay.stop()
        motion.stop()
        if (immediate)
            reveal = 0
        else if (reveal > 0) {
            motion.to = 0
            motion.restart()
        }
    }

    function dismiss() {
        if (hovered)
            dismissed = true
        collapse(true)
    }

    Timer {
        id: showDelay
        interval: Theme.tooltipDelay
        onTriggered: {
            motion.to = 1
            motion.restart()
        }
    }

    NumberAnimation {
        id: motion
        target: root
        property: "reveal"
        duration: Theme.tooltipMotionDuration
        easing.type: Easing.OutCubic
    }

    TapHandler {
        enabled: !root.activationSource && root.hovered && root.available
        gesturePolicy: TapHandler.DragThreshold
        onTapped: root.dismiss()
    }

    Connections {
        target: root.activationSource
        function onClicked() { root.dismiss() }
    }

    Item {
        id: surface
        objectName: "hoverTipSurface"
        anchors.fill: parent

        Rectangle {
            anchors.fill: parent
            visible: surface.children.length === 1 && root.hovered && root.available && root.enabled
            radius: Theme.radiusSmall
            color: _visualPalette.surfaceContainer
        }
    }

    Item {
        id: controlContent
        objectName: "hoverTipControlContent"
        anchors.fill: parent
    }

    Rectangle {
        id: bubble
        objectName: "hoverTipReveal"
        parent: root.hostLayer
        z: 2000
        visible: root.reveal > 0 && root.visible && !!root.hostLayer
        opacity: root.reveal
        width: Math.max(0, Math.min(root.maximumWidth, label.implicitWidth + 2 * Theme.space12,
            parent ? parent.width - 2 * root.edgeMargin : 0))
        height: Math.max(0, Math.min(label.implicitHeight + 2 * Theme.space8,
            parent ? parent.height - 2 * root.edgeMargin : 0))
        radius: Theme.radiusSmall
        color: _visualPalette.glassMode ? Qt.alpha(_visualPalette.popupSurface, 0.96) : _visualPalette.popupSurface
        border.width: Theme.borderWidthThin
        border.color: _visualPalette.outlineVariant
        clip: true

        readonly property real spaceLeft: root.controlBounds.x - root.edgeMargin - root.gap
        readonly property real spaceRight: parent ? parent.width - root.edgeMargin - root.gap
            - root.controlBounds.x - root.controlBounds.width : 0
        readonly property real spaceAbove: root.controlBounds.y - root.edgeMargin - root.gap
        readonly property real spaceBelow: parent ? parent.height - root.edgeMargin - root.gap
            - root.controlBounds.y - root.controlBounds.height : 0
        readonly property bool opensForward: root.sideways
            ? spaceRight >= width || spaceRight >= spaceLeft
            : spaceAbove < height && spaceBelow > spaceAbove
        readonly property real desiredX: root.sideways
            ? (opensForward ? root.controlBounds.x + root.controlBounds.width + root.gap
                            : root.controlBounds.x - width - root.gap)
            : root.controlBounds.x + (root.controlBounds.width - width) / 2
        readonly property real desiredY: root.sideways
            ? root.controlBounds.y + (root.controlBounds.height - height) / 2
            : (opensForward ? root.controlBounds.y + root.controlBounds.height + root.gap
                            : root.controlBounds.y - height - root.gap)
        x: parent ? Math.max(root.edgeMargin, Math.min(desiredX, parent.width - width - root.edgeMargin)) : 0
        y: parent ? Math.max(root.edgeMargin, Math.min(desiredY, parent.height - height - root.edgeMargin)) : 0

        Text {
            id: label
            anchors.fill: parent
            anchors.leftMargin: Theme.space12
            anchors.rightMargin: Theme.space12
            anchors.topMargin: Theme.space8
            anchors.bottomMargin: Theme.space8
            text: root.text
            color: root.textColor
            font.pixelSize: Theme.fontCaption
            font.weight: Font.Medium
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            wrapMode: Text.Wrap
            elide: Text.ElideRight
        }
    }
}
