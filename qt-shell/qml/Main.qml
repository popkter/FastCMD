import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import "components"
import "theme"

ApplicationWindow {
    id: window
    minimumWidth: Theme.windowMinimumWidth
    minimumHeight: Theme.windowMinimumHeight
    width: Theme.windowDefaultWidth
    height: Theme.windowDefaultHeight
    visible: false
    title: "FastCmd"
    flags: Qt.Window | Qt.WindowTitleHint | Qt.WindowSystemMenuHint
        | Qt.WindowMinMaxButtonsHint | Qt.WindowCloseButtonHint
    readonly property bool customTitleBar: Qt.platform.os === "windows"
    property var chromeController: null
    property int captionHovered: -1
    property int captionPressed: -1
    property rect titleBarActionsRect: Qt.rect(0, 0, 0, 0)
    property rect titleBarDeviceRect: Qt.rect(0, 0, 0, 0)
    property bool modernCaptionControls: true
    readonly property int captionControlWidth: Theme.captionControlWidth
    readonly property color chromeBackgroundColor: Theme.chromeBackground
    readonly property color chromeForegroundColor: Theme.chromeForeground
    readonly property bool drawWindowBorder: !Theme.glassMode
    readonly property bool glassEnabled: Theme.glassMode
    readonly property Item popupBackgroundSource: pageContent
    readonly property bool glassBackgroundReady: desktopBackground.ready
    readonly property bool systemBackdropTinted: desktopBackground.drawBackground
    DesktopBackground { id: desktopBackground; hostWindow: window; anchors.fill: parent; z: -10 }
    property real nativeTitleBarHeight: 0
    readonly property real titleBarHeight: customTitleBar ? Theme.navigationRailWidth
        : Math.max(Theme.navigationRailWidth, nativeTitleBarHeight)
    readonly property real titleBarContentInset: customTitleBar ? titleBarHeight
        : titleBarHeight - nativeTitleBarHeight
    color: glassEnabled && desktopBackground.ready ? "transparent" : chromeBackgroundColor
    palette.window: glassEnabled && desktopBackground.ready ? "transparent" : chromeBackgroundColor
    palette.windowText: Theme.textPrimary
    palette.base: Theme.surfaceContainerLow
    palette.text: Theme.textPrimary
    palette.button: Theme.surfaceContainer
    palette.buttonText: Theme.textPrimary
    palette.highlight: Theme.primary
    palette.highlightedText: Theme.primaryForeground
    palette.placeholderText: Theme.textSecondary
    palette.toolTipBase: Qt.alpha(Theme.popupSurface, 1)
    palette.toolTipText: Theme.textPrimary

    function refreshTheme() {
        const themeId = settingsController.themeStyle
        ThemeConfig.applyThemeJson(themeId, settingsController.darkTheme,
                                   settingsController.themeConfigJson(themeId))
    }

    Connections {
        target: settingsController
        function onThemeStyleChanged() { window.refreshTheme() }
        function onDarkThemeChanged() { window.refreshTheme() }
        function onThemeStylesChanged() { window.refreshTheme() }
        function onNavMergedChanged() {
            if (!settingsController.navMerged && window.workspaceSelected) {
                window.restorePageFromWorkspace()
            } else if (settingsController.navMerged
                       && (window.developerSelected
                           || (!window.settingsSelected && appController.section === "custom")
                           || window.scrcpyPageActive)) {
                window.openWorkspacePage()
            }
        }
    }

    property var parameterValues: ({})
    property bool workspaceSelected: settingsController.navMerged
    property bool developerSelected: false
    readonly property var videoBackend: typeof videoPreviewController !== "undefined" ? videoPreviewController : null
    property var pendingDroppedVideos: []
    readonly property bool videoSelected: !settingsSelected && !developerSelected && !workspaceSelected
        && appController.section === "preset" && !!appController.selectedTool.executor
        && appController.selectedTool.executor.command === "video_preview"
    onVideoSelectedChanged: if (!videoSelected && videoBackend) videoBackend.pause()
    ApplicationVideoDropArea {
        parent: Overlay.overlay
        controller: window.videoBackend
        hitTestRoot: window.contentItem
        onVideoDropped: urls => {
            if (window.videoBackend && window.videoBackend.mediaAvailable === false) {
                window.pendingDroppedVideos = urls
                ffmpegPluginDialog.open()
                return
            }
            window.openPresetTool("preset.video_preview")
            window.videoBackend.openDroppedFiles(urls)
        }
    }
    property bool settingsSelected: false
    property bool terminalEnablePending: false
    property bool terminalOpenPending: false
    property bool updateDialogPending: false
    readonly property string updateNavLabel: {
        switch (updateController.state) {
        case "available": return "有新版本可用"
        case "downloading": return "下载更新 " + updateController.downloadProgress + "%"
        case "downloaded": return "更新已准备好"
        default: return ""
        }
    }
    readonly property bool compactContentActions: width < 760
    readonly property bool compactHeight: height < 620
    readonly property bool scrcpySelected:
        appController.selectedTool.workspace === "scrcpy"
    readonly property bool scrcpyPageActive: !settingsSelected && !developerSelected && !workspaceSelected
        && appController.section === "preset" && scrcpySelected
    readonly property bool modalDialogVisible:
        titleBar.systemMenuVisible || executionCapacityDialog.visible
        || customScriptImportDialog.visible
        || powershellPluginDialog.visible
        || ffmpegPluginDialog.visible
        || (updateDialogLoader.item && updateDialogLoader.item.visible)
        || (commandEditorDialogLoader.item && commandEditorDialogLoader.item.visible)
        || (deleteCommandDialogLoader.item && deleteCommandDialogLoader.item.visible)
        || (confirmRunDialogLoader.item && confirmRunDialogLoader.item.visible)
        || (pythonDoctorDialogLoader.item && pythonDoctorDialogLoader.item.visible)
        || (userGuideDialogLoader.item && userGuideDialogLoader.item.visible)
    readonly property bool applicationOverlayVisible: modalDialogVisible

    Shortcut {
        sequence: "Ctrl+F"
        context: Qt.WindowShortcut
        autoRepeat: false
        enabled: !window.applicationOverlayVisible
            && !window.workspaceSelected && !window.developerSelected && !window.settingsSelected
            && appController.section === "custom"
        onActivated: customScriptsPage.focusSearch()
    }
    function openWorkspacePage() {
        if (!developerConsoleController.pluginInstalled) {
            window.terminalOpenPending = true
            window.requestTerminalEnable()
        } else {
            developerConsoleController.ensureStarted()
        }
        window.workspaceSelected = true
        window.developerSelected = false
        window.settingsSelected = false
    }

    function openTerminalPage() {
        if (!developerConsoleController.pluginInstalled) {
            window.terminalOpenPending = true
            window.requestTerminalEnable()
            return
        }
        window.workspaceSelected = false
        window.developerSelected = true
        window.settingsSelected = false
        developerConsoleController.ensureStarted()
    }

    function openCustomScriptsPage() {
        appController.navigate("custom")
        window.workspaceSelected = false
        window.developerSelected = false
        window.settingsSelected = false
    }

    function openPresetTool(toolId) {
        appController.selectTool(toolId)
        window.workspaceSelected = false
        window.developerSelected = false
        window.settingsSelected = false
    }

    function canRunScriptInTerminal(tool, command) {
        const kind = tool && tool.executor && tool.executor.kind
            ? String(tool.executor.kind).toLowerCase() : ""
        return developerConsoleController.pluginInstalled
            && (kind === "powershell" || kind === "batch" || kind === "process")
            && command.trim().length > 0 && !/[\r\n]/.test(command)
    }

    function withAndroidSerial(command, serial) {
        const adb = /^adb(?:\.exe)?\s+/i.exec(command)
        if (adb && !/[;&|\n\r]/.test(command) && !/\s-[sde](?:\s|$)/.test(command)) {
            const escaped = serial.replace(/[`"$]/g, "`$&")
            return 'adb -s "' + escaped + '" ' + command.slice(adb[0].length)
        }
        return "& { $__fc_s=$env:ANDROID_SERIAL; $env:ANDROID_SERIAL='" + serial.replace(/'/g, "''")
            + "'; try { " + command + " } finally { if ($null -eq $__fc_s) { "
            + "Remove-Item Env:ANDROID_SERIAL -ErrorAction SilentlyContinue"
            + " } else { $env:ANDROID_SERIAL=$__fc_s } } }"
    }

    function executePaletteScriptInTerminal(tool, values, renderedCommand) {
        if (!tool || !tool.id)
            return
        const command = String(renderedCommand || "")
        if (canRunScriptInTerminal(tool, command)) {
            let cmd = command.trim()
            if (tool.uses_android_device && !tool.android_explicit_target) {
                const serial = androidController.availableDeviceForTool(tool.id)
                if (serial.length > 0) {
                    cmd = window.withAndroidSerial(cmd, serial)
                } else if (tool.requires_android_device) {
                    // The device may have disconnected while awaiting confirmation.
                    customTransferToast.showMessage("请先连接并选择目标 Android 设备", true)
                    return
                }
            }
            developerConsoleController.ensureStarted()
            const written = developerConsoleController.writeInput(cmd + "\r")
            if (written) {
                customTransferToast.showMessage("已在终端运行“" + (tool.title || tool.id) + "”", false)
            } else if (!developerConsoleController.pluginInstalled) {
                customTransferToast.showMessage("终端不可用，请先安装 PowerShell 终端插件", true)
            } else {
                customTransferToast.showMessage("终端写入失败，请检查当前终端会话状态", true)
            }
            return
        }
        const started = appController.runTool(tool.id, values || ({}))
        if (started) {
            customTransferToast.showMessage("已开始运行“" + (tool.title || tool.id) + "”", false)
        } else {
            const status = appController.statusFor(tool.id)
            const reason = status && status !== "就绪" && status !== "运行中" ? status : "请检查设备或脚本配置"
            customTransferToast.showMessage("运行失败：" + reason, true)
        }
    }

    function restorePageFromWorkspace() {
        const target = fusionWorkspace.activeFocusTarget()
        if (target === "custom") {
            window.openCustomScriptsPage()
        } else if (target === "scrcpy") {
            window.openPresetTool("preset.android.scrcpy")
        } else if (developerConsoleController.pluginInstalled) {
            window.openTerminalPage()
        } else {
            window.openCustomScriptsPage()
        }
    }

    function mergeNavigationToWorkspace() {
        const wasMergedTarget = window.developerSelected
            || (!window.settingsSelected && appController.section === "custom")
            || window.scrcpyPageActive
        settingsController.saveNavMerged(true)
        if (wasMergedTarget && !window.workspaceSelected) {
            window.openWorkspacePage()
        }
        customTransferToast.showMessage("已合并为联调工作台", false)
    }

    function unmergeNavigationFromWorkspace() {
        const wasWorkspace = window.workspaceSelected
        settingsController.saveNavMerged(false)
        if (wasWorkspace && window.workspaceSelected) {
            window.restorePageFromWorkspace()
        }
        customTransferToast.showMessage("已拆分为独立页面", false)
    }

    // Workspace action shortcuts (navigation uses Ctrl+digit on the rail)
    Shortcut {
        sequence: "Ctrl+K"
        context: Qt.WindowShortcut
        autoRepeat: false
        enabled: !window.modalDialogVisible
        onActivated: commandPaletteController.toggleFromMainWindow()
    }
    Shortcut {
        sequence: "Ctrl+Shift+R"
        context: Qt.WindowShortcut
        autoRepeat: false
        enabled: !window.applicationOverlayVisible && window.workspaceSelected
        onActivated: fusionWorkspace.toggleOrientation()
    }

    Shortcut {
        sequence: "Ctrl+T"
        context: Qt.WindowShortcut
        autoRepeat: false
        enabled: !window.applicationOverlayVisible
            && (window.developerSelected || window.workspaceSelected) && !window.settingsSelected
            && developerConsoleController.canCreateTerminalTab
        onActivated: developerConsoleController.createTerminalTab()
    }

    function openSettingsDialog() {
        settingsSelected = true
        developerSelected = false
        workspaceSelected = false
    }

    Connections {
        target: androidController
        function onPluginManagementRequested() { window.openSettingsDialog() }
    }

    function openCommandEditorForCreate(command, kind) {
        openPreparedDialog(commandEditorDialogLoader, function(dialog) { dialog.openForCreate(command, kind) })
    }

    function openCommandEditorForEdit(toolId) {
        const id = toolId || appController.selectedTool.id
        openPreparedDialog(commandEditorDialogLoader, function(dialog) { dialog.openForEdit(id) })
    }

    function openDeleteCommandDialog(toolId) {
        const id = toolId || appController.selectedTool.id
        openPreparedDialog(deleteCommandDialogLoader, function(dialog) { dialog.openForTool(id) })
    }

    function openPreparedDialog(loader, callback) {
        if (loader.status === Loader.Ready) {
            Qt.callLater(function() { callback(loader.item) })
        } else {
            loader.pendingOpen = callback
            loader.active = true
        }
    }

    // Incubate common dialogs over idle frames instead of building them on click.
    Timer {
        interval: 350
        running: window.visible && nextDialog < 3
        repeat: true
        property int nextDialog: 0
        onTriggered: {
            const loaders = [commandEditorDialogLoader, deleteCommandDialogLoader, confirmRunDialogLoader]
            loaders[nextDialog++].active = true
        }
    }

    function importCustomScriptFromClipboard() {
        var result = appController.importScriptFromClipboard()
        if (result.status === "duplicate") {
            customScriptImportDialog.openForReplacement(result)
        } else if (result.status === "error") {
            customScriptImportDialog.openForError(
                result.message || "剪贴板内容无法导入")
        } else {
            customTransferToast.showMessage("已导入脚本“" + result.title + "”", false)
        }
    }

    function openConfirmRunDialog(values, callback) {
        const tool = appController.selectedTool
        const id = tool.id, title = tool.title, revision = tool.revision
        const inputs = Object.assign({}, values)
        openPreparedDialog(confirmRunDialogLoader, function(dialog) {
            dialog.openForRun(inputs, callback, id, title, revision)
        })
    }

    function openUserGuideDialog() {
        userGuideDialogLoader.active = true
        Qt.callLater(function () { userGuideDialogLoader.item.open() })
    }

    function queueUpdateDialog() {
        updateDialogPending = true
        updateDialogOpenTimer.start()
    }

    function preparePythonDoctorDialog(callback) {
        pythonDoctorDialogLoader.active = true
        Qt.callLater(function () { callback(pythonDoctorDialogLoader.item) })
    }

    Timer {
        id: updateDialogOpenTimer
        interval: 250
        repeat: true
        onTriggered: {
            if (window.applicationOverlayVisible)
                return
            stop()
            window.updateDialogPending = false
            updateDialogLoader.active = true
            Qt.callLater(function () { updateDialogLoader.item.open() })
        }
    }

    onClosing: function (close) {
        if (trayController.available && !trayController.quitting) {
            close.accepted = false
            window.hide()
            trayController.notify_hidden()
        }
    }

    function syncParameters() {
        var values = {}
        var tool = appController.selectedTool
        var parameters = tool.parameters || []
        for (var i = 0; i < parameters.length; i++)
            values[parameters[i].id] = parameters[i].default
        parameterValues = typeof appController.selectedParameterValues === "function"
            ? Object.assign(values, appController.selectedParameterValues()) : values
    }

    function hideScrcpyWindow() {
        appController.updateScrcpyGeometry(0, 0, 0, 0, false)
    }

    onDeveloperSelectedChanged: {
        if (developerSelected && appController.section === "custom")
            customScriptsPage.closeDrawerImmediately()
    }

    function requestTerminalEnable() {
        if (developerConsoleController.pluginInstalled) {
            settingsController.saveTerminalEnabled(true)
            return
        }
        terminalEnablePending = true
        developerConsoleController.requestTerminalAccess()
    }
    onVisibleChanged: {
        if (!visible && videoBackend) videoBackend.pause()
        if (!visible) {
            if (executionCapacityDialog.visible)
                executionCapacityDialog.close()
            hideScrcpyWindow()
            Qt.callLater(function () { window.releaseResources() })
        }
    }

    Connections {
        target: appController

        function onToolParameterValuesChanged(toolId) {
            if (toolId === appController.selectedTool.id) window.syncParameters()
        }

        function onSelectedToolChanged() {
            window.syncParameters()
        }

        // The palette window hosts the replacement confirmation itself while
        // it is visible; otherwise restore the main window and host it here.
        function onExecutionCapacityRequested(victimTitle, requestedTitle) {
            if (commandPaletteWindow.visible)
                return
            trayController.show_window()
            executionCapacityDialog.openForCapacity(victimTitle, requestedTitle)
        }

        function onExecutionReplacementFailed(message) {
            if (!commandPaletteWindow.visible)
                customTransferToast.showMessage(message, true)
        }

        function onPythonDoctorWarning(message) {
            window.preparePythonDoctorDialog(function (dialog) {
                dialog.message = message
                dialog.packageNames = ""
                dialog.installStatus = ""
                dialog.open()
            })
        }

        function onPythonDoctorInstallSuggestion(packages) {
            window.preparePythonDoctorDialog(function (dialog) {
                dialog.packageNames = packages
            })
        }

        function onPythonDependencyInstallFinished(success, message) {
            window.preparePythonDoctorDialog(function (dialog) {
                dialog.installStatus = message
                if (success)
                    dialog.close()
            })
        }
        function onPythonDependencyInstallStatus(message) {
            window.preparePythonDoctorDialog(function (dialog) {
                dialog.installStatus = message
            })
        }
    }

    Connections {
        target: window.videoBackend
        function onMediaInstallPromptRequested(pendingUrls) {
            if (pendingUrls.length > 0)
                window.pendingDroppedVideos = pendingUrls
            ffmpegPluginDialog.open()
        }
        function onMediaInstallFinished(success, message) {
            if (!success)
                return
            ffmpegPluginDialog.close()
            if (window.pendingDroppedVideos.length > 0) {
                const urls = window.pendingDroppedVideos
                window.pendingDroppedVideos = []
                window.openPresetTool("preset.video_preview")
                window.videoBackend.openDroppedFiles(urls)
            }
        }
    }

    Connections {
        target: developerConsoleController

        function onPluginInstallPromptRequested(version, directory) {
            powershellPluginDialog.open()
        }

        function onPluginInstallFinished(success, message) {
            if (!success)
                return
            powershellPluginDialog.close()
        }

        function onTerminalAccessGranted() {
            if (!window.terminalEnablePending)
                return
            settingsController.saveTerminalEnabled(true)
            window.terminalEnablePending = false
            if (window.terminalOpenPending) {
                window.terminalOpenPending = false
                window.openTerminalPage()
            }
        }
    }

    Connections {
        target: settingsController

        function onTerminalEnabledChanged() {
            if (settingsController.terminalEnabled)
                return
            if (window.developerSelected) {
                window.developerSelected = false
                appController.navigate("custom")
            }
            developerConsoleController.stop()
        }
    }

    Component.onCompleted: {
        refreshTheme()
        // Release the startup bindings. The platform controller fits the full
        // window, including its native frame, to the current screen once.
        window.width = window.width
        window.height = window.height
        syncParameters()
        if (settingsController.terminalEnabled
                && !developerConsoleController.pluginInstalled)
            settingsController.saveTerminalEnabled(false)
        if (!settingsController.userGuideSeen)
            window.openUserGuideDialog()
        if (updateController.state === "downloaded")
            window.queueUpdateDialog()
        else
            updateController.checkForUpdatesAutomatically()
    }

    // Only page content is sampled. Popups live in Overlay outside this tree.
    Item {
        id: pageContent
        objectName: "mainPageBackdrop"
        anchors.fill: parent
        TerminalTabLayoutTransition {
            id: terminalTabLayoutTransition
            controller: developerConsoleController
            active: (window.developerSelected || window.workspaceSelected) && !window.settingsSelected
        }

        WindowTitleBar {
            id: titleBar
            objectName: "windowTitleBar"
            hostWindow: window
            androidBackend: androidController
            selectedScript: appController.selectedTool
            terminalController: developerConsoleController
            tabLayoutTransition: terminalTabLayoutTransition
            createVerticalTab: fromPointer => fusionWorkspace.createTab(fromPointer)
            terminalTabsVisible: !window.settingsSelected
                && (window.developerSelected || (window.workspaceSelected && fusionWorkspace.isPortrait))
            terminalTabsEnabled: !window.applicationOverlayVisible
            workspaceCastActionsVisible: window.workspaceSelected && !window.settingsSelected
            workspaceCastRunning: fusionWorkspace.scrcpyRunning
            workspaceOrientationLocked: fusionWorkspace.orientationLocked
            workspaceSplitX: window.workspaceSelected && fusionWorkspace.isPortrait ? fusionWorkspace.terminalStageOffsetX : 0
            workspaceCastBarWidth: window.workspaceSelected && fusionWorkspace.isPortrait ? fusionWorkspace.castPaneWidth : 0
            altHeld: !!window.chromeController?.altHeld
            onTerminalFocusRequested: Qt.callLater(fusionWorkspace.focusTerminal)
            onWorkspaceToggleOrientationRequested: {
                fusionWorkspace.lastFocusedPane = "scrcpy"
                fusionWorkspace.toggleOrientation()
            }
            onWorkspaceToggleOrientationLockRequested: {
                fusionWorkspace.lastFocusedPane = "scrcpy"
                fusionWorkspace.toggleOrientationLock()
            }
            onWorkspaceToggleCastRequested: fusionWorkspace.toggleCast()
            onToastRequested: function(message, error) { customTransferToast.showMessage(message, error) }
            scriptActionsVisible: !window.settingsSelected && !window.developerSelected && !window.workspaceSelected
                && appController.section === "custom"
            scriptActionsEnabled: !window.applicationOverlayVisible
            scriptSelected: !!appController.selectedTool.id
            scriptEditable: !!appController.selectedTool.editable
            scriptRunning: appController.running
            presetActionsVisible: !window.settingsSelected && !window.developerSelected && !window.workspaceSelected
                && appController.section === "preset" && (window.scrcpySelected || recordingSelected)
            presetActionsEnabled: !window.applicationOverlayVisible
            recordingSelected: !!appController.selectedTool.executor
                && appController.selectedTool.executor.command === "recording"
            presetToolController: appController
            recordingController: presetController
            videoController: window.videoBackend
            videoActionsVisible: window.videoSelected
            onImportRequested: window.importCustomScriptFromClipboard()
            onCreateRequested: window.openCommandEditorForCreate()
            onShareRequested: customScriptsPage.shareSelectedTool()
            onEditRequested: window.openCommandEditorForEdit()
            onDeleteRequested: window.openDeleteCommandDialog()
            onRunRequested: customScriptsPage.runSelectedTool()
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: window.titleBarContentInset
            visible: window.customTitleBar
        }

        RowLayout {
            id: mainContent
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.topMargin: window.titleBarContentInset
            anchors.rightMargin: Theme.space8
            anchors.bottomMargin: Theme.space8
            spacing: 0

            MainNavigationRail {
                id: navigationRail
                Layout.preferredWidth: window.titleBarHeight
                Layout.minimumWidth: window.titleBarHeight
                Layout.maximumWidth: window.titleBarHeight
                Layout.fillHeight: true
                z: 2
                navMerged: settingsController.navMerged
                activePage: window.settingsSelected ? "settings"
                    : window.workspaceSelected ? "workspace"
                    : window.developerSelected ? "terminal"
                    : appController.section === "custom" ? "custom"
                    : appController.selectedTool.id || ""
                presetItems: appController.presetNavigationItems
                updateLabel: window.updateNavLabel
                ctrlHeld: !!window.chromeController?.ctrlHeld
                shortcutsEnabled: !window.applicationOverlayVisible
                pickerOpen: titleBar.devicePopupVisible
                onMergeRequested: window.mergeNavigationToWorkspace()
                onUnmergeRequested: window.unmergeNavigationFromWorkspace()
                onPageRequested: pageId => {
                    if (titleBar.devicePopupVisible)
                        titleBar.closeDevicePopups()
                    switch (pageId) {
                    case "workspace": window.openWorkspacePage(); break
                    case "terminal": window.openTerminalPage(); break
                    case "custom": window.openCustomScriptsPage(); break
                    case "settings": window.openSettingsDialog(); break
                    case "update": window.queueUpdateDialog(); break
                    default: window.openPresetTool(pageId)
                    }
                }
            }

            Rectangle {
                id: workspaceSurface
                objectName: "workspaceSurface"
                Layout.fillWidth: true
                Layout.fillHeight: true
                color: "transparent"
                radius: Theme.radiusMedium
                clip: true

                StackLayout {
                    id: workspacePages
                    anchors.fill: parent
                    currentIndex: window.settingsSelected ? 3
                        : (window.workspaceSelected || window.developerSelected || window.scrcpyPageActive) ? 2
                        : appController.section === "custom" ? 0 : 1

                    CustomScriptsPage {
                        id: customScriptsPage
                        color: "transparent"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        controller: appController
                        androidBackend: androidController
                        parentWindow: window
                        parameterValues: window.parameterValues
                        searchQuery: appController.customScriptSearchQuery
                        compact: window.compactContentActions
                        compactHeight: window.compactHeight
                        overlaysVisible: window.applicationOverlayVisible
                        deviceInTitleBar: window.customTitleBar
                        onSearchEdited: function(query) {
                            appController.setSectionSearchQuery("custom", query)
                        }
                        onCreateRequested: window.openCommandEditorForCreate()
                        onImportRequested: window.importCustomScriptFromClipboard()
                        onEditRequested: window.openCommandEditorForEdit()
                        onDeleteRequested: window.openDeleteCommandDialog()
                        onConfirmRunRequested: function(values) {
                            window.openConfirmRunDialog(values)
                        }
                        onToastRequested: function(message, error) {
                            customTransferToast.showMessage(message, error)
                        }
                    }

                    PresetWorkspace {
                        id: presetWorkspacePage
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        toolController: appController
                        pinnedPresetId: ""
                        utilities: presetController
                        androidBackend: androidController
                        videoBackend: window.videoBackend
                        videoPlaylistAnchor: titleBar.videoPlaylistButton
                        shortcutsEnabled: !window.applicationOverlayVisible
                        compact: window.compactContentActions
                        actionsInTitleBar: window.customTitleBar
                    }

                    FusionWorkspace {
                        id: fusionWorkspace
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        appBackend: appController
                        androidBackend: androidController
                        terminalBackend: developerConsoleController
                        settingsBackend: settingsController
                        parentWindow: window
                        parameterValues: window.parameterValues
                        tabLayoutTransition: terminalTabLayoutTransition
                        tabsInTitleBar: window.customTitleBar
                        actionsInTitleBar: window.customTitleBar
                        altHeld: !!window.chromeController?.altHeld
                        shortcutsEnabled: !window.applicationOverlayVisible
                        overlaysVisible: false
                        paletteOpen: commandPaletteController.visible
                            && !commandPaletteController.backgroundMode
                        projectionPickerVisible: titleBar.deviceOverlayVisible
                            || titleBar.terminalOverlayVisible
                            || navigationRail.hintsVisible
                            || customTransferToast.visible
                            || window.applicationOverlayVisible
                        createTitleBarTab: fromPointer => titleBar.createHorizontalTab(fromPointer)
                        mode: window.workspaceSelected ? "workspace"
                            : window.developerSelected ? "terminal"
                            : window.scrcpyPageActive ? "scrcpy"
                            : ""
                        onCreateScriptRequested: function(command, kind) {
                            window.openCommandEditorForCreate(command, kind)
                        }
                        onToastRequested: function(message, error) {
                            customTransferToast.showMessage(message, error)
                        }
                        onOpenCommandPaletteRequested: commandPaletteController.toggleFromMainWindow()
                    }

                    SettingsPage {
                        id: settingsPage
                        color: "transparent"
                        objectName: "settingsDialog"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        controller: settingsController
                        updateBackend: updateController
                        terminalBackend: developerConsoleController
                        onPluginManageRequested: powershellPluginDialog.open()
                        onTerminalEnableRequested: window.requestTerminalEnable()
                        onUserHelpRequested: window.openUserGuideDialog()
                        onUpdateDialogRequested: window.queueUpdateDialog()
                    }
                }

                RoundedViewportCorners {
                    anchors.fill: parent
                    z: 1
                    // Glass panels already round their own material. A flat cover
                    // cannot match the live desktop at the four viewport corners.
                    visible: !Theme.glassMode
                    cornerRadius: workspaceSurface.radius
                    outsideColor: Theme.chromeBackground
                }
            }

        }
    }

    CommandPaletteWindow {
        id: commandPaletteWindow
        controller: commandPaletteController
        androidBackend: androidController
        terminalPluginInstalled: developerConsoleController.pluginInstalled
        secondaryDialogOpen: window.modalDialogVisible
        onImportRequested: window.importCustomScriptFromClipboard()
        onCreateRequested: window.openCommandEditorForCreate()
        onEditRequested: function(toolId) { window.openCommandEditorForEdit(toolId) }
        onDeleteRequested: function(toolId) { window.openDeleteCommandDialog(toolId) }
        onSendToTerminalRequested: function(tool, values, renderedCommand) {
            if (!window.workspaceSelected && !window.developerSelected) {
                if (settingsController.navMerged)
                    window.openWorkspacePage()
                else
                    window.openTerminalPage()
            } else if (window.settingsSelected) {
                window.settingsSelected = false
            }
            trayController.show_window()
            window.executePaletteScriptInTerminal(tool, values, renderedCommand)
            Qt.callLater(function() { fusionWorkspace.focusTerminal() })
        }
    }

    Connections {
        target: commandPaletteController
        function onShowMainWindowRequested(toolId) {
            if (!window.workspaceSelected) {
                window.openCustomScriptsPage()
                if (toolId)
                    appController.selectTool(toolId)
            } else if (toolId) {
                appController.selectTool(toolId)
            }
            trayController.show_window()
        }
    }

    ExecutionCapacityDialog {
        id: executionCapacityDialog
        controller: appController
        // Opened explicitly by the handler below: when the command palette is
        // visible it hosts the replacement confirmation in its own window
        // instead (Fix #5).
        autoOpen: false
    }

    CustomScriptImportDialog {
        id: customScriptImportDialog
        objectName: "customScriptImportDialog"
        controller: appController
        parentWindow: window
        onScriptReplaced: function(title) {
            customTransferToast.showMessage("已替换脚本“" + title + "”", false)
        }
    }

    StatusToast {
        id: customTransferToast
        y: parent ? parent.height - height - Theme.space40 : 0
        width: parent ? Math.min(440, parent.width - 24) : 440
    }

    PowerShellPluginDialog {
        id: powershellPluginDialog
        controller: developerConsoleController
        parentWindow: window
        onAboutToHide: {
            if (!developerConsoleController.pluginInstalled) {
                window.terminalEnablePending = false
                window.terminalOpenPending = false
            }
        }
    }

    FfmpegPluginDialog {
        id: ffmpegPluginDialog
        objectName: "ffmpegPluginDialog"
        controller: window.videoBackend
        parentWindow: window
        onClosed: {
            if (!window.videoBackend || !window.videoBackend.mediaAvailable)
                window.pendingDroppedVideos = []
        }
    }

    // Prime the glass shaders with a tiny surface before the first dialog opens.
    Loader {
        id: popupGlassWarmup
        width: 4; height: 4
        z: -0.5
        asynchronous: true
        property bool finished: false
        active: window.visible && Theme.glassMode && !finished
        sourceComponent: AppPopupSurface { width: 4; height: 4; opacity: 0.001 }
        onLoaded: popupGlassWarmupRelease.start()
    }
    Timer {
        id: popupGlassWarmupRelease
        interval: 250
        onTriggered: popupGlassWarmup.finished = true
    }

    Loader {
        id: updateDialogLoader
        active: false
        sourceComponent: UpdateDialog {
            objectName: "applicationUpdateDialog"
            controller: updateController
            parentWindow: window
            onClosed: updateDialogLoader.active = false
        }
    }

    Loader {
        id: deleteCommandDialogLoader
        active: false
        asynchronous: true
        property var pendingOpen: null
        onLoaded: { if (pendingOpen) { const callback = pendingOpen; pendingOpen = null; Qt.callLater(function() { callback(item) }) } }
        sourceComponent: DeleteToolDialog {
            controller: appController
            parentWindow: window
        }
    }
    Loader {
        id: confirmRunDialogLoader
        active: false
        asynchronous: true
        property var pendingOpen: null
        onLoaded: { if (pendingOpen) { const callback = pendingOpen; pendingOpen = null; Qt.callLater(function() { callback(item) }) } }
        sourceComponent: ConfirmRunDialog {
            controller: appController
            parentWindow: window
            onTargetInvalidated: customTransferToast.showMessage("脚本已变更，请重新确认运行。", true)
        }
    }
    Loader {
        id: commandEditorDialogLoader
        active: false
        asynchronous: true
        property var pendingOpen: null
        onLoaded: { if (pendingOpen) { const callback = pendingOpen; pendingOpen = null; Qt.callLater(function() { callback(item) }) } }
        sourceComponent: CommandEditorDialog {
            controller: appController
        }
    }
    Loader {
        id: pythonDoctorDialogLoader
        active: false
        sourceComponent: PythonDoctorDialog {
            controller: appController
            parentWindow: window
            onPluginManagementRequested: window.openSettingsDialog()
            onClosed: pythonDoctorDialogLoader.active = false
        }
    }
    Loader {
        id: userGuideDialogLoader
        active: false
        sourceComponent: UserGuideDialog {
            controller: settingsController
            parentWindow: window
            onClosed: userGuideDialogLoader.active = false
        }
    }
    Component {
        id: recentToolWindowComponent
        RecentToolDialog {
            deviceController: androidController
        }
    }

    property var recentToolWindows: ({})

    function closeRecentToolWindows() {
        const opened = recentToolWindows
        for (const toolId in opened)
            opened[toolId].dismissCard()
    }

    Component.onDestruction: closeRecentToolWindows()

    Connections {
        target: trayController
        function onQuittingChanged() {
            if (trayController.quitting) {
                commandPaletteWindow.quitting = true
                commandPaletteWindow.close()
                window.closeRecentToolWindows()
            }
        }
    }

    Loader {
        id: floatingLauncherLoader
        active: typeof floatingController !== "undefined"
        sourceComponent: FloatingLauncher {
            controller: floatingController
        }
    }

    Connections {
        target: typeof floatingController !== "undefined" ? floatingController : null
        function onSettingsRequested() {
            window.openSettingsDialog()
            trayController.show_window()
        }
        function onRecallAllCardsRequested() {
            window.closeRecentToolWindows()
        }
    }

    Connections {
        target: updateController
        function onUpdateAvailable() {
            window.queueUpdateDialog()
        }
        function onBackgroundDownloadFinished() {
            const dialog = updateDialogLoader.item
            if (!dialog || !dialog.visible || dialog.closing)
                window.queueUpdateDialog()
        }
    }

    Connections {
        target: appController
        function onRecentToolDialogRequested(toolId) {
            window.openToolWindow(toolId)
        }
        function onPresetToolFromTrayRequested(toolId) {
            window.openPresetTool(toolId)
            trayController.show_window()
        }
        function onPaletteToolRequested(toolId) {
            commandPaletteController.openFromBackground(toolId)
        }
    }

    function openToolWindow(toolId) {
        if (!appController.isCustomScript(toolId))
            return
        const existing = Object.prototype.hasOwnProperty.call(recentToolWindows, toolId)
            ? recentToolWindows[toolId] : null
        if (existing) {
            existing.activateCard()
            return
        }
        const win = recentToolWindowComponent.createObject(null, {})
        if (!win)
            return
        win.cardPresented.connect(function(id) {
            if (typeof floatingController !== "undefined")
                floatingController.setCardOpen(id, true)
        })
        const opened = Object.assign({}, recentToolWindows)
        opened[toolId] = win
        recentToolWindows = opened
        win.dismissed.connect(function(closedToolId) {
            if (typeof floatingController !== "undefined")
                floatingController.setCardOpen(closedToolId, false)
            const remaining = Object.assign({}, recentToolWindows)
            if (remaining[closedToolId] === win)
                delete remaining[closedToolId]
            recentToolWindows = remaining
            // Never destroy the window from inside its own closing handler.
            Qt.callLater(function() { win.destroy() })
        })
        win.showWithTool(toolId)
        if (!win.visible)
            win.dismissCard()
    }

}
