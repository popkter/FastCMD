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
    readonly property var initialValue: root.parameterValues[root.parameter.id] !== undefined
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
    signal defaultSaveStarted()
    signal defaultSaved(string parameterId, bool ok)

    function normalizedValue(value) {
        if (parameter.kind === "boolean")
            return value === true || String(value).toLowerCase() === "true"
        return String(value ?? "")
    }

    function storeValue(value) {
        const previous = parameterValues[parameter.id] !== undefined
            ? parameterValues[parameter.id] : savedDefaultValue
        const changed = normalizedValue(previous) !== normalizedValue(value)
        parameterValues[parameter.id] = value
        if (changed && item !== null)
            valueEdited(parameter.id)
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
        GlassSurface { anchors.fill: parent; cornerRadius: parent.radius }
        border.color: root.item && root.item.activeFocus ? _visualPalette.primary : _visualPalette.outline
    }
    component ParameterDefaultButton: PrimaryButton {
        objectName: "parameterDefaultButton"
        showHoverTips: !root.decadeCardLayout
        enabled: !root.controller.running
        readonly property real targetWidth: compact
            ? (root.decadeCardLayout ? LauncherStyle.decadeCardFieldActionSize : 30)
            : Math.max(88, implicitWidth)
        width: targetWidth
        Behavior on width {
            enabled: !root.decadeCardLayout
            NumberAnimation { duration: Theme.motionFast; easing.type: Easing.OutCubic }
        }
        height: root.decadeCardLayout ? LauncherStyle.decadeCardFieldActionSize : 28
        compact: !root.dirty || root.decadeCardLayout
        text: "设为默认值"
        iconName: "save"
        labelFontSize: Theme.fontSmall
        labelFontWeight: Font.Medium
        glyphSize: 16
        contentSpacing: 4
        tonal: true
        visible: true
        foregroundColor: root.dirty ? _visualPalette.primaryText : _visualPalette.textSecondary
        border.width: root.dirty ? 1 : root.decadeCardLayout ? Theme.borderWidthThin : 0
        border.color: root.dirty ? _visualPalette.primary : LauncherStyle.decadeCardActionBorder
        radius: Theme.radiusSmall
        // Keep the button above the text edit menu's input overlay.
        z: 201
        color: root.dirty ? _visualPalette.primaryContainer : hovered ? _visualPalette.surfaceContainerHigh : "transparent"
        opacity: root.dirty ? 1.0 : hovered || (root.item && root.item.activeFocus) ? 0.85 : 0.26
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
            text: String(root.initialValue ?? "")
            placeholderText: root.parameter.placeholder || ""
            placeholderTextColor: _visualPalette.textSecondary
            selectionColor: _visualPalette.primary
            selectedTextColor: _visualPalette.primaryForeground
            color: _visualPalette.textPrimary
            font.pixelSize: Theme.fontBody
            leftPadding: root.contentLeftPadding
            rightPadding: root.decadeCardLayout
                ? textDefaultButton.width + (pathPickerVisible ? pathPickerButton.width + 14 : 12)
                : textDefaultButton.width + (pathPickerVisible ? 48 : 14)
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
            onTextChanged: root.storeValue(text)
            Keys.onReturnPressed: event => root.handleEnter(event, parameterTextField)
            Keys.onEnterPressed: event => root.handleEnter(event, parameterTextField)
            FilePathDropArea {
                target: parameterTextField
                property bool preserveParameterFileDrop: true
            }
            AppTextEditMenu { target: parameterTextField }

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
                        parameterTextField.text = selectedPath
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
            text: String(root.initialValue ?? "")
            placeholderText: root.parameter.placeholder || ""
            placeholderTextColor: _visualPalette.textSecondary
            selectionColor: _visualPalette.primary
            selectedTextColor: _visualPalette.primaryForeground
            color: _visualPalette.textPrimary
            font.pixelSize: Theme.fontBody
            leftPadding: root.contentLeftPadding
            rightPadding: multilineDefaultButton.width + (root.decadeCardLayout ? 12 : 14)
            wrapMode: TextEdit.Wrap
            background: null
            onTextChanged: root.storeValue(text)
            Keys.onReturnPressed: event => root.handleEnter(event, parameterTextArea)
            Keys.onEnterPressed: event => root.handleEnter(event, parameterTextArea)
            FilePathDropArea {
                target: parameterTextArea
                property bool preserveParameterFileDrop: true
            }
            AppTextEditMenu { target: parameterTextArea }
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
            currentIndex: {
                const expected = String(root.initialValue ?? "")
                for (let index = 0; index < choiceOptions.length; index++) {
                    if (String(choiceControl.optionValue(index)) === expected)
                        return index
                }
                return choiceOptions.length > 0 ? 0 : -1
            }
            textRole: choiceOptions.length > 0 && typeof choiceOptions[0] === "object" ? "label" : ""
            leftPadding: root.contentLeftPadding
            rightPadding: choiceSaveButton.width + Theme.space40 + Theme.space8
            font.pixelSize: Theme.fontBody
            onCurrentIndexChanged: {
                if (currentIndex >= 0)
                    root.storeValue(optionValue(currentIndex))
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
                anchors.right: radioSaveButton.left
                anchors.rightMargin: 6
                anchors.verticalCenter: parent.verticalCenter
                height: implicitHeight
                focus: true
                leftPadding: root.contentLeftPadding
                options: root.parameter.options || []
                currentValue: String(root.initialValue ?? "")
                onValueChanged: value => root.storeValue(value)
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
            rightPadding: booleanSaveButton.width + 12
            text: root.framed || root.decadeCardLayout ? (checked ? "已启用" : "未启用") : ""
            Accessible.name: root.parameter.label
            checked: root.initialValue === true
                || String(root.initialValue).toLowerCase() === "true"
            onToggled: root.storeValue(checked)
            Component.onCompleted: root.storeValue(checked)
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
