import QtQuick
import QtQuick.Window
import QtQuick.Controls
import "../theme"

TextField {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: control
    property bool clearButtonEnabled: false
    property real baseRightPadding: Theme.space12
    implicitHeight: Theme.controlHeight
    font.pixelSize: Theme.fontBody
    color: enabled ? _visualPalette.textPrimary : _visualPalette.textSecondary
    placeholderTextColor: _visualPalette.textSecondary
    selectionColor: _visualPalette.glassMode ? _visualPalette.primary : _visualPalette.primaryContainer
    selectedTextColor: _visualPalette.glassMode ? _visualPalette.primaryForeground : _visualPalette.textPrimary
    selectByMouse: true
    leftPadding: Theme.space12
    rightPadding: clearButton.visible ? clearButton.width + 8 : baseRightPadding
    ToolButton {
        id: clearButton
        objectName: control.objectName + "ClearButton"
        anchors.right: parent.right
        anchors.rightMargin: 4
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(28, control.height - 4); height: width
        visible: control.clearButtonEnabled && control.length > 0
        enabled: !control.readOnly
        focusPolicy: Qt.NoFocus
        hoverEnabled: true
        Accessible.name: "清空输入"
        PressFeedback {
            id: pressFeedback
            pressed: clearButton.pressed
        }
        background: Rectangle {
            scale: pressFeedback.scale
            radius: Theme.radiusSmall
            color: !_visualPalette.glassMode && clearButton.hovered ? _visualPalette.primaryContainerHover : "transparent"
            GlassSurface {
                anchors.fill: parent
                cornerRadius: height / 2
                visible: _visualPalette.glassMode && clearButton.hovered
                variant: "clear"
                tintColor: _visualPalette.primaryContainerHover
                interactive: true
                hovered: clearButton.hovered
                pressed: clearButton.pressed
            }
        }
        contentItem: MaterialIcon {
            scale: pressFeedback.scale
            icon: "close"
            iconSize: 16
            color: clearButton.hovered ? _visualPalette.primary : _visualPalette.textSecondary
        }
        HoverHandler { cursorShape: Qt.PointingHandCursor }
        onClicked: {
            control.clear()
            control.forceActiveFocus()
        }
    }
    background: Rectangle {
        radius: Theme.radiusSmall
        color: _visualPalette.glassMode ? "transparent" : control.enabled ? _visualPalette.inputDefault : _visualPalette.inputDisabled
        GlassSurface {
            anchors.fill: parent; cornerRadius: parent.radius; z: -0.5
            variant: "well"
            tintColor: !control.enabled ? _visualPalette.inputDisabled
                : control.activeFocus ? _visualPalette.inputFocused
                : control.hovered ? _visualPalette.inputHover : _visualPalette.inputDefault
            contentColor: control.length > 0 ? control.color : control.placeholderTextColor
            focused: control.activeFocus
            hovered: control.hovered
            interactive: true
        }
        border.color: control.activeFocus ? _visualPalette.primary : _visualPalette.outline
        border.width: _visualPalette.glassMode ? 0 : control.activeFocus ? 2 : 1
    }
}
