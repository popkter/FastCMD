import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

AppDialog {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root
    animatePresentation: true
    resizableShadow: true
    required property var controller
    property bool editMode: false
    property var editorController: typeof scriptEditorController !== "undefined" ? scriptEditorController : null
    property bool expandedEditor: false
    readonly property int contentInset: Theme.space20
    readonly property int expandedCodeTopMargin: Theme.space8
    property real expandProgress: expandedEditor ? 1 : 0
    readonly property alias expandMotion: expandAnimation
    Behavior on expandProgress {
        enabled: root.visible && !root.closing && !Theme.reducedMotion
        NumberAnimation {
            id: expandAnimation
            objectName: "commandEditorExpandAnimation"
            duration: Theme.reducedMotion ? 0 : Theme.motionDialog
            easing.type: Easing.InOutSine
        }
    }
    readonly property bool externalEditActive: !!root.editorController && root.editorController.externalEditActive
    readonly property string externalEditStatus: root.editorController ? root.editorController.externalEditStatus : ""
    property string lastExternalEditStatus: ""
    // The controller clears its status immediately when syncing stops. Keep
    // the previous message visible until the banner has finished collapsing.
    onExternalEditStatusChanged: {
        if (externalEditStatus.length)
            lastExternalEditStatus = externalEditStatus
    }
    property real stopSyncProgress: externalEditActive ? 1 : 0
    // The toolbar makes room first. On exit the button fades before the row closes.
    readonly property real stopSyncRevealStart: 0.8
    readonly property real stopSyncSlotProgress: Math.min(1, stopSyncProgress / stopSyncRevealStart)
    readonly property real stopSyncButtonOpacity: Math.max(0,
        (stopSyncProgress - stopSyncRevealStart) / (1 - stopSyncRevealStart))
    readonly property alias stopSyncMotion: stopSyncAnimation
    Behavior on stopSyncProgress {
        enabled: root.visible && !root.closing && !Theme.reducedMotion
        NumberAnimation {
            id: stopSyncAnimation
            objectName: "commandEditorStopSyncAnimation"
            duration: Theme.reducedMotion ? 0 : Theme.motionStandard
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.motionEaseInOut
        }
    }
    readonly property alias commandArea: scriptEditor.textArea
    property string initialTitle: ""
    property string initialDescription: ""
    property string initialKind: ""
    property string initialAndroidMode: ""
    property string initialIcon: ""
    property string initialCommand: ""
    readonly property bool hasUnsavedChanges: titleField.text !== initialTitle
        || descriptionField.text !== initialDescription || kindBox.currentValue !== initialKind
        || androidModeBox.currentValue !== initialAndroidMode || selectedIcon !== initialIcon
        || commandArea.text !== initialCommand

    function captureSnapshot() {
        initialTitle = titleField.text
        initialDescription = descriptionField.text
        initialKind = kindBox.currentValue
        initialAndroidMode = androidModeBox.currentValue
        initialIcon = selectedIcon
        initialCommand = commandArea.text
    }

    function requestClose() {
        if (hasUnsavedChanges)
            discardConfirm.open()
        else
            close()
    }

    function toggleExpandedEditor() {
        scriptEditor.beginViewportResize()
        expandedEditor = !expandedEditor
        commandArea.forceActiveFocus()
    }

    component EditorToolbarButton: PrimaryButton {
        implicitHeight: 28
        tonal: true
        glyphSize: 16
        labelFontSize: Theme.fontCaption
    }

    onAboutToHide: {
        if (editorController && editorController.externalEditActive)
            editorController.stopExternalEdit()
    }
    Shortcut {
        sequence: "Escape"
        enabled: root.visible && !root.closing && !discardConfirm.visible && !iconPopup.visible
            && !insertParamPopup.visible
        onActivated: {
            if (scriptEditor.findBarOpen)
                scriptEditor.closeFind()
            else
                root.requestClose()
        }
    }

    // Pinned target of openForEdit. Keeps saving address the exact tool the
    // dialog was opened for even if the main selection moves meanwhile.
    property string editingToolId: ""
    property string selectedIcon: "terminal"
    property string androidDetectionText: ""
    property string saveError: ""
    property var templatePreviewParameters: []
    property string templatePreviewResult: ""
    property string templatePreviewError: ""
    property bool templatePreviewExpanded: false
    readonly property var parameterSnippets: [
        {label: "文本", snippet: "${参数名:默认值}", name: "参数名"},
        {label: "多行文本", snippet: "${内容@multiline:默认内容}", name: "内容"},
        {label: "整数", snippet: "${数量@integer:1}", name: "数量"},
        {label: "数字", snippet: "${数值@number:1.0}", name: "数值"},
        {label: "开关", snippet: "${启用@boolean:true}", name: "启用"},
        {label: "下拉选择", snippet: "${模式@choice:选项A=a|选项B=b}", name: "模式"},
        {label: "单选按钮", snippet: "${环境@radio:开发=dev|生产=prod}", name: "环境"},
        {label: "选择文件", snippet: "${文件路径@file}", name: "文件路径"},
        {label: "选择文件夹", snippet: "${目录路径@dir}", name: "目录路径"},
        {label: "密码", snippet: "${密钥@secret}", name: "密钥"},
        {label: "Var 复用变量", snippet: "Var item = ${显示名:默认值}\n${item}", name: "显示名"}
    ]
    readonly property var parameterTypeLabels: ({
        text: "文本", multiline: "多行文本", integer: "整数", number: "数字",
        boolean: "开关", choice: "下拉选择", radio: "单选按钮", file: "文件",
        directory: "文件夹", secret: "密码", android_device: "Android 设备"
    })
    readonly property var androidModes: [
        { "label": "自动检测", "value": "auto" },
        { "label": "使用", "value": "use" },
        { "label": "不使用", "value": "none" }
    ]
    readonly property var commandIcons: [
        { "label": "终端", "value": "terminal" },
        { "label": "代码", "value": "code" },
        { "label": "构建", "value": "build" },
        { "label": "设置", "value": "settings" },
        { "label": "主页", "value": "home" },
        { "label": "应用", "value": "apps" },
        { "label": "仪表盘", "value": "dashboard" },
        { "label": "工具", "value": "handyman" },
        { "label": "调节", "value": "tune" },
        { "label": "扩展", "value": "extension" },
        { "label": "收藏", "value": "star" },
        { "label": "书签", "value": "bookmark" },
        { "label": "标签", "value": "label" },
        { "label": "信息", "value": "info" },
        { "label": "帮助", "value": "help" },
        { "label": "通知", "value": "notifications" },

        { "label": "脚本", "value": "integration_instructions" },
        { "label": "命令", "value": "input" },
        { "label": "控制台", "value": "developer_mode" },
        { "label": "网页", "value": "web" },
        { "label": "接口", "value": "http" },
        { "label": "存储", "value": "storage" },
        { "label": "数据", "value": "dns" },
        { "label": "内存", "value": "memory" },
        { "label": "处理器", "value": "developer_board" },
        { "label": "组件", "value": "widgets" },
        { "label": "提交", "value": "commit" },
        { "label": "合并", "value": "merge_type" },
        { "label": "分支", "value": "account_tree" },

        { "label": "Android", "value": "android" },
        { "label": "手机", "value": "smartphone" },
        { "label": "安卓手机", "value": "phone_android" },
        { "label": "平板", "value": "tablet_android" },
        { "label": "设备", "value": "devices" },
        { "label": "显示器", "value": "monitor" },
        { "label": "电脑", "value": "computer" },
        { "label": "键盘", "value": "keyboard" },
        { "label": "鼠标", "value": "mouse" },
        { "label": "USB", "value": "usb" },
        { "label": "蓝牙", "value": "bluetooth" },
        { "label": "投屏", "value": "cast" },
        { "label": "连接投屏", "value": "cast_connected" },
        { "label": "设备中心", "value": "devices_other" },

        { "label": "文件夹", "value": "folder" },
        { "label": "打开文件夹", "value": "folder_open" },
        { "label": "新建文件夹", "value": "create_new_folder" },
        { "label": "文件", "value": "insert_drive_file" },
        { "label": "文档", "value": "description" },
        { "label": "复制", "value": "content_copy" },
        { "label": "剪切", "value": "content_cut" },
        { "label": "粘贴", "value": "content_paste" },
        { "label": "保存", "value": "save" },
        { "label": "归档", "value": "archive" },
        { "label": "解压", "value": "unarchive" },
        { "label": "删除", "value": "delete" },
        { "label": "恢复", "value": "restore" },
        { "label": "打印", "value": "print" },

        { "label": "搜索", "value": "search" },
        { "label": "筛选", "value": "filter_alt" },
        { "label": "排序", "value": "sort" },
        { "label": "列表", "value": "list" },
        { "label": "检查列表", "value": "checklist" },
        { "label": "添加", "value": "add_circle" },
        { "label": "编辑", "value": "edit" },
        { "label": "刷新", "value": "refresh" },
        { "label": "同步", "value": "sync" },
        { "label": "启动", "value": "play_arrow" },
        { "label": "停止", "value": "stop" },
        { "label": "暂停", "value": "pause" },
        { "label": "跳过", "value": "skip_next" },
        { "label": "计划", "value": "schedule" },
        { "label": "计时器", "value": "timer" },
        { "label": "闪电", "value": "bolt" },
        { "label": "电源", "value": "power_settings_new" },
        { "label": "清理", "value": "cleaning_services" },
        { "label": "完成", "value": "task_alt" },
        { "label": "撤销", "value": "undo" },
        { "label": "重做", "value": "redo" },

        { "label": "云端", "value": "cloud" },
        { "label": "云上传", "value": "cloud_upload" },
        { "label": "云下载", "value": "cloud_download" },
        { "label": "下载", "value": "download" },
        { "label": "上传", "value": "upload" },
        { "label": "链接", "value": "link" },
        { "label": "公网", "value": "public" },
        { "label": "语言", "value": "language" },
        { "label": "Wi-Fi", "value": "wifi" },
        { "label": "路由器", "value": "router" },
        { "label": "热点", "value": "wifi_tethering" },
        { "label": "信号", "value": "network_check" },
        { "label": "RSS", "value": "rss_feed" },
        { "label": "发送", "value": "send" },

        { "label": "调试", "value": "bug_report" },
        { "label": "性能", "value": "speed" },
        { "label": "监控", "value": "monitor_heart" },
        { "label": "安全", "value": "security" },
        { "label": "密钥", "value": "vpn_key" },
        { "label": "钥匙", "value": "key" },
        { "label": "锁定", "value": "lock" },
        { "label": "解锁", "value": "lock_open" },
        { "label": "可见", "value": "visibility" },
        { "label": "隐藏", "value": "visibility_off" },
        { "label": "盾牌", "value": "verified_user" },
        { "label": "警告", "value": "warning" },
        { "label": "错误", "value": "error" },

        { "label": "麦克风", "value": "mic" },
        { "label": "音量", "value": "volume_up" },
        { "label": "耳机", "value": "headphones" },
        { "label": "语音", "value": "record_voice_over" },
        { "label": "图片", "value": "image" },
        { "label": "相机", "value": "photo_camera" },
        { "label": "调色板", "value": "palette" },
        { "label": "计算器", "value": "calculate" },
        { "label": "函数", "value": "functions" },
        { "label": "百分比", "value": "percent" }
    ]
    readonly property var commandKinds: [
        { "label": "PowerShell", "value": "powershell" },
        { "label": "Bash", "value": "bash" },
        { "label": "Batch 脚本", "value": "batch" },
        { "label": "Python", "value": "python" }
    ]
    readonly property real overlayWidth: Overlay.overlay ? Overlay.overlay.width : 1100
    readonly property real overlayHeight: Overlay.overlay ? Overlay.overlay.height : 740
    readonly property real normalWidth: Math.min(740, overlayWidth - 64)
    readonly property real normalHeight: Math.min(640, overlayHeight - 64)
    readonly property real expandedWidth: Math.min(1160, overlayWidth - 48)
    readonly property real expandedHeight: Math.min(820, overlayHeight - 48)
    width: Math.round(normalWidth + (expandedWidth - normalWidth) * expandProgress)
    height: Math.round(normalHeight + (expandedHeight - normalHeight) * expandProgress)
    modal: true
    padding: 0
    closePolicy: Popup.NoAutoClose

    function kindIndex(value) {
        var choices = commandKinds
        for (var index = 0; index < choices.length; index++) {
            if (choices[index].value === value)
                return index
        }
        return 0
    }

    function refreshTemplatePreview() {
        templatePreviewTimer.stop()
        if (!root.controller || typeof root.controller.previewCommandTemplate !== "function")
            return
        const preview = root.controller.previewCommandTemplate(commandArea.text)
        templatePreviewParameters = preview.parameters || []
        templatePreviewResult = preview.result || ""
        templatePreviewError = preview.error || ""
    }

    function parameterChipText(parameter) {
        let text = (parameterTypeLabels[parameter.kind] || parameter.kind) + " · " + parameter.label
        if (parameter.options && parameter.options.length > 0)
            text += " (" + parameter.options.length + "项)"
        else if (parameter.default !== undefined && parameter.default !== null && String(parameter.default).length > 0)
            text += " [" + (parameter.kind === "secret" ? "••••" : String(parameter.default)) + "]"
        return text
    }

    function insertParameterSnippet(entry) {
        const pos = commandArea.selectionStart
        const selection = commandArea.selectedText
        let snippet = entry.snippet
        if (selection.length && !/[{}\r\n]/.test(selection))
            snippet = snippet.replace(/:(?:默认值|默认内容|1|1\.0|true)(?=})/, () => ":" + selection)
        scriptEditor.replaceSelection(snippet)
        insertParamPopup.close()
        commandArea.forceActiveFocus()
        const start = pos + snippet.indexOf("${") + 2
        commandArea.select(start, start + entry.name.length)
    }

    function extractSelectionToParameter() {
        const selection = commandArea.selectedText
        if (!selection.length)
            return
        const pos = commandArea.selectionStart
        const safe = !/[{}]/.test(selection)
        const snippet = safe ? "${参数名" + (/[\r\n]/.test(selection) ? "@multiline" : "")
            + ":" + selection + "}" : "${参数名}"
        scriptEditor.replaceSelection(snippet)
        commandArea.forceActiveFocus()
        commandArea.select(pos + 2, pos + 5)
    }

    function resetEditorPresentation() {
        expandedEditor = false
        expandProgress = Qt.binding(() => root.expandedEditor ? 1 : 0)
        stopSyncProgress = Qt.binding(() => root.externalEditActive ? 1 : 0)
        scriptEditor.findBarOpen = false
    }

    function openForCreate(command, kind) {
        if (visible)
            return
        saveError = ""
        editingToolId = ""
        resetEditorPresentation()
        editMode = false
        titleField.text = ""
        descriptionField.text = ""
        kindBox.currentIndex = kindIndex(kind || "powershell")
        commandArea.text = command || ""
        templatePreviewExpanded = false
        refreshTemplatePreview()
        selectedIcon = "terminal"
        androidModeBox.currentIndex = 0
        captureSnapshot()
        open()
        titleField.forceActiveFocus()
    }

    function openForEdit(toolId) {
        if (visible)
            return
        saveError = ""
        editingToolId = (toolId && String(toolId).length > 0) ? String(toolId)
            : (controller && controller.selectedTool && controller.selectedTool.id
               ? String(controller.selectedTool.id) : "")
        resetEditorPresentation()
        var tool = (editingToolId.length > 0
                    && typeof controller.toolData === "function")
            ? controller.toolData(editingToolId) : controller.selectedTool
        editMode = true
        titleField.text = tool.title || ""
        descriptionField.text = tool.description || ""
        selectedIcon = tool.presentation && tool.presentation.icon
                       ? tool.presentation.icon : "terminal"
        kindBox.currentIndex = kindIndex(tool.executor ? tool.executor.kind : "powershell")
        var executor = tool.executor || {}
        androidModeBox.currentIndex = Math.max(0, ["auto", "use", "none"].indexOf(
                                                  executor.android_device_mode || "auto"))
        var scriptParts = []
        if (executor.command)
            scriptParts.push(executor.command)
        if (executor.args) {
            for (var index = 0; index < executor.args.length; index++)
                scriptParts.push(executor.args[index])
        }
        commandArea.text = scriptParts.join(" ")
        templatePreviewExpanded = false
        refreshTemplatePreview()
        captureSnapshot()
        open()
        commandArea.forceActiveFocus()
    }

    function submit() {
        if (closing)
            return
        saveError = ""
        try {
            // Edit mode pins the exact toolId captured in openForEdit; the
            // fallback keeps QML mock controllers without saveTool working.
            var saved = editMode
                ? (editingToolId.length > 0 && typeof controller.saveTool === "function"
                   ? controller.saveTool(editingToolId, titleField.text,
                                         descriptionField.text, kindBox.currentValue,
                                         commandArea.text, selectedIcon,
                                         androidModeBox.currentValue)
                   : controller.saveSelected(titleField.text, descriptionField.text,
                                             kindBox.currentValue, commandArea.text,
                                             selectedIcon, androidModeBox.currentValue))
                : controller.createCommand(titleField.text, descriptionField.text,
                                           kindBox.currentValue, commandArea.text,
                                           selectedIcon, androidModeBox.currentValue)
            if (saved) {
                captureSnapshot()
                close()
            }
            else if (!saveError)
                saveError = editMode ? "保存失败，请检查脚本内容后重试。"
                                     : "创建失败，请检查脚本内容后重试。"
        } catch (error) {
            saveError = (editMode ? "保存失败：" : "创建失败：") + String(error)
        }
    }

    Connections {
        target: root.controller && root.controller.commandSaveFailed !== undefined
            ? root.controller : null
        function onCommandSaveFailed(message) { root.saveError = message }
    }

    Timer {
        id: templatePreviewTimer
        interval: 300
        onTriggered: root.refreshTemplatePreview()
    }
    Timer {
        id: detectionTimer
        interval: 350
        onTriggered: root.androidDetectionText = root.controller.previewAndroidDetection(
            kindBox.currentValue || "powershell", commandArea.text,
            androidModeBox.currentValue || "auto")
    }
    Connections {
        target: commandArea
        function onTextChanged() { detectionTimer.restart() }
    }
    Connections {
        target: kindBox
        function onCurrentValueChanged() { detectionTimer.restart() }
    }
    Connections {
        target: androidModeBox
        function onCurrentValueChanged() { detectionTimer.restart() }
    }

    AppDialog {
        id: discardConfirm
        objectName: "commandEditorDiscardConfirm"
        animatePresentation: true
        property bool resumeEditing: false
        width: Math.min(400, root.width - 32)
        closePolicy: Popup.CloseOnEscape
        onAboutToShow: resumeEditing = false
        onClosed: {
            if (resumeEditing && root.visible && !root.closing)
                commandArea.forceActiveFocus()
        }
        contentItem: ColumnLayout {
            spacing: 16
            Text {
                Layout.fillWidth: true
                text: "当前脚本有未保存修改，确定放弃吗？"
                wrapMode: Text.Wrap
                color: _visualPalette.textPrimary
                font.pixelSize: Theme.fontBody
            }
            RowLayout {
                Layout.alignment: Qt.AlignRight
                DialogActionButton {
                    objectName: "commandEditorKeepEditingButton"
                    text: "继续编辑"
                    tonal: true
                    onClicked: {
                        if (discardConfirm.closing)
                            return
                        discardConfirm.resumeEditing = true
                        discardConfirm.close()
                    }
                }
                DialogActionButton {
                    objectName: "commandEditorConfirmDiscardButton"
                    text: "放弃修改"
                    primaryAction: true
                    onClicked: {
                        if (discardConfirm.closing)
                            return
                        discardConfirm.close()
                        root.close()
                    }
                }
            }
        }
    }

    contentItem: ColumnLayout {
        spacing: 0

        Item {
            id: dialogHeader
            objectName: "commandEditorHeader"
            Layout.fillWidth: true
            Layout.preferredHeight: headerContent.implicitHeight + root.contentInset + Theme.space8
            RowLayout {
                id: headerContent
                objectName: "commandEditorHeaderContent"
                anchors.fill: parent
                anchors.margins: root.contentInset
                anchors.bottomMargin: Theme.space8
                spacing: 14
                DialogHeading {
                    id: editorHeading
                    objectName: "commandEditorHeading"
                    Layout.fillWidth: true
                    title: root.editMode ? "编辑脚本" : "新建脚本"
                    description: "命令和脚本内容将保存在本地配置中"
                    iconName: root.editMode ? "edit_note" : "add_circle"
                }
                PrimaryButton {
                    Layout.preferredWidth: 36
                    Layout.preferredHeight: 36
                    compact: true
                    text: "关闭"
                    iconName: "close"
                    glyphSize: 20
                    tonal: true
                    foregroundColor: _visualPalette.textSecondary
                    border.width: 0
                    radius: height / 2
                    color: hovered ? _visualPalette.surfaceContainerHigh : "transparent"
                    onClicked: root.requestClose()
                }
            }
        }

        DesktopScrollView {
            id: formScroll
            objectName: "commandEditorFormScroll"
            Layout.fillWidth: true
            Layout.fillHeight: true
            contentWidth: availableWidth
            clip: true
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            ScrollBar.vertical.policy: ScrollBar.AsNeeded

            Item {
                id: formBody
                width: formScroll.availableWidth
                readonly property int sectionGap: 10
                implicitHeight: previewCard.y + previewCard.height + sectionGap
                height: implicitHeight

                Item {
                    id: metadataSection
                    objectName: "commandEditorMetadataSection"
                    width: parent.width
                    readonly property real expandedFormHeight: metadataFields.implicitHeight + 2
                    height: Math.round(expandedFormHeight * (1 - root.expandProgress))
                    visible: root.expandProgress < 1
                    enabled: !root.expandedEditor && root.expandProgress === 0
                    opacity: 1 - root.expandProgress
                    clip: true

                    ColumnLayout {
                        id: metadataFields
                        objectName: "commandEditorMetadataFields"
                        anchors.left: parent.left
                        // The fields keep their compact wrapping while their viewport collapses.
                        width: Math.min(parent.width, root.normalWidth)
                        y: 2
                        transform: Translate { y: -14 * root.expandProgress }
                        spacing: 10

                        GridLayout {
                            Layout.fillWidth: true
                            Layout.leftMargin: root.contentInset
                            Layout.rightMargin: root.contentInset
                            columns: width < 560 ? 1 : 2
                            columnSpacing: 12
                            rowSpacing: 8

                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.preferredWidth: 440
                                spacing: 4
                                Text { text: "命令名称"; color: _visualPalette.textPrimary; font.pixelSize: Theme.fontLabel; font.weight: Font.DemiBold }
                                AppTextField {
                                    id: titleField
                                    objectName: "commandEditorTitleField"
                                    FilePathDropArea { target: titleField }
                                    AppTextEditMenu { target: titleField }
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 38
                                    leftPadding: iconButton.x + iconButton.width + Theme.space8
                                    rightPadding: 15
                                    placeholderText: "例如：打开系统设置"
                                    color: _visualPalette.textPrimary
                                    background: Rectangle {
                                        radius: Theme.radiusSmall
                                        color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainer
                                        GlassSurface { anchors.fill: parent; cornerRadius: parent.radius; tintColor: _visualPalette.surfaceContainer; z: -0.5 }
                                        border.color: titleField.activeFocus || iconPopup.opened
                                                      ? _visualPalette.primary : _visualPalette.outlineVariant
                                        border.width: titleField.activeFocus || iconPopup.opened ? 2 : 1
                                    }

                                    PrimaryButton {
                                        id: iconButton
                                        objectName: "commandEditorIconButton"
                                        anchors.left: parent.left
                                        anchors.leftMargin: 6
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: Math.max(0, Math.min(28, titleField.height - 10))
                                        height: width
                                        clip: true
                                        compact: true
                                        text: "点击选择命令图标"
                                        iconName: root.selectedIcon
                                        glyphSize: 20
                                        tonal: true
                                        foregroundColor: _visualPalette.primary
                                        border.width: 0
                                        radius: Theme.radiusSmall
                                        z: 201
                                        color: hovered || iconPopup.visible
                                               ? _visualPalette.primaryContainer : _visualPalette.surfaceContainerLow
                                        onClicked: iconPresentation.openFromPointer()

                                        Popup {
                                            id: iconPopup
                                            objectName: "commandEditorIconPopup"
                                            x: -5
                                            y: iconButton.height + 8
                                            width: Math.min(300, root.width - 44)
                                            height: 214
                                            padding: Theme.space8
                                            closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
                                            transformOrigin: Popup.TopLeft
                                            enter: iconPresentation.enter
                                            PopupPresentation {
                                                id: iconPresentation
                                                popup: iconPopup
                                            }

                                            background: AppPopupSurface { }

                                            contentItem: GridView {
                                                cellWidth: 52
                                                cellHeight: 48
                                                model: root.commandIcons
                                                clip: true
                                                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                                                delegate: Item {
                                                    id: iconChoice
                                                    required property var modelData
                                                    width: 44
                                                    height: 40
                                                    HoverTips {
                                                        hovered: iconMouse.containsMouse
                                                        activationSource: iconMouse
                                                        text: iconChoice.modelData.label
                                                        background: Rectangle {
                                                            anchors.fill: parent
                                                            radius: Theme.radiusSmall
                                                            color: root.selectedIcon === modelData.value
                                                                   ? _visualPalette.primaryContainer
                                                                   : (iconMouse.containsMouse
                                                                      ? _visualPalette.surfaceContainerHigh : "transparent")
                                                        }
                                                        foreground: MaterialIcon {
                                                            anchors.fill: parent
                                                            icon: iconChoice.modelData.value
                                                            iconSize: 24
                                                            color: root.selectedIcon === iconChoice.modelData.value
                                                                   ? _visualPalette.primary : _visualPalette.textSecondary
                                                        }
                                                    }

                                                    MouseArea {
                                                        id: iconMouse
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: {
                                                            root.selectedIcon = iconChoice.modelData.value
                                                            iconPopup.close()
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.preferredWidth: 220
                                spacing: 4
                                Text { text: "运行方式"; color: _visualPalette.textPrimary; font.pixelSize: Theme.fontLabel; font.weight: Font.DemiBold }
                                AppComboBox {
                                    id: kindBox
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 38
                                    model: root.commandKinds
                                    textRole: "label"
                                    valueRole: "value"
                                    leftPadding: 14
                                    background: Rectangle {
                                        radius: Theme.radiusSmall
                                        color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainer
                                        GlassSurface { anchors.fill: parent; cornerRadius: parent.radius; tintColor: _visualPalette.surfaceContainer; z: -0.5 }
                                        border.color: kindBox.activeFocus ? _visualPalette.primary : _visualPalette.outlineVariant
                                        border.width: kindBox.activeFocus ? 2 : 1
                                    }
                                }
                            }
                        }


                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.leftMargin: root.contentInset
                            Layout.rightMargin: root.contentInset
                            spacing: 4
                            Text { text: "功能说明"; color: _visualPalette.textPrimary; font.pixelSize: Theme.fontLabel; font.weight: Font.DemiBold }
                            AppTextField {
                                id: descriptionField
                                FilePathDropArea { target: descriptionField }
                                AppTextEditMenu { target: descriptionField }
                                Layout.fillWidth: true
                                Layout.preferredHeight: 38
                                leftPadding: 15
                                rightPadding: 15
                                topPadding: 8
                                bottomPadding: 8
                                placeholderText: "简要说明命令用途"
                                wrapMode: TextEdit.Wrap
                                color: _visualPalette.textPrimary
                                background: Rectangle {
                                    radius: Theme.radiusSmall
                                    color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainer
                                    GlassSurface { anchors.fill: parent; cornerRadius: parent.radius; tintColor: _visualPalette.surfaceContainer; z: -0.5 }
                                    border.color: descriptionField.activeFocus ? _visualPalette.primary : _visualPalette.outlineVariant
                                    border.width: descriptionField.activeFocus ? 2 : 1
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.leftMargin: root.contentInset
                            Layout.rightMargin: root.contentInset
                            spacing: 10
                            Text {
                                text: "Android 设备"
                                color: _visualPalette.textPrimary
                                font.pixelSize: Theme.fontLabel
                            }
                            AppComboBox {
                                id: androidModeBox
                                objectName: "androidDeviceModeBox"
                                Layout.preferredWidth: 150
                                Layout.preferredHeight: 36
                                leftPadding: 8
                                rightPadding: 24
                                model: root.androidModes
                                textRole: "label"
                                valueRole: "value"
                                background: Rectangle {
                                    radius: Theme.radiusSmall
                                    color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainer
                                    GlassSurface { anchors.fill: parent; cornerRadius: parent.radius; tintColor: _visualPalette.surfaceContainer; z: -0.5 }
                                    border.color: androidModeBox.activeFocus ? _visualPalette.primary : _visualPalette.outlineVariant
                                    border.width: androidModeBox.activeFocus ? 2 : 1
                                }
                            }
                            Text {
                                Layout.fillWidth: true
                                text: root.androidDetectionText
                                color: _visualPalette.textSecondary
                                font.pixelSize: Theme.fontSupporting
                                wrapMode: Text.WordWrap
                            }
                        }
                    }
                }

                Rectangle {
                    id: codePanel
                    objectName: "commandEditorCodePanel"
                    x: root.contentInset
                    width: parent.width - 2 * x
                    // Position all three sections from the same frame's progress.
                    // A deferred layout pass can otherwise leave the preview one resize behind.
                    y: metadataSection.height + Math.round(formBody.sectionGap * (1 - root.expandProgress)
                        + root.expandedCodeTopMargin * root.expandProgress)
                    readonly property real reservedHeight: dialogHeader.height + footerBar.height + divider.height
                        + (errorLabel.visible ? errorLabel.height + errorLabel.Layout.topMargin + errorLabel.Layout.bottomMargin : 0)
                        + formScroll.topPadding + formScroll.bottomPadding + previewCard.height + 2 * formBody.sectionGap
                    readonly property real normalEditorHeight: Math.max(200, Math.min(230,
                        root.normalHeight - reservedHeight - metadataSection.expandedFormHeight
                        - formBody.sectionGap))
                    readonly property real expandedEditorHeight: Math.max(240,
                        root.expandedHeight - reservedHeight - root.expandedCodeTopMargin)
                    height: Math.round(normalEditorHeight + (expandedEditorHeight - normalEditorHeight) * root.expandProgress)
                        + (scriptEditor.findBarOpen ? (scriptEditor.replaceExpanded ? 72 : 38) : 0)
                    radius: Theme.radiusMedium
                    color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainerLow
                    GlassSurface { anchors.fill: parent; cornerRadius: parent.radius; tintColor: _visualPalette.surfaceContainerLow; z: -0.5 }
                    border.color: _visualPalette.outlineVariant
                    border.width: 1
                    clip: true

                    ColumnLayout {
                        anchors.fill: parent
                        spacing: 0

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 40
                            Layout.leftMargin: 14
                            Layout.rightMargin: 12
                            spacing: Theme.space8

                            Text {
                                text: "脚本内容"
                                color: _visualPalette.primary
                                font.pixelSize: Theme.fontSupporting
                                font.weight: Font.DemiBold
                            }
                            Text {
                                Layout.fillWidth: true
                                horizontalAlignment: Text.AlignRight
                                elide: Text.ElideRight
                                text: "参数格式：${名称@类型:默认值}"
                                color: _visualPalette.textSecondary
                                font.pixelSize: Theme.fontMicro
                            }
                            EditorToolbarButton {
                                objectName: "commandEditorExpandButton"
                                text: root.expandedEditor ? "退出全屏" : "全屏编辑"
                                iconName: root.expandedEditor ? "fullscreen_exit" : "fullscreen"
                                onClicked: root.toggleExpandedEditor()
                            }
                            EditorToolbarButton {
                                objectName: "commandEditorExternalEditButton"
                                enabled: root.editorController !== null
                                text: "外部编辑"
                                iconName: "open_in_new"
                                onClicked: root.editorController.openInExternalEditor(commandArea.text,
                                    kindBox.currentValue || "powershell", titleField.text)
                            }
                            RowLayout {
                                Layout.alignment: Qt.AlignVCenter
                                Layout.fillWidth: false
                                spacing: 0

                                EditorToolbarButton {
                                    id: insertParamButton
                                    objectName: "commandEditorInsertParamButton"
                                    text: "插入参数"
                                    iconName: "add_circle"
                                    onClicked: snippetPresentation.openFromPointer()

                                    Popup {
                                        id: insertParamPopup
                                        objectName: "commandEditorInsertParamPopup"
                                        x: insertParamButton.width - width
                                        y: insertParamButton.height + 4
                                        width: Math.min(350, root.width - 48)
                                        height: Math.min(11 * 36 + 12, 300)
                                        padding: 6
                                        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
                                        transformOrigin: Popup.TopRight
                                        enter: snippetPresentation.enter
                                        PopupPresentation {
                                            id: snippetPresentation
                                            popup: insertParamPopup
                                        }
                                        background: AppPopupSurface {}
                                        contentItem: ListView {
                                            clip: true
                                            model: root.parameterSnippets
                                            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                                            delegate: ItemDelegate {
                                                required property var modelData
                                                required property int index
                                                objectName: "commandEditorSnippet_" + index
                                                width: ListView.view.width
                                                height: 36
                                                onClicked: root.insertParameterSnippet(modelData)
                                                contentItem: RowLayout {
                                                    Text {
                                                        text: modelData.label
                                                        font.pixelSize: Theme.fontCaption
                                                        color: _visualPalette.textPrimary
                                                    }
                                                    Text {
                                                        Layout.fillWidth: true
                                                        text: modelData.snippet.replace(/\n/g, " ")
                                                        font.family: "Cascadia Mono"
                                                        font.pixelSize: Theme.fontSmall
                                                        color: _visualPalette.textSecondary
                                                        elide: Text.ElideRight
                                                    }
                                                }
                                                background: Rectangle {
                                                    radius: Theme.radiusSmall
                                                    color: parent.hovered ? _visualPalette.primaryContainer : "transparent"
                                                }
                                            }
                                        }
                                    }
                                }

                                Item {
                                    id: stopExternalSlot
                                    objectName: "commandEditorStopExternalSlot"
                                    readonly property real targetWidth: Math.ceil(stopExternalButton.implicitWidth) + Theme.space8
                                    Layout.preferredWidth: Math.round(targetWidth * root.stopSyncSlotProgress)
                                    Layout.preferredHeight: 28
                                    visible: root.stopSyncSlotProgress > 0 || root.externalEditActive
                                    clip: true

                                    EditorToolbarButton {
                                        id: stopExternalButton
                                        objectName: "commandEditorStopExternalButton"
                                        x: Theme.space8
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: Math.ceil(implicitWidth)
                                        height: implicitHeight
                                        visible: opacity > 0
                                        enabled: root.externalEditActive && visible
                                        text: "停止同步"
                                        iconName: "stop"
                                        opacity: stopExternalSlot.width >= stopExternalSlot.targetWidth
                                            ? root.stopSyncButtonOpacity : 0
                                        onClicked: root.editorController.stopExternalEdit()
                                    }
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: _visualPalette.outlineVariant
                        }

                        Item {
                            objectName: "commandEditorExternalBanner"
                            Layout.fillWidth: true
                            Layout.preferredHeight: Math.round(26 * root.stopSyncProgress)
                            visible: root.stopSyncProgress > 0.001 || root.externalEditActive
                            opacity: root.stopSyncProgress
                            clip: true

                            RowLayout {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                anchors.verticalCenter: parent.verticalCenter
                                height: 26
                                MaterialIcon {
                                    icon: "sync"
                                    iconSize: 15
                                    color: _visualPalette.textSecondary
                                }
                                Text {
                                    Layout.fillWidth: true
                                    objectName: "commandEditorExternalStatusText"
                                    text: root.externalEditStatus || root.lastExternalEditStatus
                                    color: _visualPalette.textSecondary
                                    font.pixelSize: Theme.fontCaption
                                    elide: Text.ElideRight
                                }
                            }
                        }

                        ScriptCodeEditor {
                            id: scriptEditor
                            objectName: "commandEditorScriptEditor"
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.margins: 6
                            language: kindBox.currentValue || "powershell"
                            editorController: root.editorController
                            holdDocumentGeometry: expandAnimation.running && !root.closing
                            onSaveRequested: root.submit()
                            onExtractParameterRequested: root.extractSelectionToParameter()
                            onExternalContentReceived: {
                                root.refreshTemplatePreview()
                                detectionTimer.restart()
                            }
                            onTextChanged: templatePreviewTimer.restart()
                        }
                    }
                }
                Rectangle {
                    id: previewCard
                    objectName: "commandEditorTemplatePreview"
                    x: codePanel.x
                    y: codePanel.y + codePanel.height + formBody.sectionGap
                    width: codePanel.width
                    height: previewContent.implicitHeight + 16
                    radius: Theme.radiusMedium
                    color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainer
                    GlassSurface { anchors.fill: parent; cornerRadius: parent.radius; tintColor: _visualPalette.surfaceContainer; z: -0.5 }
                    ColumnLayout {
                        id: previewContent
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 6
                        RowLayout {
                            Layout.fillWidth: true
                            visible: root.templatePreviewError.length > 0 || root.templatePreviewParameters.length === 0
                            MaterialIcon {
                                icon: root.templatePreviewError.length > 0 ? "error" : "info"
                                iconSize: 18
                                color: root.templatePreviewError.length > 0 ? _visualPalette.errorColor : _visualPalette.textSecondary
                            }
                            Text {
                                objectName: "commandEditorPreviewMessage"
                                Layout.fillWidth: true
                                text: root.templatePreviewError || "未检测到参数占位符"
                                color: root.templatePreviewError.length > 0 ? _visualPalette.errorColor : _visualPalette.textSecondary
                                font.pixelSize: Theme.fontCaption
                                wrapMode: Text.Wrap
                            }
                        }
                        Flow {
                            id: parameterChips
                            objectName: "commandEditorParameterChips"
                            Layout.fillWidth: true
                            visible: root.templatePreviewParameters.length > 0
                            spacing: Theme.space4
                            Repeater {
                                model: root.templatePreviewParameters
                                Rectangle {
                                    required property var modelData
                                    objectName: "commandEditorParameterChip"
                                    width: Math.min(parameterChips.width, chipLabel.implicitWidth + 16)
                                    height: 25
                                    radius: Theme.radiusSmall
                                    color: chipMouse.containsMouse ? _visualPalette.primaryContainerHover : _visualPalette.primaryContainer
                                    Text {
                                        id: chipLabel
                                        anchors.fill: parent
                                        anchors.margins: 4
                                        verticalAlignment: Text.AlignVCenter
                                        horizontalAlignment: Text.AlignHCenter
                                        text: root.parameterChipText(modelData)
                                        color: _visualPalette.primaryText
                                        font.pixelSize: Theme.fontCaption
                                        elide: Text.ElideRight
                                    }
                                    MouseArea {
                                        id: chipMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: scriptEditor.jumpToParameter(modelData.id)
                                    }
                                }
                            }
                        }
                        PrimaryButton {
                            objectName: "commandEditorPreviewResultToggle"
                            visible: parameterChips.visible
                            Layout.preferredHeight: 28
                            text: "预览替换结果"
                            iconName: root.templatePreviewExpanded ? "expand_less" : "expand_more"
                            tonal: true
                            glyphSize: 16
                            labelFontSize: Theme.fontCaption
                            onClicked: root.templatePreviewExpanded = !root.templatePreviewExpanded
                        }
                        DesktopScrollView {
                            id: resultScroll
                            Layout.fillWidth: true
                            Layout.preferredHeight: Math.min(120, Math.max(36, renderedCommand.implicitHeight))
                            visible: parameterChips.visible && root.templatePreviewExpanded
                            clip: true
                            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                            ScrollBar.vertical.policy: ScrollBar.AsNeeded
                            TextArea {
                                id: renderedCommand
                                objectName: "commandEditorRenderedResult"
                                width: resultScroll.availableWidth
                                text: root.templatePreviewResult
                                readOnly: true
                                selectByMouse: true
                                textFormat: TextEdit.PlainText
                                wrapMode: TextEdit.WrapAnywhere
                                color: _visualPalette.textPrimary
                                font.family: "Cascadia Mono"
                                font.pixelSize: Theme.fontCaption
                                background: null
                            }
                        }
                    }
                }

            }
        }

        Text {
            id: errorLabel
            objectName: "commandEditorSaveError"
            Layout.fillWidth: true
            Layout.leftMargin: root.contentInset
            Layout.rightMargin: root.contentInset
            Layout.topMargin: 4
            Layout.bottomMargin: 4
            visible: root.saveError.length > 0
            text: root.saveError
            color: _visualPalette.errorColor
            font.pixelSize: Theme.fontBody
            wrapMode: Text.Wrap
        }

        Rectangle { id: divider; Layout.fillWidth: true; implicitHeight: 1; color: _visualPalette.outlineVariant }
        Item {
            id: footerBar
            Layout.fillWidth: true
            Layout.preferredHeight: footerActions.implicitHeight + root.contentInset + Theme.space8
            RowLayout {
                id: footerActions
                objectName: "commandEditorFooterActions"
                anchors.fill: parent
                anchors.margins: root.contentInset
                anchors.topMargin: Theme.space8
                spacing: 10

                Item { Layout.fillWidth: true }
                DialogActionButton {
                    implicitWidth: 96
                    implicitHeight: 36
                    text: "取消"
                    tonal: true
                    iconName: "close"
                    onClicked: root.requestClose()
                }
                DialogActionButton {
                    implicitWidth: 112
                    implicitHeight: 36
                    primaryAction: true
                    text: root.editMode ? "保存" : "创建"
                    iconName: root.editMode ? "save" : "add"
                    onClicked: root.submit()
                }
            }
        }
    }
}
