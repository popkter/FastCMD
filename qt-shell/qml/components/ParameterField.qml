pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import QtQuick.Controls
import "../theme"

Loader {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root
    required property var parameter
    required property var controller
    required property var parameterValues
    readonly property var externalValue: root.parameterValues[root.parameter.id] !== undefined
        ? root.parameterValues[root.parameter.id] : root.parameter.default
    readonly property var savedDefaultValue: root.parameter.default
    readonly property bool dirty: item !== null
        && normalizedValue(item.valueForDefault) !== normalizedValue(savedDefaultValue)
    property bool framed: false
    property bool submitOnEnter: false
    property bool decadeCardLayout: false
    readonly property real contentLeftPadding: 13
    signal submitRequested()
    signal valueEdited(string parameterId)
    signal valueReset(string parameterId)
    signal defaultSaveStarted()
    signal defaultSaved(string parameterId, bool ok)

    function normalizedValue(value) {
        if (parameter.kind === "boolean")
            return value === true || String(value).toLowerCase() === "true"
        return String(value ?? "")
    }

    property bool applyingExternal: false
    onExternalValueChanged: syncControl(externalValue)
    onParameterValuesChanged: if (parameter && parameterValues)
        syncControl(parameterValues[parameter.id] !== undefined
            ? parameterValues[parameter.id] : savedDefaultValue)
    onLoaded: syncControl(externalValue)

    function syncControl(value) {
        if (!item) return
        applyingExternal = true
        if (parameter.kind === "boolean") {
            const expected = normalizedValue(value)
            if (item.checked !== expected) item.checked = expected
        } else if (parameter.kind === "choice") {
            const expected = item.indexForValue(value)
            if (item.currentIndex !== expected) item.currentIndex = expected
        } else if (parameter.kind === "radio") {
            const expected = String(value ?? "")
            if (item.currentValue !== expected) item.currentValue = expected
        } else {
            const expected = String(value ?? "")
            if (item.text !== expected) item.text = expected
        }
        applyingExternal = false
    }

    function storeValue(value, immediate) {
        if (applyingExternal || item === null) return
        const previous = parameterValues[parameter.id] !== undefined
            ? parameterValues[parameter.id] : savedDefaultValue
        const changed = normalizedValue(previous) !== normalizedValue(value)
        parameterValues[parameter.id] = value
        if (changed) {
            valueEdited(parameter.id)
            if (typeof controller.updateParameterValue === "function")
                controller.updateParameterValue(parameter.id, value, !!immediate)
        }
    }

    function resetToDefault() {
        if (typeof controller.resetParameterValue === "function"
                && controller.resetParameterValue(parameter.id) === false) return
        parameterValues[parameter.id] = savedDefaultValue
        syncControl(savedDefaultValue)
        valueReset(parameter.id)
    }

    function defaultSummaryText() {
        if (parameter.kind === "secret") return "恢复默认值"
        if (parameter.kind === "boolean")
            return "恢复默认值：" + (normalizedValue(savedDefaultValue) ? "已启用" : "未启用")
        let summary = String(savedDefaultValue ?? "")
        if (parameter.kind === "choice" || parameter.kind === "radio") {
            for (const option of parameter.options || []) {
                if (typeof option === "object" && String(option.value) === summary) {
                    summary = String(option.label ?? option.value)
                    break
                }
            }
        }
        summary = summary.replace(/[\r\n]+/g, " ")
        if (summary.length > 36) summary = summary.slice(0, 36) + "…"
        return "恢复默认值：" + (summary.length ? summary : "空")
    }

    function saveDefault(value) {
        const values = {}
        values[root.parameter.id] = value
        const parameterId = root.parameter.id
        root.defaultSaveStarted()
        const ok = root.controller.saveParameterDefaults(values)
        root.defaultSaved(parameterId, ok)
    }

    function handleEnter(event, editor) {
        event.accepted = false
        if (!submitOnEnter || editor.inputMethodComposing)
            return
        if ((event.modifiers & ~Qt.KeypadModifier) !== Qt.NoModifier)
            return
        event.accepted = true
        if (!event.isAutoRepeat && !root.controller.running)
            root.submitRequested()
    }
    clip: true
    Rectangle {
        anchors.fill: parent
        z: -1
        visible: root.framed
        radius: Theme.radiusMedium
        color: _visualPalette.glassMode ? "transparent" : _visualPalette.surface
        GlassSurface {
            anchors.fill: parent
            cornerRadius: parent.radius
            variant: "well"
            tintColor: _visualPalette.inputDefault
            contentColor: _visualPalette.textSecondary
            focused: !!root.item && root.item.activeFocus
        }
        border.color: _visualPalette.glassMode ? "transparent"
            : root.item && root.item.activeFocus ? _visualPalette.primary : _visualPalette.outline
    }
    component ParameterResetButton: PrimaryButton {
        objectName: "parameterResetButton"
        visible: root.dirty
        compact: true
        iconName: "undo"
        text: root.defaultSummaryText()
        showHoverTips: !root.decadeCardLayout
        enabled: !root.controller.running
        width: root.decadeCardLayout ? LauncherStyle.decadeCardFieldActionSize : 28
        height: width
        glyphSize: 16
        radius: Theme.radiusSmall
        z: 201
        color: hovered ? _visualPalette.surfaceContainerHigh : "transparent"
        foregroundColor: hovered ? _visualPalette.textPrimary : _visualPalette.textSecondary
        border.width: root.decadeCardLayout ? Theme.borderWidthThin : 0
        border.color: LauncherStyle.decadeCardActionBorder
        onClicked: root.resetToDefault()
    }

    component ParameterDefaultButton: PrimaryButton {
        objectName: "parameterDefaultButton"
        showHoverTips: !root.decadeCardLayout
        enabled: !root.controller.running
        width: root.decadeCardLayout ? LauncherStyle.decadeCardFieldActionSize : 28
        height: width
        compact: true
        text: "设为默认值"
        iconName: "save"
        glyphSize: 16
        tonal: true
        foregroundColor: root.dirty ? _visualPalette.primaryText : _visualPalette.textSecondary
        border.width: root.dirty ? 1 : root.decadeCardLayout ? Theme.borderWidthThin : 0
        border.color: root.dirty ? _visualPalette.primary : LauncherStyle.decadeCardActionBorder
        radius: Theme.radiusSmall
        z: 201
        color: root.dirty ? (hovered ? _visualPalette.primaryContainerHover : _visualPalette.primaryContainer)
            : hovered ? _visualPalette.surfaceContainerHigh : "transparent"
        opacity: root.dirty ? 1.0 : hovered || (root.item && root.item.activeFocus) ? 0.72 : 0.22
    }

    sourceComponent: root.parameter.kind === "choice"
        ? choiceField : root.parameter.kind === "radio"
        ? radioField : root.parameter.kind === "boolean"
        ? booleanField : root.parameter.kind === "multiline"
        ? multilineField : textField

    Component {
        id: textField
        AppTextField {
            id: parameterTextField
            readonly property var valueForDefault: text
            Accessible.name: root.parameter.label
            readonly property bool pathPickerVisible:
                root.parameter.kind === "file"
                || root.parameter.kind === "directory"
            text: ""
            placeholderText: root.parameter.placeholder || ""
            placeholderTextColor: _visualPalette.textSecondary
            selectionColor: _visualPalette.primary
            selectedTextColor: _visualPalette.primaryForeground
            color: _visualPalette.textPrimary
            font.pixelSize: Theme.fontBody
            leftPadding: root.contentLeftPadding
            rightPadding: (root.dirty ? textResetButton.width + 4 : 0) + (root.decadeCardLayout
                ? textDefaultButton.width + (pathPickerVisible ? pathPickerButton.width + 14 : 12)
                : textDefaultButton.width + (pathPickerVisible ? 48 : 14))
            validator: root.parameter.kind === "integer" ? integerValidator
                : root.parameter.kind === "number" ? numberValidator : null
            RegularExpressionValidator {
                id: integerValidator
                regularExpression: /[+-]?[0-9]+/
            }
            RegularExpressionValidator {
                id: numberValidator
                regularExpression: /[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?/
            }
            echoMode: root.parameter.kind === "secret"
                ? TextInput.Password : TextInput.Normal
            background: null
            onTextChanged: root.storeValue(text, false)
            Keys.onReturnPressed: event => root.handleEnter(event, parameterTextField)
            Keys.onEnterPressed: event => root.handleEnter(event, parameterTextField)
            FilePathDropArea {
                target: parameterTextField
                property bool preserveParameterFileDrop: true
            }
            AppTextEditMenu { target: parameterTextField }

            ParameterResetButton {
                id: textResetButton
                anchors.right: textDefaultButton.left
                anchors.rightMargin: 4
                anchors.verticalCenter: parent.verticalCenter
            }
            ParameterDefaultButton {
                id: textDefaultButton
                anchors.right: parent.right
                anchors.rightMargin: parameterTextField.pathPickerVisible ? pathPickerButton.width + 12 : 6
                anchors.verticalCenter: parent.verticalCenter
                onClicked: root.saveDefault(parameterTextField.text)
            }

            PrimaryButton {
                id: pathPickerButton
                showHoverTips: !root.decadeCardLayout
                anchors.right: parent.right
                anchors.rightMargin: 6
                anchors.verticalCenter: parent.verticalCenter
                visible: parameterTextField.pathPickerVisible
                width: root.decadeCardLayout ? LauncherStyle.decadeCardFieldActionSize : 30
                height: width
                compact: true
                text: root.parameter.kind === "directory"
                    ? "选择文件夹" : "选择文件"
                iconName: "folder_open"
                glyphSize: 18
                tonal: true
                foregroundColor: _visualPalette.primaryText
                border.width: root.decadeCardLayout ? Theme.borderWidthThin : 0
                border.color: LauncherStyle.decadeCardActionBorder
                radius: Theme.radiusSmall
                // Above AppTextEditMenu's input-event overlay (z: 200).
                z: 201
                color: hovered
                    ? _visualPalette.primaryContainerHover
                    : _visualPalette.primaryContainer
                onClicked: {
                    const selectedPath = root.parameter.kind === "directory"
                        ? root.controller.chooseParameterDirectory(parameterTextField.text)
                        : root.controller.chooseParameterFile(parameterTextField.text)
                    if (selectedPath.length > 0) {
                        root.syncControl(selectedPath)
                        root.storeValue(selectedPath, true)
                        parameterTextField.forceActiveFocus()
                    }
                }
            }
        }
    }

    Component {
        id: multilineField
        TextArea {
            id: parameterTextArea
            readonly property var valueForDefault: text
            Accessible.name: root.parameter.label
            text: ""
            placeholderText: root.parameter.placeholder || ""
            placeholderTextColor: _visualPalette.textSecondary
            selectionColor: _visualPalette.primary
            selectedTextColor: _visualPalette.primaryForeground
            color: _visualPalette.textPrimary
            font.pixelSize: Theme.fontBody
            leftPadding: root.contentLeftPadding
            rightPadding: (root.dirty ? multilineResetButton.width + 4 : 0) + multilineDefaultButton.width + (root.decadeCardLayout ? 12 : 14)
            wrapMode: TextEdit.Wrap
            background: null
            onTextChanged: root.storeValue(text, false)
            Keys.onReturnPressed: event => root.handleEnter(event, parameterTextArea)
            Keys.onEnterPressed: event => root.handleEnter(event, parameterTextArea)
            FilePathDropArea {
                target: parameterTextArea
                property bool preserveParameterFileDrop: true
            }
            AppTextEditMenu { target: parameterTextArea }
            ParameterResetButton {
                id: multilineResetButton
                anchors.right: multilineDefaultButton.left
                anchors.rightMargin: 4
                anchors.top: parent.top
                anchors.topMargin: 5
            }
            ParameterDefaultButton {
                id: multilineDefaultButton
                anchors.right: parent.right
                anchors.rightMargin: 6
                anchors.top: parent.top
                anchors.topMargin: 5
                onClicked: root.saveDefault(parameterTextArea.text)
            }
        }
    }

    Component {
        id: choiceField
        AppComboBox {
            id: choiceControl
            readonly property var valueForDefault: optionValue(currentIndex)
            Accessible.name: root.parameter.label
            background: null
            readonly property var choiceOptions: root.parameter.options || []
            function optionValue(index) {
                if (index < 0 || index >= choiceOptions.length)
                    return ""
                const option = choiceOptions[index]
                return typeof option === "object" ? option.value : option
            }
            model: choiceOptions
            function indexForValue(value) {
                const expected = String(value ?? "")
                for (let index = 0; index < choiceOptions.length; index++) {
                    if (String(choiceControl.optionValue(index)) === expected)
                        return index
                }
                return choiceOptions.length > 0 ? 0 : -1
            }
            currentIndex: -1
            textRole: choiceOptions.length > 0 && typeof choiceOptions[0] === "object" ? "label" : ""
            leftPadding: root.contentLeftPadding
            rightPadding: (root.dirty ? choiceResetButton.width + 4 : 0) + choiceSaveButton.width + Theme.space40 + Theme.space8
            font.pixelSize: Theme.fontBody
            onCurrentIndexChanged: {
                if (currentIndex >= 0)
                    root.storeValue(optionValue(currentIndex), true)
            }
            ParameterResetButton {
                id: choiceResetButton
                anchors.right: choiceSaveButton.left
                anchors.rightMargin: 4
                anchors.verticalCenter: parent.verticalCenter
            }
            ParameterDefaultButton {
                id: choiceSaveButton
                anchors.right: parent.right
                anchors.rightMargin: Theme.space40
                anchors.verticalCenter: parent.verticalCenter
                onClicked: root.saveDefault(choiceControl.valueForDefault)
            }
        }
    }

    Component {
        id: radioField
        FocusScope {
            readonly property var valueForDefault: radioGroup.currentValue
            property alias currentValue: radioGroup.currentValue
            implicitHeight: Math.max(radioGroup.implicitHeight, radioSaveButton.height + 12)
            ParameterRadioGroup {
                id: radioGroup
                anchors.left: parent.left
                anchors.right: root.dirty ? radioResetButton.left : radioSaveButton.left
                anchors.rightMargin: 6
                anchors.verticalCenter: parent.verticalCenter
                height: implicitHeight
                focus: true
                leftPadding: root.contentLeftPadding
                options: root.parameter.options || []
                currentValue: ""
                onValueChanged: value => root.storeValue(value, true)
            }
            ParameterResetButton {
                id: radioResetButton
                anchors.right: radioSaveButton.left
                anchors.rightMargin: 4
                anchors.top: parent.top
                anchors.topMargin: 6
            }
            ParameterDefaultButton {
                id: radioSaveButton
                anchors.right: parent.right
                anchors.rightMargin: 6
                anchors.top: parent.top
                anchors.topMargin: 6
                onClicked: root.saveDefault(radioGroup.currentValue)
            }
        }
    }

    Component {
        id: booleanField
        AppCheckBox {
            id: booleanControl
            readonly property var valueForDefault: checked
            leftPadding: root.contentLeftPadding
            rightPadding: (root.dirty ? booleanResetButton.width + 4 : 0) + booleanSaveButton.width + 12
            text: root.framed || root.decadeCardLayout ? (checked ? "已启用" : "未启用") : ""
            Accessible.name: root.parameter.label
            checked: false
            onToggled: root.storeValue(checked, true)
            ParameterResetButton {
                id: booleanResetButton
                anchors.right: booleanSaveButton.left
                anchors.rightMargin: 4
                anchors.verticalCenter: parent.verticalCenter
            }
            ParameterDefaultButton {
                id: booleanSaveButton
                anchors.right: parent.right
                anchors.rightMargin: 6
                anchors.verticalCenter: parent.verticalCenter
                onClicked: root.saveDefault(booleanControl.checked)
            }
        }
    }
}
