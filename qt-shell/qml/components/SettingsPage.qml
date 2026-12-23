pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

Rectangle {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root
    required property var controller
    required property var updateBackend
    property var terminalBackend: null
    readonly property bool isDefaultTheme: controller.themeStyle === "material3" || controller.themeStyle === "glass"
    signal pluginManageRequested()
    signal terminalEnableRequested()
    signal userHelpRequested()
    signal updateDialogRequested()
    color: "transparent"

    function scrollToBottom() {     
        settingsFlick.contentY = Math.max(0, settingsFlick.contentHeight - settingsFlick.height)
    }

    component SettingsAction: PrimaryButton {
        implicitHeight: 32
        iconName: ""
        tonal: true
        radius: Theme.radiusSmall
        border.width: 0
        color: hovered ? _visualPalette.primaryContainerHover : _visualPalette.runtimeBadge
        foregroundColor: _visualPalette.primaryText
        labelFontSize: Theme.fontSupporting
        labelFontWeight: Font.Normal
        glyphSize: 18
        contentSpacing: Theme.space8
    }

    component SectionCard: Rectangle {
        id: section
        property string title: ""
        property string description: ""
        property string iconName: "settings"
        default property alias content: sectionBody.data
        Layout.fillWidth: true
        implicitHeight: sectionLayout.implicitHeight + Theme.detailPanelPadding * 2
        radius: Theme.radiusMedium
        color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainerLow
        GlassSurface { anchors.fill: parent; cornerRadius: parent.radius; z: -0.5; variant: "surface"; elevated: false }

        border.width: 0

        ColumnLayout {
            id: sectionLayout
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Theme.detailPanelPadding
            spacing: Theme.space12
            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.space12
                Rectangle {
                    Layout.preferredWidth: 40
                    Layout.preferredHeight: 40
                    radius: Theme.radiusMedium
                    color: _visualPalette.glassMode ? "transparent" : _visualPalette.runtimeBadge
                    GlassSurface { anchors.fill: parent; cornerRadius: parent.radius; tintColor: _visualPalette.runtimeBadge; z: -0.5 }
                    MaterialIcon {
                        anchors.centerIn: parent
                        icon: section.iconName
                        iconSize: 24
                        color: _visualPalette.primaryText
                    }
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: Theme.space4
                    Text {
                        Layout.fillWidth: true
                        text: section.title
                        color: _visualPalette.textPrimary
                        font.pixelSize: Theme.fontSectionTitle
                        font.weight: Font.Bold
                        elide: Text.ElideRight
                    }
                    Text {
                        Layout.fillWidth: true
                        text: section.description
                        color: _visualPalette.textSecondary
                        font.pixelSize: Theme.fontSupporting
                        wrapMode: Text.Wrap
                    }
                }
            }
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 1
                color: _visualPalette.outlineVariant
            }
            ColumnLayout {
                id: sectionBody
                Layout.fillWidth: true
                spacing: Theme.space8
            }
        }
    }

    component SettingRow: Rectangle {
        id: setting
        property string label: ""
        property string description: ""
        property bool stacked: width < 480
        default property alias controls: controlSlot.data
        Layout.fillWidth: true
        implicitHeight: Math.max(Theme.inputHeight, rowGrid.implicitHeight + Theme.space16)
        radius: Theme.radiusSmall
        color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainerLow
        GlassSurface { anchors.fill: parent; cornerRadius: parent.radius; z: -0.5; variant: "surface"; elevated: false }

        border.width: 1
        border.color: _visualPalette.glassMode ? "transparent" : _visualPalette.inputBorder

        GridLayout {
            id: rowGrid
            x: Theme.space12
            y: Theme.space8
            width: parent.width - Theme.space24
            columns: setting.stacked ? 1 : 2
            columnSpacing: Theme.space12
            rowSpacing: Theme.space8
            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.preferredWidth: setting.stacked ? -1 : rowGrid.width * 0.3
                spacing: Theme.space4
                Text {
                    Layout.fillWidth: true
                    text: setting.label
                    color: _visualPalette.textPrimary
                    font.pixelSize: Theme.fontSupporting
                    font.weight: Font.DemiBold
                    wrapMode: Text.Wrap
                }
                Text {
                    Layout.fillWidth: true
                    visible: text.length > 0
                    text: setting.description
                    color: _visualPalette.textSecondary
                    font.pixelSize: Theme.fontCaption
                    wrapMode: Text.Wrap
                }
            }
            RowLayout {
                id: controlSlot
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.preferredWidth: setting.stacked ? rowGrid.width
                    : rowGrid.width * 0.7 - rowGrid.columnSpacing
                spacing: Theme.space8
            }
        }
    }

    component ToggleRow: Rectangle {
        id: toggleRow
        property string label: ""
        property string description: ""
        property alias checked: toggle.checked
        signal toggled(bool value)
        Layout.fillWidth: true
        implicitHeight: Math.max(Theme.inputHeight, toggleText.implicitHeight + Theme.space16)
        radius: Theme.radiusSmall
        opacity: enabled ? 1 : 0.48
        color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainerLow
        GlassSurface { anchors.fill: parent; cornerRadius: parent.radius; z: -0.5; variant: "surface"; elevated: false }

        border.color: _visualPalette.glassMode ? "transparent" : _visualPalette.inputBorder
        border.width: 1
        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Theme.space12
            anchors.rightMargin: Theme.space12
            spacing: Theme.space12
            ColumnLayout {
                id: toggleText
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: Theme.space4
                Text {
                    Layout.fillWidth: true
                    text: toggleRow.label
                    color: _visualPalette.textPrimary
                    font.pixelSize: Theme.fontSupporting
                    font.weight: Font.DemiBold
                    wrapMode: Text.Wrap
                }
                Text {
                    Layout.fillWidth: true
                    visible: text.length > 0
                    text: toggleRow.description
                    color: _visualPalette.textSecondary
                    font.pixelSize: Theme.fontCaption
                    wrapMode: Text.Wrap
                }
            }
            AppSwitch {
                id: toggle
                objectName: toggleRow.objectName + "Control"
                enabled: toggleRow.enabled
                Layout.preferredWidth: 52
                Layout.preferredHeight: 28
                padding: 0
                spacing: 0
                Accessible.name: toggleRow.label
                onToggled: if (toggleRow.enabled) toggleRow.toggled(checked)
            }
        }
    }

    component PluginRow: SettingRow {
        id: plugin
        property string actionLabel: ""
        property string hint: ""
        property bool available: true
        property real progress: 0
        signal activated()
        stacked: false
        description: hint
        AppProgressBar {
            Layout.fillWidth: true
            visible: plugin.progress > 0
            value: plugin.progress
        }
        Item { Layout.fillWidth: true; visible: plugin.progress <= 0 }
        SettingsAction {
            text: plugin.actionLabel
            enabled: plugin.available
            onClicked: plugin.activated()
        }
    }

    Flickable {
        id: settingsFlick
        objectName: "settingsScroll"
        anchors.fill: parent
        clip: true
        contentWidth: width
        contentHeight: settingsGrid.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        acceptedButtons: Qt.NoButton
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        GridLayout {
            id: settingsGrid
            width: parent.width
            columns: width >= Theme.settingsTwoColumnWidth ? 2 : 1
            columnSpacing: Theme.scriptPanelGap
            rowSpacing: Theme.scriptPanelGap

            ColumnLayout {
                Layout.fillWidth: true
                Layout.preferredWidth: 0
                Layout.minimumWidth: 0
                Layout.alignment: Qt.AlignTop
                spacing: Theme.scriptPanelGap

                SectionCard {
                    objectName: "appearanceSettingsCard"
                    title: "外观与交互"
                    description: "选择主题，设置日常使用方式"
                    iconName: "palette"
                    SettingRow {
                        objectName: "themeChoiceRow"
                        label: "主题"
                        stacked: true
                        SettingsChoiceGroup {
                            columns: Math.min(3, options.length)
                            currentValue: root.isDefaultTheme ? "material3" : root.controller.themeStyle
                            optionNamePrefix: "themeStyleChoice_"
                            accessibleSuffix: "主题"
                            options: root.controller.themeStyles.filter(theme => theme.id !== "glass").map(theme => {
                                switch (theme.id) {
                                case "material3": return {value: theme.id, label: "Material", icon: "palette"}
                                case "mario": return {value: theme.id, label: "热烈", icon: "whatshot"}
                                case "winxp": return {value: theme.id, label: "经典", icon: "history"}
                                default: return {value: theme.id, label: theme.name, icon: "style"}
                                }
                            })
                            onChoiceSelected: function(value) {
                                if (value !== "material3" || !root.isDefaultTheme)
                                    root.controller.saveThemeStyle(value)
                            }
                        }
                    }
                    SettingRow {
                        objectName: "themeModeRow"
                        label: "主题模式"
                        enabled: root.isDefaultTheme
                        opacity: enabled ? 1 : 0.48
                        stacked: true
                        SettingsChoiceGroup {
                            currentValue: root.isDefaultTheme ? root.controller.themeMode : "light"
                            optionNamePrefix: "themeChoice_"
                            accessibleSuffix: "主题"
                            options: [
                                {label: "浅色", value: "light", icon: "light_mode"},
                                {label: "深色", value: "dark", icon: "dark_mode"},
                                {label: "系统", value: "system", icon: "computer"}
                            ]
                            onChoiceSelected: function(value) { root.controller.saveThemeMode(value) }
                        }
                    }
                    ToggleRow {
                        objectName: "glassMaterialToggle"
                        enabled: root.isDefaultTheme
                        label: "Glass 液态玻璃"
                        checked: root.isDefaultTheme && root.controller.themeStyle === "glass"
                        onToggled: function(value) { root.controller.saveThemeStyle(value ? "glass" : "material3") }
                    }
                    SettingRow {
                        objectName: "launcherStyleRow"
                        label: "悬浮窗模式"
                        stacked: true
                        SettingsChoiceGroup {
                            currentValue: root.controller.floatingLauncherEnabled ? root.controller.floatingLauncherStyle : "off"
                            optionNamePrefix: "launcherStyleChoice_"
                            accessibleSuffix: "悬浮窗模式"
                            options: [
                                {label: "关闭悬浮窗", value: "off", icon: "block"},
                                {label: "卡片悬浮窗", value: "card", icon: "style"},
                                {label: "面板悬浮窗", value: "panel", icon: "widgets"}
                            ]
                            onChoiceSelected: function(value) { root.controller.saveFloatingLauncherStyle(value) }
                        }
                    }
                    ToggleRow {
                        id: globalHotkeyToggle
                        objectName: "globalHotkeyToggle"
                        property string saveError: ""
                        label: "全局快捷键呼出悬浮窗"
                        description: saveError
                        checked: root.controller.globalHotkeyEnabled
                        onToggled: function(value) {
                            if (root.controller.saveGlobalHotkeyEnabled(value)) {
                                saveError = ""
                            } else {
                                // The switch already changed internally. Restore its
                                // binding and keep the recorder available for retry.
                                checked = Qt.binding(() => root.controller.globalHotkeyEnabled)
                                saveError = root.controller.configurationStatus || "快捷键设置保存失败"
                            }
                        }
                    }
                    SettingRow {
                        objectName: "globalHotkeyRow"
                        label: "全局快捷键"
                        stacked: true
                        visible: root.controller.globalHotkeyEnabled || globalHotkeyToggle.saveError.length > 0
                        description: !root.controller.globalHotkeyEnabled ? "录入新的组合键后将自动启用。" : ""
                        Item {
                            Layout.fillWidth: true
                            implicitHeight: 40

                            RowLayout {
                                id: hotkeyControls
                                anchors.fill: parent
                                spacing: Theme.space8
                                // Both conflicts and generic registration failures
                                // highlight the status badge in error colors.
                                readonly property bool hasError: root.controller.globalHotkeyConflict
                                    || (root.controller.globalHotkeyEnabled && !root.controller.globalHotkeyRegistered)

                                Rectangle {
                                    id: hotkeyRecorder
                                    objectName: "globalHotkeyRecorder"
                                    property bool recording: false
                                    property bool showError: false
                                    readonly property alias statusText: recorderLabel.text
                                    Layout.preferredWidth: 180
                                    Layout.preferredHeight: 34
                                    radius: Theme.radiusSmall
                                    color: root._visualPalette.glassMode ? "transparent" : root._visualPalette.surfaceContainer
                                    border.width: hotkeyRecorder.activeFocus ? 2 : 1
                                    border.color: hotkeyRecorder.showError
                                        ? root._visualPalette.errorColor
                                        : hotkeyRecorder.activeFocus
                                          ? root._visualPalette.primary : root._visualPalette.inputBorder
                                    Accessible.role: Accessible.EditableText
                                    Accessible.name: "全局快捷键"
                                    Accessible.onPressAction: hotkeyRecorder.startRecording()

                                    function startRecording() {
                                        showError = false
                                        recording = true
                                        forceActiveFocus()
                                    }
                                    // Clicking away cleanly cancels recording.
                                    onActiveFocusChanged: if (!activeFocus && recording) {
                                        recording = false
                                        showError = false
                                    }
                                    // While recording, the recorder claims every
                                    // key chord: window shortcuts (Ctrl+K etc.)
                                    // must never swallow the combination being
                                    // captured.
                                    Keys.onShortcutOverride: function(event) {
                                        if (hotkeyRecorder.recording)
                                            event.accepted = true
                                    }
                                    // Suspend the active global hotkey for the
                                    // duration of the recording (e.g. so pressing
                                    // the current chord does not toggle windows).
                                    onRecordingChanged: {
                                        if (root.controller && typeof root.controller.setGlobalHotkeyRecording === "function")
                                            root.controller.setGlobalHotkeyRecording(recording)
                                    }
                                    Component.onDestruction: {
                                        if (recording && root.controller
                                                && typeof root.controller.setGlobalHotkeyRecording === "function")
                                            root.controller.setGlobalHotkeyRecording(false)
                                    }

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: Theme.space12
                                        anchors.rightMargin: Theme.space12
                                        spacing: Theme.space8
                                        MaterialIcon {
                                            icon: hotkeyRecorder.recording ? "keyboard" : "bolt"
                                            iconSize: 18
                                            color: hotkeyRecorder.activeFocus
                                                ? root._visualPalette.primary : root._visualPalette.textSecondary
                                        }
                                        Text {
                                            id: recorderLabel
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            text: hotkeyRecorder.showError
                                                ? (root.controller.configurationStatus || "不支持该快捷键组合")
                                                : hotkeyRecorder.recording
                                                  ? "请按下组合键（Esc 取消）..."
                                                  : root.controller.globalHotkey
                                            color: hotkeyRecorder.showError
                                                ? root._visualPalette.errorColor : root._visualPalette.textPrimary
                                            font.pixelSize: Theme.fontSupporting
                                            elide: Text.ElideRight
                                        }
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: hotkeyRecorder.startRecording()
                                    }
                                    Keys.onPressed: function(event) {
                                        if (!hotkeyRecorder.recording) {
                                            event.accepted = false
                                            return
                                        }
                                        event.accepted = true
                                        if (event.key === Qt.Key_Escape) {
                                            hotkeyRecorder.recording = false
                                            hotkeyRecorder.showError = false
                                            return
                                        }
                                        const recorded = root.controller.formatRecordedHotkey(event.key, event.modifiers)
                                        if (!recorded)
                                            return
                                        const ok = root.controller.saveGlobalHotkey(recorded)
                                        if (ok) {
                                            globalHotkeyToggle.saveError = ""
                                            hotkeyRecorder.recording = false
                                            hotkeyRecorder.showError = false
                                        } else {
                                            hotkeyRecorder.showError = true
                                            hotkeyRecorder.recording = true
                                        }
                                    }
                                    Timer {
                                        id: recorderErrorReset
                                        interval: 3200
                                        onTriggered: hotkeyRecorder.showError = false
                                    }
                                    Connections {
                                        target: hotkeyRecorder
                                        function onShowErrorChanged() {
                                            if (hotkeyRecorder.showError) recorderErrorReset.restart()
                                        }
                                    }
                                }

                                Rectangle {
                                    id: hotkeyStatusBadge
                                    objectName: "globalHotkeyStatusBadge"
                                    visible: root.controller.globalHotkeyStatus.length > 0
                                    Layout.preferredWidth: statusText.implicitWidth + Theme.space16
                                    Layout.preferredHeight: 24
                                    Layout.alignment: Qt.AlignVCenter
                                    radius: height / 2
                                    color: hotkeyControls.hasError
                                        ? root._visualPalette.errorContainer : root._visualPalette.successContainer
                                    Text {
                                        id: statusText
                                        objectName: "globalHotkeyStatusText"
                                        anchors.centerIn: parent
                                        text: root.controller.globalHotkeyStatus
                                        color: hotkeyControls.hasError
                                            ? root._visualPalette.errorColor : root._visualPalette.success
                                        font.pixelSize: Theme.fontSmall
                                        font.weight: Font.DemiBold
                                    }
                                }

                                Item { Layout.fillWidth: true }

                                SettingsAction {
                                    objectName: "globalHotkeyResetButton"
                                    text: "恢复默认"
                                    iconName: "restart_alt"
                                    enabled: root.controller.globalHotkey !== "Ctrl+Alt+K"
                                    onClicked: {
                                        globalHotkeyToggle.saveError = root.controller.resetGlobalHotkey()
                                            ? "" : (root.controller.configurationStatus || "快捷键设置保存失败")
                                    }
                                }
                            }
                        }
                    }
                }

                SectionCard {
                    objectName: "scriptStorageCard"
                    title: "脚本与数据"
                    description: "查看本地目录，迁移和备份自定义脚本"
                    iconName: "folder"
                    SettingRow {
                        label: "存储目录"
                        stacked: true
                        PrimaryButton {
                            objectName: "openConfigurationDirectoryButton"
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            implicitHeight: 32
                            text: root.controller.configurationDirectory
                            iconName: "folder_open"
                            glyphSize: 18
                            tonal: true
                            radius: Theme.radiusSmall
                            border.width: 0
                            color: hovered ? _visualPalette.surfaceContainer : "transparent"
                            foregroundColor: _visualPalette.textSecondary
                            labelFontSize: Theme.fontSupporting
                            labelFontWeight: Font.Normal
                            labelElide: Text.ElideMiddle
                            contentFillWidth: true
                            contentHorizontalPadding: 0
                            onClicked: root.controller.openConfigurationDirectory()
                            showHoverTips: labelTruncated
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.space8
                        SettingsAction {
                            objectName: "importConfigurationButton"
                            Layout.fillWidth: true
                            implicitWidth: 0
                            text: "导入脚本"
                            iconName: "file_download"
                            onClicked: root.controller.importConfiguration()
                        }
                        SettingsAction {
                            objectName: "exportConfigurationButton"
                            Layout.fillWidth: true
                            implicitWidth: 0
                            text: "导出脚本"
                            iconName: "file_upload"
                            onClicked: root.controller.exportConfiguration()
                        }
                    }
                    Text {
                        Layout.fillWidth: true
                        visible: text.length > 0
                        text: root.controller.configurationStatus
                        color: _visualPalette.textSecondary
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.Wrap
                    }
                }

                SectionCard {
                    objectName: "updateSettingsCard"
                    title: "应用更新"
                    description: "管理检查频率与版本渠道"
                    iconName: "autorenew"
                    Text {
                        objectName: "currentUpdateVersionLabel"
                        Layout.fillWidth: true
                        text: "当前版本：v" + root.updateBackend.currentVersion
                              + " · " + root.updateBackend.currentEditionLabel
                        color: _visualPalette.textSecondary
                        font.pixelSize: Theme.fontSupporting
                        wrapMode: Text.Wrap
                    }
                    ToggleRow {
                        objectName: "automaticUpdatesToggle"
                        label: "自动检查更新"
                        description: "有新版本时通知，不会自动下载安装"
                        checked: root.updateBackend.updateCheckFrequency !== "never"
                        onToggled: function(value) {
                            root.updateBackend.setUpdateCheckFrequency(value ? "weekly" : "never")
                        }
                    }
                    ToggleRow {
                        objectName: "prereleaseUpdatesToggle"
                        label: "接收测试版本"
                        description: "提前体验 Beta 等预发布版本"
                        enabled: root.updateBackend.canChangeUpdateChannel
                        opacity: enabled ? 1 : 0.5
                        checked: root.updateBackend.prereleaseUpdatesEnabled
                        onToggled: function(value) { root.updateBackend.setPrereleaseUpdatesEnabled(value) }
                    }
                    SettingRow {
                        objectName: "updateFrequencyChoice"
                        label: "检查频率"
                        stacked: true
                        SettingsChoiceGroup {
                            currentValue: root.updateBackend.updateCheckFrequency
                            optionNamePrefix: "updateFrequency_"
                            accessibleSuffix: "检查更新"
                            options: [
                                {label: "手动", value: "never", icon: "touch_app"},
                                {label: "每天", value: "daily", icon: "today"},
                                {label: "每周", value: "weekly", icon: "date_range"},
                                {label: "每次启动", value: "startup", icon: "power_settings_new"}
                            ]
                            onChoiceSelected: function(value) { root.updateBackend.setUpdateCheckFrequency(value) }
                        }
                    }
                    SettingsAction {
                        objectName: "checkUpdateButton"
                        Layout.fillWidth: true
                        implicitHeight: 36
                        text: root.updateBackend.state === "checking" ? "检查中…" : "立即检查更新"
                        iconName: "autorenew"
                        iconSpinning: root.updateBackend.state === "checking"
                        enabled: root.updateBackend.canChangeUpdateChannel
                        onClicked: root.updateBackend.checkForUpdates()
                    }
                    SettingsAction {
                        objectName: "updateDialogButton"
                        Layout.fillWidth: true
                        implicitHeight: 36
                        visible: root.updateBackend.state === "available"
                                 || root.updateBackend.state === "downloading"
                                 || root.updateBackend.state === "downloaded"
                        text: root.updateBackend.state === "downloaded" ? "立即重启更新"
                              : root.updateBackend.state === "downloading" ? "查看下载进度" : "查看新版本"
                        iconName: root.updateBackend.state === "downloaded" ? "restart_alt" : "system_update"
                        onClicked: root.updateDialogRequested()
                    }
                    Text {
                        Layout.fillWidth: true
                        visible: text.length > 0
                        text: root.updateBackend.status
                        color: root.updateBackend.state === "error" ? _visualPalette.errorColor : _visualPalette.textSecondary
                        font.pixelSize: Theme.fontCaption
                        wrapMode: Text.Wrap
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.preferredWidth: 0
                Layout.minimumWidth: 0
                Layout.alignment: Qt.AlignTop
                spacing: Theme.scriptPanelGap

                SectionCard {
                    objectName: "runtimePluginsCard"
                    title: "运行环境"
                    description: "为 Python、Android 工具与 PowerShell 选择应用管理或本地环境"
                    iconName: "extension"
                    PluginManagerPanel {
                        Layout.fillWidth: true
                        visible: !!root.controller.pluginManager
                        backend: root.controller.pluginManager || null
                    }
                    PluginRow {
                        visible: !root.controller.pluginManager
                        label: "PowerShell " + (root.terminalBackend ? root.terminalBackend.pluginVersion : "7")
                        actionLabel: root.terminalBackend && root.terminalBackend.pluginInstalling ? "安装中"
                            : root.terminalBackend && root.terminalBackend.pluginInstalled ? "查看" : "安装"
                        available: root.terminalBackend !== null
                        progress: root.terminalBackend && root.terminalBackend.pluginInstalling
                            ? root.terminalBackend.pluginInstallProgress / 100 : 0
                        onActivated: root.pluginManageRequested()
                    }
                    Repeater {
                        model: root.controller.pluginManager ? [] : root.controller.runtimePlugins || []
                        delegate: PluginRow {
                            required property var modelData
                            label: modelData.name
                            available: modelData.available
                            actionLabel: available ? "查看" : "未就绪"
                            hint: modelData.status
                            onActivated: root.controller.openRuntimeDirectory(modelData.name)
                        }
                    }
                }

                SectionCard {
                    objectName: "aboutSettingsCard"
                    title: "关于与帮助"
                    description: "应用信息、使用说明与问题反馈"
                    iconName: "info"
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.space12
                        AppMark { Layout.preferredWidth: 40; Layout.preferredHeight: 40 }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: Theme.space4
                            Text {
                                Layout.fillWidth: true
                                text: "FastCmd"
                                color: _visualPalette.textPrimary
                                font.pixelSize: Theme.fontComponentTitle
                                font.weight: Font.DemiBold
                                wrapMode: Text.Wrap
                            }
                            Text {
                                Layout.fillWidth: true
                                text: "脚本、设备与日常工具 · v" + root.controller.appVersion
                                color: _visualPalette.textSecondary
                                font.pixelSize: Theme.fontCaption
                                wrapMode: Text.Wrap
                            }
                        }
                    }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: 2
                        columnSpacing: Theme.space8
                        rowSpacing: Theme.space8
                        SettingsAction {
                            Layout.fillWidth: true
                            implicitWidth: 0
                            text: "访问官网"
                            iconName: "public"
                            onClicked: Qt.openUrlExternally(root.controller.websiteUrl)
                        }
                        SettingsAction {
                            Layout.fillWidth: true
                            implicitWidth: 0
                            text: "GitHub"
                            iconName: "code"
                            onClicked: Qt.openUrlExternally(root.controller.appInfoUrl)
                        }
                        SettingsAction {
                            Layout.fillWidth: true
                            implicitWidth: 0
                            text: "反馈问题"
                            iconName: "bug_report"
                            onClicked: Qt.openUrlExternally(root.controller.appInfoUrl + "/issues")
                        }
                        SettingsAction {
                            objectName: "openUserHelpButton"
                            Layout.fillWidth: true
                            implicitWidth: 0
                            text: "用户手册"
                            iconName: "menu_book"
                            onClicked: root.userHelpRequested()
                        }
                    }
                }
            }
        }
    }
}
