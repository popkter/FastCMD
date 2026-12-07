pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import QtQuick.Controls
import "../theme"

Column {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root
    required property var parameters
    required property var controller
    required property var parameterValues
    property bool compactLayout: false
    property bool decadeCardLayout: false
    property bool cardTypography: decadeCardLayout
    property bool inlineLabels: true
    property bool submitOnEnter: false
    property var missingParameterIds: []
    property bool savingDefault: false
    property var displayedParameters: []
    onParametersChanged: if (!savingDefault) displayedParameters = parameters
    Component.onCompleted: displayedParameters = parameters
    property int valueRevision: 0
    readonly property real firstItemHeight: {
        const _deps = displayedParameters
        return parameterRepeater.count > 0 && parameterRepeater.itemAt(0)
            ? parameterRepeater.itemAt(0).height : 0
    }
    readonly property bool hasDirtyParameters: dirtyParameterCount > 0
    onParameterValuesChanged: ++valueRevision
    readonly property int dirtyParameterCount: {
        const revision = valueRevision
        return parameters.filter(param => {
            const value = parameterValues[param.id] === undefined ? param.default : parameterValues[param.id]
            return normalizedValue(param, value) !== normalizedValue(param, param.default)
        }).length
    }
    function normalizedValue(param, value) {
        return param.kind === "boolean" ? value === true || String(value).toLowerCase() === "true" : String(value ?? "")
    }
    function resetToDefaults() {
        if (typeof controller.resetParameterValues === "function"
                && controller.resetParameterValues() === false) return
        for (const param of parameters)
            parameterValues[param.id] = param.default
        for (let i = 0; i < parameterRepeater.count; ++i)
            parameterRepeater.itemAt(i).syncDefault()
        ++valueRevision
        for (const param of parameters)
            parameterEdited(param.id)
        parametersReset()
    }
    signal parametersReset()
    signal submitRequested()
    signal parameterEdited(string parameterId)
    signal defaultSaved(string parameterId, bool ok)

    function focusParameter(parameterId) {
        for (let i = 0; i < parameterRepeater.count; ++i) {
            const delegate = parameterRepeater.itemAt(i)
            if (delegate && delegate.modelData.id === parameterId) {
                delegate.focusInput()
                return delegate
            }
        }
        return null
    }

    spacing: inlineLabels ? Theme.space8 : 13
    Repeater {
        id: parameterRepeater
        model: root.displayedParameters
        delegate: Column {
            id: parameterItem
            required property var modelData
            width: root.width
            spacing: 6
            function syncDefault() { parameterInput.syncControl(modelData.default) }
            function focusInput() {
                if (parameterInput.item)
                    parameterInput.item.forceActiveFocus()
            }

            Row {
                visible: !root.inlineLabels
                width: parent.width
                spacing: 6
                Rectangle {
                    objectName: root.inlineLabels ? "" : "parameterDirtyDot_" + parameterItem.modelData.id
                    visible: parameterRow.isDirty
                    anchors.verticalCenter: parent.verticalCenter
                    width: 6; height: 6; radius: 3
                    color: _visualPalette.primary
                }
                Text {
                    text: parameterItem.modelData.label + (parameterItem.modelData.required ? " *" : "")
                    color: parameterRow.isMissing ? _visualPalette.errorColor : _visualPalette.textPrimary
                    font.pixelSize: Theme.fontLabel
                }
            }
            Rectangle {
                id: parameterRow
                objectName: "customParameterRow_" + parameterItem.modelData.id
                width: parent.width
                height: parameterItem.modelData.kind === "multiline" ? (root.inlineLabels ? 88 : 108)
                    : parameterItem.modelData.kind === "radio" && parameterInput.item
                    ? Math.max(root.inlineLabels ? Theme.inputHeight : 54, parameterInput.item.implicitHeight + 2)
                    : (root.inlineLabels ? Theme.inputHeight : 54)
                radius: Theme.radiusSmall
                color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainerLow
                GlassSurface { anchors.fill: parent; cornerRadius: parent.radius; z: -0.5 }
                readonly property bool inputFocused: parameterInput.item
                    ? parameterInput.item.activeFocus : false
                readonly property bool isDirty: parameterInput.dirty
                readonly property bool isMissing: root.missingParameterIds.indexOf(parameterItem.modelData.id) >= 0
                border.color: isMissing ? _visualPalette.errorColor
                    : inputFocused ? _visualPalette.primary : _visualPalette.inputBorder
                border.width: isMissing || inputFocused ? 2 : 1

                Item {
                    id: parameterLabelCell
                    visible: root.inlineLabels
                    objectName: "customParameterLabelCell_" + parameterItem.modelData.id
                    x: 1
                    y: 1
                    width: root.decadeCardLayout ? Math.max(0, (parameterRow.width - 2) * 0.30)
                        : root.compactLayout && parameterRow.width < 360 ? Math.max(78, Math.min(108, (parameterRow.width - 2) * 0.30))
                        : Math.max(108, Math.min(136, (parameterRow.width - 2) * (root.compactLayout ? 0.34 : 0.24)))
                    height: parameterInput.height
                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: 1
                        radius: Theme.radiusTiny
                        visible: !root.decadeCardLayout
                        color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainer
                    }
                    MouseArea {
                        id: labelPointer
                        anchors.fill: parent
                        onClicked: if (parameterInput.item)
                            parameterInput.item.forceActiveFocus()
                    }
                    readonly property real labelMargin: parameterRow.isDirty ? Theme.space12 + 10 : Theme.space12
                    Rectangle {
                        objectName: root.inlineLabels ? "parameterDirtyDot_" + parameterItem.modelData.id : ""
                        visible: parameterRow.isDirty
                        x: Theme.space12
                        anchors.verticalCenter: parent.verticalCenter
                        width: 6; height: 6; radius: 3
                        color: _visualPalette.primary
                    }
                    HoverTips {
                        anchors.fill: undefined
                        anchors.left: parent.left
                        anchors.leftMargin: parameterLabelCell.labelMargin
                        width: Math.max(0, Math.min(parameterLabelText.implicitWidth,
                            parent.width - parameterLabelCell.labelMargin - Theme.space8 - (requiredLabel.visible ? requiredLabel.width + Theme.space4 : 0)))
                        anchors.verticalCenter: parent.verticalCenter
                        height: parameterLabelText.implicitHeight
                        expansionDirection: Qt.Horizontal
                        hovered: labelHover.hovered
                        activationSource: labelPointer
                        available: parameterLabelText.truncated
                        text: parameterLabelText.text
                        HoverHandler { id: labelHover }
                        foreground: Text {
                            id: parameterLabelText
                            objectName: "customParameterLabel_" + parameterItem.modelData.id
                            anchors.fill: parent
                            text: parameterItem.modelData.label
                            color: _visualPalette.textPrimary
                            font.pixelSize: root.cardTypography ? LauncherStyle.decadeCardTextSize : Theme.fontCaption
                            font.weight: _visualPalette.glassMode && root.cardTypography ? Font.Bold : Font.DemiBold
                            elide: Text.ElideRight
                        }
                    }
                    Rectangle {
                        id: requiredLabel
                        x: parameterLabelCell.labelMargin + Math.min(parameterLabelText.implicitWidth,
                            Math.max(0, parent.width - parameterLabelCell.labelMargin - Theme.space8 - width - Theme.space4)) + Theme.space4
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !!parameterItem.modelData.required && !root.decadeCardLayout
                        width: requiredText.implicitWidth + 8
                        height: requiredText.implicitHeight + 4
                        radius: height / 2
                        color: _visualPalette.errorContainer
                        Text {
                            id: requiredText
                            anchors.centerIn: parent
                            text: root.compactLayout && !root.decadeCardLayout && parameterRow.width < 340 ? "*" : "必填"
                            color: _visualPalette.errorColor
                            font.pixelSize: Theme.fontSmall
                        }
                    }
                }

                Rectangle {
                    visible: root.inlineLabels
                    x: parameterInput.x
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.margins: Theme.space8
                    width: 1
                    color: _visualPalette.outlineVariant
                }

                Rectangle {
                    visible: root.inlineLabels && !root.decadeCardLayout
                    x: parameterInput.x + 1
                    y: 2
                    width: Math.max(0, parameterInput.width - 3)
                    height: Math.max(0, parameterInput.height - 2)
                    radius: Theme.radiusTiny
                    color: _visualPalette.glassMode ? "transparent" : _visualPalette.surface
                }
                ParameterField {
                    id: parameterInput
                    objectName: "customParameterInput_" + parameterItem.modelData.id
                    x: root.inlineLabels ? parameterLabelCell.x + parameterLabelCell.width : 1
                    y: 1
                    width: parameterRow.width - x - 1
                    height: parameterRow.height - 2
                    parameter: parameterItem.modelData
                    controller: root.controller
                    parameterValues: root.parameterValues
                    framed: !root.inlineLabels
                    submitOnEnter: root.submitOnEnter
                    decadeCardLayout: root.decadeCardLayout
                    onSubmitRequested: root.submitRequested()
                    onValueEdited: parameterId => {
                        root.parameterValues[parameterId] = parameterInput.parameterValues[parameterId]
                        ++root.valueRevision
                        root.parameterEdited(parameterId)
                    }
                    onValueReset: parameterId => {
                        ++root.valueRevision
                        root.parameterEdited(parameterId)
                    }
                    onDefaultSaveStarted: root.savingDefault = true
                    onDefaultSaved: (parameterId, ok) => {
                        // The controller can refresh the model synchronously during a save.
                        // Deliver feedback before replacing the delegate that initiated it.
                        root.defaultSaved(parameterId, ok)
                        root.savingDefault = false
                        root.displayedParameters = root.parameters
                    }
                }

            }

            Text {
                objectName: "customParameterMissingHint_" + parameterItem.modelData.id
                x: parameterInput.x + parameterInput.contentLeftPadding
                width: Math.max(0, parameterInput.width - parameterInput.contentLeftPadding)
                visible: parameterRow.isMissing
                text: "请填写此必填项"
                color: _visualPalette.errorColor
                font.pixelSize: Theme.fontSmall
                wrapMode: Text.Wrap
            }

            Text {
                x: parameterInput.x + parameterInput.contentLeftPadding
                width: Math.max(0, parameterInput.width - parameterInput.contentLeftPadding)
                visible: parameterItem.modelData.kind !== "boolean" && text.length > 0
                text: root.submitOnEnter && parameterItem.modelData.kind === "multiline"
                    ? "Enter 运行，Shift+Enter 换行"
                    : parameterItem.modelData.label.indexOf("VIN") >= 0
                    ? "17 位车辆识别码，写入后将自动读取并验证。"
                    : ""
                color: _visualPalette.textSecondary
                font.pixelSize: Theme.fontSmall
                elide: Text.ElideRight
            }

        }
    }

}
