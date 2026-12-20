import QtQuick
import QtQuick.Window
import QtQuick.Layouts
import "../theme"

Item {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root
    clip: !compact
    required property string label
    required property string iconName
    property string shortcutText: ""
    property string shortcutBadgeText: ""
    property bool showShortcutBadge: false
    readonly property bool shortcutBadgeShown: compact && showShortcutBadge && shortcutBadgeText.length > 0
    property bool selected: false
    property bool compact: false
    property bool dense: false
    property bool sharedSelectionBackground: false
    property bool selectedForeground: selected
    readonly property bool _drawSelectedBackground: selected && !sharedSelectionBackground
    readonly property bool hovered: mouseArea.containsMouse
    readonly property bool pressed: mouseArea.pressed
    readonly property int selectionInset: compact ? Theme.navigationItemInset : 0
    readonly property real selectionRadius: compact ? Theme.radiusSmall : Theme.radiusMedium
    readonly property real selectionScale: pressFeedback.scale
    readonly property bool selectionInHoverTip: navTip.inOverlay
    readonly property color glassSelectionTint: Qt.darker(_visualPalette.navigationSelected, _visualPalette.darkMode ? 1 : 1.4)
    readonly property bool labelExpanded: compact && navTip.opened
    // Progress of the in-place icon -> keycap vector morph (1 while shown),
    // falling back to the binary badge state for icons without a morph spec.
    readonly property real shortcutMorphProgress: morphIcon.visible
        ? morphIcon.progress : (shortcutBadgeShown ? 1 : 0)
    signal clicked()

    Accessible.role: Accessible.Button
    Accessible.name: label
    Accessible.description: shortcutText
    Accessible.selected: selected
    Accessible.onPressAction: root.clicked()

    implicitHeight: compact ? Theme.navigationItemHeight : (dense ? Theme.controlHeightLarge : 52)

    PressFeedback {
        id: pressFeedback
        pressed: mouseArea.pressed
    }

    HoverTips {
        id: navTip
        objectName: "navItemHoverTip"
        anchors.fill: parent
        anchors.margins: root.selectionInset
        hovered: root.hovered
        // The pill stays a pointer-hover affordance; holding Ctrl reveals the
        // in-place keycap badge inside the rail instead of expanding this tip.
        available: root.compact
        activationSource: mouseArea
        controlScale: pressFeedback.scale
        cornerRadius: root.selectionRadius
        text: root.label + (root.shortcutText.length > 0 ? " (" + root.shortcutText + ")" : "")
        pillColor: root.selected ? (_visualPalette.glassMode
            ? root.glassSelectionTint
            : _visualPalette.navigationSelected) : "transparent"
        textColor: root.selected ? _visualPalette.navigationActiveIcon : _visualPalette.textPrimary

        background: Rectangle {
            id: iconBackground
            objectName: "navItemBackground"
            anchors.fill: parent
            radius: root.selectionRadius
            color: _visualPalette.glassMode ? "transparent"
                : root._drawSelectedBackground ? _visualPalette.navigationSelected
                : !root.selected && root.hovered ? _visualPalette.navigationHover : "transparent"

            GlassSurface {
                anchors.fill: parent
                cornerRadius: parent.radius
                visible: _visualPalette.glassMode && (root._drawSelectedBackground || (!root.selected && root.hovered))
                variant: root._drawSelectedBackground ? "tinted" : "clear"
                tintColor: root._drawSelectedBackground ? root.glassSelectionTint : _visualPalette.navigationHover
                elevated: root._drawSelectedBackground
                interactive: true
                hovered: root.hovered
                pressed: root.pressed
            }
        }

        foreground: RowLayout {
            anchors.fill: parent
            anchors.leftMargin: root.compact ? 0 : Theme.space16
            anchors.rightMargin: root.compact ? 0 : Theme.space12
            spacing: root.compact ? 0 : Theme.space12

            Item { visible: root.compact; Layout.fillWidth: true }
            // Fixed-size icon slot: revealing the keycap morphs in place and
            // never shifts the surrounding layout.
            Item {
                Layout.preferredWidth: root.compact ? _visualPalette.navigationIconSize : 24
                Layout.preferredHeight: root.compact ? _visualPalette.navigationIconSize : 32
                Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
                // Primary element for supported compact icons: a vector morph
                // between the glyph and its Ctrl+digit keycap.
                NavIconMorph {
                    id: morphIcon
                    objectName: "navItemShortcutMorph"
                    anchors.centerIn: parent
                    width: root.compact ? _visualPalette.navigationIconSize : 21
                    height: width
                    iconName: root.iconName
                    shortcutKey: root.shortcutBadgeText
                    morphed: root.shortcutBadgeShown
                    visible: root.compact && supported
                    color: root.selectedForeground ? _visualPalette.navigationActiveIcon
                        : (root.shortcutBadgeShown ? _visualPalette.textPrimary : _visualPalette.navigationIcon)
                    Behavior on color {
                        enabled: !Theme.reducedMotion
                        ColorAnimation { duration: 280; easing.type: Easing.InOutCubic }
                    }
                }
                MaterialIcon {
                    anchors.centerIn: parent
                    visible: !morphIcon.visible
                    icon: root.iconName
                    iconSize: root.compact ? _visualPalette.navigationIconSize : 21
                    renderType: Text.QtRendering
                    color: root.selectedForeground ? (_visualPalette.navigationActiveIcon)
                                         : (_visualPalette.navigationIcon)
                    opacity: root.shortcutBadgeShown ? 0 : 1
                    scale: root.shortcutBadgeShown ? 0.82 : 1
                    Behavior on opacity {
                        enabled: !Theme.reducedMotion
                        NumberAnimation { duration: Theme.motionFast; easing.type: Easing.OutCubic }
                    }
                    Behavior on scale {
                        enabled: !Theme.reducedMotion
                        NumberAnimation { duration: Theme.motionFast; easing.type: Easing.OutCubic }
                    }
                }
                // Fallback keycap for icons without a morph spec.
                Rectangle {
                    objectName: "navItemShortcutBadge"
                    anchors.centerIn: parent
                    visible: !morphIcon.visible && opacity > 0
                    width: 20
                    height: 20
                    radius: Theme.radiusTiny
                    // Inverted keycap on the selected tint; tonal keycap with a
                    // primary border everywhere else, readable in light, dark
                    // and glass themes alike.
                    color: root.selected ? _visualPalette.surface : _visualPalette.primaryContainer
                    border.width: Theme.borderWidthThin
                    border.color: root.selected
                        ? (root.selectedForeground ? _visualPalette.navigationActiveIcon : _visualPalette.primary)
                        : _visualPalette.primary
                    opacity: root.shortcutBadgeShown ? 1 : 0
                    scale: root.shortcutBadgeShown ? 1 : 0.82
                    Behavior on opacity {
                        enabled: !Theme.reducedMotion
                        NumberAnimation { duration: Theme.motionFast; easing.type: Easing.OutCubic }
                    }
                    Behavior on scale {
                        enabled: !Theme.reducedMotion
                        NumberAnimation { duration: Theme.motionFast; easing.type: Easing.OutCubic }
                    }
                    Text {
                        anchors.centerIn: parent
                        text: root.shortcutBadgeText
                        color: root.selected ? _visualPalette.textPrimary : _visualPalette.primaryText
                        font.pixelSize: Theme.fontSmall
                        font.weight: Font.Bold
                    }
                }
            }
            Text {
                visible: !root.compact
                text: root.label
                color: root.selectedForeground ? (_visualPalette.glassMode ? _visualPalette.navigationActiveIcon : _visualPalette.primary) : _visualPalette.textPrimary
                font.pixelSize: Theme.fontComponentTitle
                font.weight: root.selected ? Font.Bold : Font.Medium
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                elide: Text.ElideRight
            }
            Item { visible: root.compact; Layout.fillWidth: true }
        }
    }

    MouseArea {
        id: mouseArea
        z: 0
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
