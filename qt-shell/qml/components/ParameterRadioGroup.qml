import QtQuick
import QtQuick.Window
import QtQuick.Controls
import "../theme"

Item {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root
    property var options: []
    property string currentValue: ""
    property real leftPadding: Theme.space8
    property real rightPadding: Theme.space4
    property real topPadding: Theme.space8
    property real bottomPadding: Theme.space8
    signal valueChanged(string value)
    implicitHeight: choices.implicitHeight + root.topPadding + root.bottomPadding

    // Metrics mirror the delegate font (checked options render at Font.Medium,
    // so measuring with Medium guarantees the uniform column never clips).
    FontMetrics {
        id: optionMetrics
        font.pixelSize: Theme.fontSupporting
        font.weight: Font.Medium
    }

    function naturalPillWidth(label) {
        return Math.ceil(optionMetrics.advanceWidth(label))
            + 16 /*indicator*/
            + 7 /*indicator-to-label gap*/
            + 16 /*left + right pill padding 8 + 8*/
            + 2 /*safety*/
    }

    readonly property real availableWidth: choices.width
    readonly property real uniformColumnWidth: {
        let maxW = 0
        const opts = root.options || []
        for (let i = 0; i < opts.length; ++i) {
            const label = typeof opts[i] === "object"
                ? String(opts[i].label !== undefined ? opts[i].label : opts[i].value)
                : String(opts[i])
            maxW = Math.max(maxW, naturalPillWidth(label))
        }
        maxW = Math.min(maxW, root.availableWidth)
        const cols = root.availableWidth > 0 && maxW > 0
            ? Math.max(1, Math.floor((root.availableWidth + choices.spacing) / (maxW + choices.spacing)))
            : 1
        // Two or more aligned columns: pin every wrapped row to the same grid.
        // A single overly long option: let each pill keep its natural width.
        return cols >= 2 ? maxW : 0
    }

    ButtonGroup { id: group }
    Flow {
        id: choices
        objectName: "parameterRadioChoices"
        x: root.leftPadding
        y: root.topPadding
        width: Math.max(0, root.width - root.leftPadding - root.rightPadding)
        spacing: 8
        Repeater {
            model: root.options
            delegate: RadioButton {
                id: control
                required property var modelData
                readonly property string optionValue: String(
                    typeof modelData === "object" ? modelData.value : modelData)
                objectName: "parameterRadioOption_" + optionValue
                text: typeof modelData === "object" ? modelData.label : String(modelData)
                width: root.uniformColumnWidth > 0
                    ? Math.min(root.uniformColumnWidth, choices.width)
                    : Math.min(implicitWidth, choices.width)
                implicitHeight: Math.max(28, contentItem.implicitHeight + topPadding + bottomPadding)
                leftPadding: 8
                rightPadding: 8
                topPadding: 4
                bottomPadding: 4
                spacing: 7
                hoverEnabled: true
                ButtonGroup.group: group
                checked: optionValue === root.currentValue
                font.pixelSize: Theme.fontSupporting
                font.weight: control.checked ? Font.Medium : Font.Normal
                background: Rectangle {
                    radius: Theme.radiusSmall
                    color: control.checked
                        ? (_visualPalette.glassMode ? "transparent"
                            : Qt.alpha(_visualPalette.primaryContainer, _visualPalette.darkMode ? 0.65 : 0.78))
                        : (control.hovered ? _visualPalette.surfaceContainerHigh : "transparent")
                    border.width: control.checked && !_visualPalette.glassMode ? 1 : 0
                    border.color: Qt.alpha(_visualPalette.primary, 0.35)
                    GlassSurface {
                        anchors.fill: parent
                        cornerRadius: parent.radius
                        visible: _visualPalette.glassMode && (control.checked || control.hovered)
                        tintColor: control.checked ? _visualPalette.primaryContainer : _visualPalette.surfaceContainerHigh
                        z: -0.5
                    }
                }
                indicator: Rectangle {
                    x: control.leftPadding
                    y: Math.round((control.height - height) / 2)
                    width: 16
                    height: 16
                    radius: 8
                    color: _visualPalette.glassMode ? "transparent" : _visualPalette.inputDefault
                    border.color: control.checked || control.activeFocus ? _visualPalette.primary : _visualPalette.outline
                    border.width: _visualPalette.glassMode ? 0 : (control.checked ? 2 : 1.5)
                    GlassSurface {
                        anchors.fill: parent; cornerRadius: parent.radius
                        tintColor: _visualPalette.inputDefault; pressed: control.down
                        variant: "well"; interactive: true; focused: control.activeFocus
                    }
                    Rectangle {
                        anchors.centerIn: parent
                        width: 8; height: 8; radius: 4
                        color: _visualPalette.primary
                        visible: control.checked
                        GlassSurface {
                            anchors.fill: parent; cornerRadius: parent.radius
                            tintColor: _visualPalette.primary; variant: "tinted"
                        }
                    }
                }
                contentItem: Text {
                    text: control.text
                    font: control.font
                    leftPadding: control.indicator.width + control.spacing
                    color: control.checked ? _visualPalette.primaryText : _visualPalette.textPrimary
                    verticalAlignment: Text.AlignVCenter
                    elide: Text.ElideRight
                    wrapMode: root.uniformColumnWidth === 0 ? Text.Wrap : Text.NoWrap
                }
                onToggled: if (checked) {
                    root.currentValue = optionValue
                    root.valueChanged(optionValue)
                }
            }
        }
    }
    Component.onCompleted: valueChanged(currentValue)
}
