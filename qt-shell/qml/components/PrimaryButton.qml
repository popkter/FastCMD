import QtQuick
import QtQuick.Window
import QtQuick.Layouts
import "../theme"

Item {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root
    property alias radius: buttonBackground.radius
    property alias border: buttonBackground.border
    property real backgroundInset: 0
    property color color:
        _visualPalette.glassMode ? Qt.alpha(regularBackground, 0.6) : regularBackground
    property string text: "运行"
    property string iconName: "play_arrow"
    property Component iconComponent: null
    property bool tonal: false
    property string glassVariant: dangerStyle || successStyle || !tonal ? "tinted" : "regular"
    property bool compact: false
    property bool showHoverTips: compact
    readonly property bool labelTruncated: buttonLabel.truncated
    property int tipExpansionDirection: Qt.Horizontal
    property bool successStyle: false
    property bool dangerStyle: false
    property bool iconSpinning: false
    property color foregroundColor: "transparent"
    property real labelFontSize: Theme.fontButton
    property int labelFontWeight: _visualPalette.glassMode ? Font.Bold : Font.DemiBold
    property real glyphSize: Theme.iconMedium
    property real contentSpacing: compact ? 0 : Theme.controlSpacing
    property real horizontalPadding: Theme.space16
    property real disabledOpacity: 1
    property bool contentFillWidth: false
    property real contentHorizontalPadding: 0
    property int labelElide: Text.ElideNone
    property bool captionAction: false
    property bool captionSelected: false
    readonly property bool hovered: mouseArea.containsMouse
    readonly property bool pressed: mouseArea.pressed
    readonly property bool pointerActivating: mouseArea.pointerActivating
    PressFeedback {
        id: pressFeedback
        pressed: root.enabled && root.pressed
    }
    readonly property bool captionHighlight: captionAction && _visualPalette.glassMode
        && enabled && (hovered || pressed || captionSelected)
    readonly property color contentColor: foregroundColor.a > 0 ? foregroundColor
                                          : !enabled ? _visualPalette.textSecondary
                                          : dangerStyle ? (_visualPalette.glassMode && _visualPalette.darkMode ? _visualPalette.surface : _visualPalette.primaryForeground)
                                          : successStyle ? _visualPalette.successForeground
                                          : tonal ? _visualPalette.primaryText : _visualPalette.primaryForeground
    readonly property bool useTipTextColorInOverlay: tip.inOverlay && (
        !root.tonal || root.dangerStyle || root.successStyle
        || (foregroundColor.a > 0
            && ((_visualPalette.darkMode
                 && (0.2126 * foregroundColor.r + 0.7152 * foregroundColor.g + 0.0722 * foregroundColor.b) < 0.4)
                || (!_visualPalette.darkMode
                    && (0.2126 * foregroundColor.r + 0.7152 * foregroundColor.g + 0.0722 * foregroundColor.b) > 0.7))))
    signal clicked()

    implicitHeight: Theme.controlHeight
    implicitWidth: compact ? Theme.controlHeight : Math.max(Theme.controlHeight, buttonLabel.implicitWidth + (iconName.length > 0 || iconComponent !== null ? glyphSize + contentSpacing : 0) + horizontalPadding * 2)
    opacity: enabled ? 1 : disabledOpacity
    radius: Theme.radiusSmall
    readonly property color regularBackground: !enabled ? (_visualPalette.buttonDisabled || _visualPalette.surfaceContainerHigh)
                    : dangerStyle ? (mouseArea.containsMouse ? Qt.darker(_visualPalette.errorColor, 1.08) : _visualPalette.errorColor)
                    : successStyle ? (mouseArea.containsMouse ? Qt.darker(_visualPalette.success, 1.08) : _visualPalette.success)
                    : tonal ? (mouseArea.containsMouse ? _visualPalette.primaryContainerHover : _visualPalette.primaryContainer)
                            : (mouseArea.containsMouse ? _visualPalette.primaryHover : _visualPalette.primary)
    HoverTips {
        id: tip
        objectName: "primaryButtonHoverTip"
        anchors.margins: root.backgroundInset
        expansionDirection: root.tipExpansionDirection
        cornerRadius: root.radius
        textColor: _visualPalette.textPrimary
        hovered: root.hovered
        activationSource: root
        controlScale: pressFeedback.scale
        available: root.showHoverTips && (root.compact || buttonLabel.truncated)
        text: root.text
        background: Rectangle {
            id: buttonBackground
            objectName: "primaryButtonBackground"
            anchors.fill: parent
            color: _visualPalette.glassMode && root.color.a > 0 ? "transparent" : root.color.a === 0 && root.hovered && tip.available && root.enabled
                ? _visualPalette.surfaceContainer : root.color
            border.width: root.pressed ? Theme.borderWidthMedium : Theme.borderWidthThin
            border.color: _visualPalette.glassMode ? (root.activeFocus ? _visualPalette.primary : "transparent")
                : !root.enabled ? _visualPalette.outline
                : root.pressed ? _visualPalette.buttonShadow
                : root.dangerStyle ? _visualPalette.errorColor
                : root.hovered ? _visualPalette.primaryHover : _visualPalette.primary
            GlassSurface {
                anchors.fill: parent; cornerRadius: root.radius
                tintColor: Qt.alpha(root.glassVariant === "tinted" && root.contentColor.r > 0.85
                                    && root.contentColor.g > 0.85 && root.contentColor.b > 0.85
                                    ? Qt.darker(root.color, 1.35) : root.color, 1)
                variant: root.glassVariant
                interactive: true
                elevated: root.enabled && !root.captionAction
                hovered: root.hovered
                pressed: root.pressed
                focused: root.activeFocus
                specularIntensity: root.enabled ? -1 : 0.28
                visible: _visualPalette.glassMode && root.color.a > 0 && !root.captionHighlight
            }

            GlassListHighlight {
                anchors.fill: parent
                cornerRadius: root.radius
                selected: root.captionHighlight
                pressed: root.pressed
            }
        }
        foreground: RowLayout {
            y: (parent.height - height) / 2
            x: root.contentFillWidth ? root.contentHorizontalPadding
                                     : (parent.width - width) / 2
            width: root.contentFillWidth
                   ? Math.max(0, parent.width - root.contentHorizontalPadding * 2)
                   : implicitWidth
            spacing: root.contentSpacing
            MaterialIcon {
                id: buttonIcon
                Layout.alignment: Qt.AlignVCenter
                visible: root.iconName.length > 0 && !root.iconComponent
                icon: root.iconName
                iconSize: root.glyphSize
                color: root.useTipTextColorInOverlay ? tip.textColor : root.contentColor
            }
            Loader {
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredWidth: root.glyphSize
                Layout.preferredHeight: root.glyphSize
                visible: root.iconComponent !== null
                active: visible
                sourceComponent: root.iconComponent
            }
            Text {
                id: buttonLabel
                Layout.alignment: Qt.AlignVCenter
                Layout.fillWidth: root.contentFillWidth
                Layout.minimumWidth: 0
                visible: !root.compact
                text: root.text
                color: root.useTipTextColorInOverlay ? tip.textColor : root.contentColor
                font.pixelSize: root.labelFontSize
                font.weight: root.labelFontWeight
                elide: root.labelElide
            }
        }
    }

    RotationAnimator {
        target: buttonIcon
        from: 0
        to: 360
        duration: Theme.motionSpinner
        loops: Animation.Infinite
        running: root.iconSpinning && buttonIcon.visible
        onRunningChanged: {
            if (!running)
                buttonIcon.rotation = 0
        }
    }

    MouseArea {
        id: mouseArea
        property bool pointerActivating: false
        anchors.fill: parent
        enabled: root.enabled
        hoverEnabled: true
        cursorShape: root.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: {
            pointerActivating = true
            try {
                root.clicked()
            } finally {
                pointerActivating = false
            }
        }
    }
}
