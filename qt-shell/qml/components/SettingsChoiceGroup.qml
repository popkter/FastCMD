pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "../theme"

Item {
    id: group
    required property var options
    required property string currentValue
    required property string optionNamePrefix
    required property string accessibleSuffix
    property int columns: options.length
    signal choiceSelected(string value)

    readonly property var _visualPalette: Theme.paletteFor(group)
    readonly property Item _selectedOption: optionLayout.children.find(child => child.chosen === true) ?? null
    property bool _pointerSelecting: false

    Layout.fillWidth: true
    Layout.minimumWidth: 0
    implicitHeight: optionLayout.implicitHeight

    function covers(option) {
        if (!selectionBackground.visible)
            return option.chosen
        const centerX = option.x + option.width / 2
        const centerY = option.y + option.height / 2
        return centerX >= selectionBackground.x && centerX < selectionBackground.x + selectionBackground.width
            && centerY >= selectionBackground.y && centerY < selectionBackground.y + selectionBackground.height
    }

    component SlideAnimation: NumberAnimation {
        duration: Theme.motionStandard
        easing.type: Easing.BezierSpline
        easing.bezierCurve: Theme.motionEaseInOut
    }

    Rectangle {
        id: selectionBackground
        objectName: "settingsChoiceBackground"
        visible: group._selectedOption !== null
        width: group._selectedOption?.width ?? 0
        height: group._selectedOption?.height ?? 0
        x: group._selectedOption?.x ?? 0
        y: group._selectedOption?.y ?? 0
        radius: Theme.radiusSmall
        color: group._visualPalette.glassMode ? "transparent" : glass.tintColor
        border.width: group._visualPalette.glassMode ? 0 : 1
        border.color: group.enabled ? group._visualPalette.primary : group._visualPalette.outline

        GlassSurface {
            id: glass
            anchors.fill: parent
            cornerRadius: selectionBackground.radius
            tintColor: group.enabled ? group._visualPalette.primaryContainer : group._visualPalette.surfaceContainerHigh
            contentColor: group.enabled ? group._visualPalette.primaryText : group._visualPalette.textSecondary
            variant: "tinted"
            interactive: true
            elevated: group.enabled
            hovered: group._selectedOption?.hovered ?? false
            pressed: group._selectedOption?.pressed ?? false
        }

        Behavior on x {
            enabled: group._pointerSelecting && !Theme.reducedMotion
            SlideAnimation {}
        }
        Behavior on y {
            enabled: group._pointerSelecting && !Theme.reducedMotion
            SlideAnimation {}
        }
    }

    GridLayout {
        id: optionLayout
        anchors.fill: parent
        z: 1
        columns: Math.max(1, group.columns)
        columnSpacing: Theme.space8
        rowSpacing: Theme.space8

        Repeater {
            model: group.options
            delegate: PrimaryButton {
                id: option
                required property var modelData
                readonly property bool chosen: group.currentValue === modelData.value
                objectName: group.optionNamePrefix + modelData.value
                Layout.fillWidth: true
                Layout.preferredWidth: 0
                Layout.minimumWidth: 0
                implicitHeight: 32
                text: modelData.label
                iconName: modelData.icon
                glyphSize: 18
                contentSpacing: Theme.space4
                labelFontSize: Theme.fontSupporting
                labelFontWeight: Font.Normal
                radius: Theme.radiusSmall
                tonal: true
                border.width: 0
                color: enabled && !chosen && hovered ? group._visualPalette.navigationHover : "transparent"
                foregroundColor: !enabled ? group._visualPalette.textSecondary
                    : group.covers(option) ? group._visualPalette.primaryText : group._visualPalette.textPrimary
                Accessible.name: text + group.accessibleSuffix
                onClicked: {
                    group._pointerSelecting = true
                    try {
                        group.choiceSelected(modelData.value)
                    } finally {
                        group._pointerSelecting = false
                    }
                }
            }
        }
    }
}
