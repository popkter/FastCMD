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
    property bool modernCaptionControls: true
    readonly property int captionControlWidth: Theme.captionControlWidth
    readonly property color chromeBackgroundColor: Theme.chromeBackground
    readonly property color chromeForegroundColor: Theme.chromeForeground
    readonly property bool drawWindowBorder: !Theme.glassMode
    readonly property bool glassEnabled: Theme.glassMode
    readonly property Item popupBackgroundSource: pageContent
    readonly property Item glassBackgroundSource: desktopBackground.glassScene
    readonly property Item glassBackgroundTexture: desktopBackground.glassTexture
    readonly property bool glassBackgroundReady: desktopBackground.ready
    readonly property bool systemBackdropTinted: desktopBackground.drawBackground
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
    }


    Binding { target: LauncherStyle; property: "style"; value: settingsController.floatingLauncherStyle }

    property var parameterValues: ({})
    readonly property real primaryNavWidth: titleBarHeight
    readonly property real toolListWidth: Math.max(
        minimumToolListWidth,
        Math.min(maximumNavigationWidth,
                 width - primaryNavWidth - minimumContentWidth))
    property bool developerSelected: false
    readonly property var videoBackend: typeof videoPreviewController !== "undefined" ? videoPreviewController : null
    property var pendingDroppedVideos: []
    readonly property bool videoSelected: !settingsSelected && !developerSelected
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
            window.hideScrcpyWindow()
            window.openPresetFunctionsPage()
            appController.selectTool("preset.video_preview")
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
    readonly property real minimumToolListWidth: 120
    readonly property real maximumNavigationWidth: Theme.navigationMaximumWidth
    readonly property real minimumContentWidth: 480
    readonly property real minimumContentHeight: 480
    property bool compactPrimaryNav: true
    readonly property bool compactToolList: toolListWidth < 190
    readonly property bool compactContentActions: width < 760
    readonly property bool compactHeight: height < 620
    readonly property bool scrcpySelected:
        appController.selectedTool.workspace === "scrcpy"
    readonly property bool applicationOverlayVisible:
        titleBar.systemMenuVisible || executionCapacityDialog.visible || settingsPage.glassSettingsVisible
        || customScriptImportDialog.visible
        || powershellPluginDialog.visible
        || ffmpegPluginDialog.visible
        || (updateDialogLoader.item && updateDialogLoader.item.visible)
        || (commandEditorDialogLoader.item && commandEditorDialogLoader.item.visible)
        || (deleteCommandDialogLoader.item && deleteCommandDialogLoader.item.visible)
        || (confirmRunDialogLoader.item && confirmRunDialogLoader.item.visible)
        || (pythonDoctorDialogLoader.item && pythonDoctorDialogLoader.item.visible)
        || (userGuideDialogLoader.item && userGuideDialogLoader.item.visible)

    Shortcut {
        sequence: "Ctrl+F"
        context: Qt.WindowShortcut
        autoRepeat: false
        enabled: !window.applicationOverlayVisible
            && !window.developerSelected && !window.settingsSelected
            && appController.section === "custom"
        onActivated: customScriptsPage.focusSearch()
    }
    function openTerminalPage() {
        if (!developerConsoleController.pluginInstalled) {
            window.terminalOpenPending = true
            window.requestTerminalEnable()
            return
        }
        window.hideScrcpyWindow()
        window.developerSelected = true
        window.settingsSelected = false
        developerConsoleController.ensureStarted()
    }

    function openCustomScriptsPage() {
        window.hideScrcpyWindow()
        window.developerSelected = false
        window.settingsSelected = false
        appController.navigate("custom")
    }

    function openPresetFunctionsPage() {
        const alreadyOpen = presetFunctionsPage.visible
        window.developerSelected = false
        window.settingsSelected = false
        appController.navigate("preset")
        if (!alreadyOpen)
            presetFunctionsPage.forceActiveFocus()
    }

    Shortcut {
        sequence: "Ctrl+T"
        context: Qt.WindowShortcut
        autoRepeat: false
        enabled: !window.applicationOverlayVisible
            && window.developerSelected && !window.settingsSelected
            && developerConsoleController.canCreateTerminalTab
        onActivated: developerConsoleController.createTerminalTab()
    }

    Shortcut {
        sequence: "Alt+1"
        context: Qt.WindowShortcut
        autoRepeat: false
        enabled: !window.applicationOverlayVisible
        onActivated: window.openTerminalPage()
    }

    Shortcut {
        sequence: "Alt+2"
        context: Qt.WindowShortcut
        autoRepeat: false
        enabled: !window.applicationOverlayVisible
        onActivated: window.openCustomScriptsPage()
    }

    Shortcut {
        sequence: "Alt+3"
        context: Qt.WindowShortcut
        autoRepeat: false
        enabled: !window.applicationOverlayVisible
        onActivated: window.openPresetFunctionsPage()
    }

    Shortcut {
        sequence: "Alt+4"
        context: Qt.WindowShortcut
        autoRepeat: false
        enabled: !window.applicationOverlayVisible
        onActivated: window.openSettingsDialog()
    }

    function openSettingsDialog() {
        developerSelected = false
        settingsSelected = true
        hideScrcpyWindow()
    }

    Connections {
        target: androidController
        function onPluginManagementRequested() { window.openSettingsDialog() }
    }

    function openCommandEditorForCreate(command, kind) {
        openPreparedDialog(commandEditorDialogLoader, function(dialog) { dialog.openForCreate(command, kind) })
    }

    function openCommandEditorForEdit() {
        openPreparedDialog(commandEditorDialogLoader, function(dialog) { dialog.openForEdit() })
    }

    function openDeleteCommandDialog() {
        openPreparedDialog(deleteCommandDialogLoader, function(dialog) { dialog.open() })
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

    function openConfirmRunDialog(values) {
        openPreparedDialog(confirmRunDialogLoader, function(dialog) { dialog.openForRun(values) })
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

    onScrcpySelectedChanged: {
        if (!scrcpySelected)
            hideScrcpyWindow()
    }
    onDeveloperSelectedChanged: {
        if (developerSelected)
            hideScrcpyWindow()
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
    onApplicationOverlayVisibleChanged: {
        if (applicationOverlayVisible)
            hideScrcpyWindow()
    }
    onVisibleChanged: {
        if (!visible && videoBackend) videoBackend.pause()
        if (!visible) {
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
            if (!window.scrcpySelected)
                window.hideScrcpyWindow()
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
                window.hideScrcpyWindow()
                window.openPresetFunctionsPage()
                appController.selectTool("preset.video_preview")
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
        DesktopBackground {
            id: desktopBackground
            hostWindow: window
            drawWallpaper: true
            anchors.fill: parent
            z: -10
        }
        TerminalTabLayoutTransition {
            id: terminalTabLayoutTransition
            controller: developerConsoleController
            active: window.developerSelected && !window.settingsSelected && window.visible
        }

        WindowTitleBar {
            id: titleBar
            objectName: "windowTitleBar"
            hostWindow: window
            androidBackend: androidController
            selectedScript: appController.selectedTool
            terminalController: developerConsoleController
            tabLayoutTransition: terminalTabLayoutTransition
            createVerticalTab: fromPointer => terminalPage.createTab(fromPointer)
            terminalTabsVisible: window.developerSelected && !window.settingsSelected
            terminalTabsEnabled: !window.applicationOverlayVisible
            onTerminalFocusRequested: Qt.callLater(terminalPage.focusTerminal)
            onToastRequested: function(message, error) { customTransferToast.showMessage(message, error) }
            scriptActionsVisible: !window.settingsSelected && !window.developerSelected
                && appController.section === "custom"
            scriptActionsEnabled: !window.applicationOverlayVisible
            scriptSelected: !!appController.selectedTool.id
            scriptEditable: !!appController.selectedTool.editable
            scriptRunning: appController.running
            presetActionsVisible: !window.settingsSelected && !window.developerSelected
                && appController.section === "preset"
                && (window.scrcpySelected || recordingSelected)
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

            Rectangle {
                id: navigationRail
                property bool _pointerSelecting: false
                Layout.preferredWidth: window.primaryNavWidth
                Layout.minimumWidth: window.primaryNavWidth
                Layout.maximumWidth: window.primaryNavWidth
                Layout.fillHeight: true
                color: Theme.glassMode ? "transparent" : Theme.sidebar
                clip: false
                z: 2

                function selectFromPointer(selectPage) {
                    _pointerSelecting = true
                    try {
                        selectPage()
                    } finally {
                        _pointerSelecting = false
                    }
                }

                NavigationIndicator {
                    id: primaryNavigationBackground
                    objectName: "primaryNavigationIndicator"
                    currentItem: terminalNav.selected ? terminalNav : customNav.selected ? customNav
                        : presetNav.selected ? presetNav : settingsNav.selected ? settingsNav : null
                    animateChange: navigationRail._pointerSelecting
                }

                ColumnLayout {
                    anchors.fill: parent
                    z: 1
                    spacing: 0

                    NavItem {
                        id: terminalNav
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        visible: true
                        label: "终端"
                        shortcutText: "Alt+1"
                        iconName: "terminal"
                        compact: window.compactPrimaryNav
                        dense: window.compactHeight
                        selected: window.developerSelected && !window.settingsSelected
                        sharedSelectionBackground: true
                        selectedForeground: primaryNavigationBackground.covers(terminalNav)
                        onClicked: navigationRail.selectFromPointer(window.openTerminalPage)
                    }
                    NavItem {
                        id: customNav
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        label: "自定义"
                        shortcutText: "Alt+2"
                        iconName: "code"
                        compact: window.compactPrimaryNav
                        dense: window.compactHeight
                        selected: !window.developerSelected && !window.settingsSelected
                            && appController.section === "custom"
                        sharedSelectionBackground: true
                        selectedForeground: primaryNavigationBackground.covers(customNav)
                        onClicked: navigationRail.selectFromPointer(window.openCustomScriptsPage)
                    }

                    NavItem {
                        id: presetNav
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        label: "预设"
                        shortcutText: "Alt+3"
                        iconName: "widgets"
                        compact: window.compactPrimaryNav
                        dense: window.compactHeight
                        selected: !window.developerSelected && !window.settingsSelected
                            && appController.section === "preset"
                        sharedSelectionBackground: true
                        selectedForeground: primaryNavigationBackground.covers(presetNav)
                        onClicked: navigationRail.selectFromPointer(window.openPresetFunctionsPage)
                    }

                    NavItem {
                        id: settingsNav
                        objectName: "settingsNavButton"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        label: "设置"
                        shortcutText: "Alt+4"
                        iconName: "settings"
                        compact: window.compactPrimaryNav
                        dense: window.compactHeight
                        selected: window.settingsSelected
                        sharedSelectionBackground: true
                        selectedForeground: primaryNavigationBackground.covers(settingsNav)
                        onClicked: navigationRail.selectFromPointer(window.openSettingsDialog)
                    }

                    NavItem {
                        objectName: "updateNavButton"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        visible: window.updateNavLabel.length > 0
                        label: window.updateNavLabel
                        iconName: "system_update"
                        compact: window.compactPrimaryNav
                        dense: window.compactHeight
                        onClicked: window.queueUpdateDialog()
                    }

                    Item {
                        Layout.fillHeight: true
                    }
                }
            }

            Rectangle {
                id: workspaceSurface
                objectName: "workspaceSurface"
                Layout.fillWidth: true
                Layout.fillHeight: true
                color: "transparent"
                radius: Theme.radiusSmall
                clip: true

                StackLayout {
                    id: workspacePages
                    anchors.fill: parent
                    currentIndex: window.settingsSelected ? 3
                        : window.developerSelected ? 2
                        : (appController.section === "custom" ? 0 : 1)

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

                    PresetFunctionsPage {
                        id: presetFunctionsPage
                        actionsInTitleBar: window.customTitleBar
                        videoPlaylistAnchor: titleBar.videoPlaylistButton
                        color: "transparent"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        controller: appController
                        parentWindow: window
                        parameterValues: window.parameterValues
                        presetUtilities: presetController
                        androidBackend: androidController
                        videoBackend: window.videoBackend
                        preferredContentWidth: Math.max(250, window.toolListWidth)
                        compact: window.compactContentActions
                        overlaysVisible: window.applicationOverlayVisible
                    }

                    TerminalPage {
                        id: terminalPage
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        controller: developerConsoleController
                        tabLayoutTransition: terminalTabLayoutTransition
                        parentWindow: window
                        tabsInTitleBar: window.customTitleBar
                        createTitleBarTab: fromPointer => titleBar.createHorizontalTab(fromPointer)
                        onCreateScriptRequested: function(command, kind) {
                            window.openCommandEditorForCreate(command, kind)
                        }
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

    ExecutionCapacityDialog {
        id: executionCapacityDialog
        controller: appController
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
            presetUtilities: presetController
            deviceController: androidController
        }
    }

    property var recentToolWindows: ({})
    property var pendingToolWindows: ({})
    property var queuedToolWindows: ({})
    property var retiredToolWindows: []
    function cancelToolIncubations() {
        queuedToolWindows = ({})
        for (const id in pendingToolWindows)
            if (floatingLauncherLoader.item) floatingLauncherLoader.item.cancelCardLaunch(id)
        pendingToolWindows = ({})
    }
    function retireToolWindow(card) {
        retiredToolWindows.push(card)
        cardCleanup.start()
    }
    Timer {
        id: cardCleanup
        interval: 32
        repeat: true
        onTriggered: {
            if (cardRecallQueue.running || Object.keys(window.pendingToolWindows).length > 0
                    || Object.values(window.recentToolWindows).some(card =>
                        card.entryAnimationRunning || card.activationAnimationRunning
                        || card.recycleAnimationRunning || card.focusScanRunning))
                return
            const card = window.retiredToolWindows.shift()
            if (card) card.destroy()
            if (window.retiredToolWindows.length === 0) stop()
        }
    }
    property string lastRequestedToolWindow: ""
    property string lastActivatedToolWindow: ""
    CardRecallQueue { id: cardRecallQueue }
    ZioCardCoordinator {
        id: zioCards
        objectName: "zioCardCoordinator"
        active: LauncherStyle.zio
        windows: window.recentToolWindows
        launchOrigin: function(id) {
            return floatingLauncherLoader.item ? floatingLauncherLoader.item.cardOrigin(id) : Qt.rect(0, 0, 0, 0)
        }
        dockBounds: function() {
            return floatingLauncherLoader.item ? floatingLauncherLoader.item.dockBounds() : Qt.rect(0, 0, 0, 0)
        }
        onLaunchRequested: function(id) { toolWindowRequests.openToolWindow(id) }
    }
    Connections {
        target: settingsController
        function onThemeChanged() {
            window.cancelToolIncubations()
            if (LauncherStyle.zio) Qt.callLater(zioCards.normalize)
        }
        function onFloatingLauncherStyleChanged() {
            window.cancelToolIncubations()
            if (LauncherStyle.zio) Qt.callLater(zioCards.normalize)
        }
    }
    Connections {
        target: typeof floatingController !== "undefined" ? floatingController : null
        function onDockScreenChanged() { if (LauncherStyle.zio) Qt.callLater(zioCards.settleScreen) }
    }

    function closeRecentToolWindows() {
        zioCards.clear()
        cancelToolIncubations()
        cardRecallQueue.clear()
        var opened = recentToolWindows
        for (var toolId in opened)
            opened[toolId].dismissCard()
    }

    Component.onDestruction: {
        closeRecentToolWindows()
        for (let card of retiredToolWindows) if (card) card.destroy()
        retiredToolWindows = []
    }

    Connections {
        target: trayController
        function onQuittingChanged() {
            if (trayController.quitting)
                window.closeRecentToolWindows()
        }
    }

    Loader {
        id: floatingLauncherLoader
        active: typeof floatingController !== "undefined"
        sourceComponent: FloatingLauncher {
            controller: floatingController
            continuousRecall: LauncherStyle.decade && cardRecallQueue.running
        }
    }

    Connections {
        target: typeof floatingController !== "undefined" ? floatingController : null
        function onSettingsRequested() {
            window.openSettingsDialog()
            trayController.show_window()
        }
        function onRecallAllCardsRequested() {
            zioCards.clear()
            window.cancelToolIncubations()
            cardRecallQueue.recall(Object.values(window.recentToolWindows))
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
        id: toolWindowRequests
        target: appController
        function onRecentToolDialogRequested(toolId) {
            openToolWindow(toolId)
        }
        function onCustomToolsChanged() {
            if (!LauncherStyle.zio) return
            for (const card of Object.values(window.recentToolWindows)) {
                if (card.zioManaged && !appController.isCustomScript(card.toolId)) {
                    card.dismissCard()
                }
            }
        }
        function openToolWindow(toolId, queuedRequest) {
            if (toolId === "preset.video_preview") {
                window.openPresetFunctionsPage()
                appController.selectTool(toolId)
                trayController.show_window()
                return
            }
            window.lastRequestedToolWindow = toolId
            const token = queuedRequest ? queuedRequest.token
                : typeof floatingController !== "undefined" ? floatingController.cardLaunchToken(toolId) : -1
            if (typeof floatingController !== "undefined" && !floatingController.canActivateCard(token))
                return
            var origin = queuedRequest ? queuedRequest.origin : LauncherStyle.zio && floatingLauncherLoader.item
                ? floatingLauncherLoader.item.cardOrigin(toolId)
                : typeof floatingController !== "undefined"
                    ? floatingController.cardLaunchOrigin(toolId) : Qt.rect(0, 0, 0, 0)
            var existing = Object.prototype.hasOwnProperty.call(window.recentToolWindows, toolId)
                ? window.recentToolWindows[toolId] : null
            if (existing) {
                if (existing.returnPending || existing.recycleAnimationRunning || existing.recallQueued
                        || existing.outgoing || existing.closing) {
                    window.queuedToolWindows[toolId] = {token: token, origin: origin}
                    return
                }
                if (origin.width > 0 && origin.height > 0)
                    existing.launchOrigin = origin
                existing.floatingActivationToken = token
                existing.floatingFocusHandoff = token >= 0
                existing.activateCard()
                return
            }
            if (window.pendingToolWindows[toolId])
                return
            if (!LauncherStyle.mechanical) {
                const win = recentToolWindowComponent.createObject(null, {
                    launchOrigin: origin, floatingActivationToken: token})
                if (win) finishToolWindow(toolId, win)
                else if (floatingLauncherLoader.item) floatingLauncherLoader.item.cancelCardLaunch(toolId)
                return
            }
            // Incubate the shell as well as the form. A synchronous createObject
            // blocks rotation/scans in every window sharing the GUI thread.
            const incubator = recentToolWindowComponent.incubateObject(
                null, {launchOrigin: origin, floatingActivationToken: token,
                       zioManaged: LauncherStyle.zio && appController.isCustomScript(toolId)}, Qt.Asynchronous)
            window.pendingToolWindows[toolId] = incubator
            function completed() {
                if (incubator.status === Component.Loading)
                    return
                const wanted = window.pendingToolWindows[toolId] === incubator
                if (wanted) delete window.pendingToolWindows[toolId]
                if (incubator.status === Component.Ready) {
                    if (wanted) finishToolWindow(toolId, incubator.object)
                    else incubator.object.destroy()
                } else if (wanted && floatingLauncherLoader.item) {
                    floatingLauncherLoader.item.cancelCardLaunch(toolId)
                }
            }
            incubator.onStatusChanged = completed
            completed()
        }
        function finishToolWindow(toolId, win) {
            if (typeof floatingController !== "undefined"
                    && !floatingController.canActivateCard(win.floatingActivationToken)) {
                if (floatingLauncherLoader.item) floatingLauncherLoader.item.cancelCardLaunch(toolId)
                win.destroy()
                return
            }
            if (win.zioManaged && !appController.isCustomScript(toolId)) {
                if (floatingLauncherLoader.item) floatingLauncherLoader.item.cancelCardLaunch(toolId)
                win.destroy()
                return
            }
            win.zioManaged = LauncherStyle.zio && appController.isCustomScript(toolId)
            win.handoffBlocked = false
            if (win.zioManaged && floatingLauncherLoader.item)
                win.launchDockBounds = floatingLauncherLoader.item.dockBounds()
            if (floatingLauncherLoader.item)
                win.cardFace = floatingLauncherLoader.item.takeCardFace(toolId)
            win.dockReturn = function(id, face, callback) {
                if (floatingLauncherLoader.item)
                    floatingLauncherLoader.item.dockCardFace(id, face, callback)
                else
                    callback()
            }
            win.prepareReturn = function(id, callback) {
                return floatingLauncherLoader.item
                    ? floatingLauncherLoader.item.prepareCardReturn(id, callback) : false
            }
            win.cardActivated.connect(function(id) {
                if (win.customScriptMode) window.lastActivatedToolWindow = id
            })
            win.cardPresented.connect(function(id) {
                if (win.customScriptMode && typeof floatingController !== "undefined")
                    floatingController.setCardOpen(id, true)
            })
            var opened = Object.assign({}, window.recentToolWindows)
            opened[toolId] = win
            window.recentToolWindows = opened
            win.dismissed.connect(function(closedToolId) {
                if (win.cardFace && floatingLauncherLoader.item) {
                    // Native close/theme changes also give the borrowed item back.
                    const face = win.cardFace
                    win.cardFace = null
                    floatingLauncherLoader.item.dockCardFace(closedToolId, face, function() {})
                }
                if (typeof floatingController !== "undefined")
                    floatingController.setCardOpen(closedToolId, false)
                var remaining = Object.assign({}, window.recentToolWindows)
                if (remaining[closedToolId] === win)
                    delete remaining[closedToolId]
                window.recentToolWindows = remaining
                cardRecallQueue.completed(win)
                window.retireToolWindow(win)
                const queued = window.queuedToolWindows[closedToolId]
                if (queued) {
                    delete window.queuedToolWindows[closedToolId]
                    Qt.callLater(function() { toolWindowRequests.openToolWindow(closedToolId, queued) })
                }
            })
            win.showWithTool(toolId)
            if (!win.visible) win.dismissCard()
        }
    }

}
