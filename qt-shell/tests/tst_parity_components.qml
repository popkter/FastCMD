import QtQuick
import QtQuick.Controls
import QtQuick.Window
import QtTest
import "../qml/components"
import "../qml/theme"

Item {
    id: harness
    width: 900
    height: 650

    // Component tests observe the exact QML-to-controller calls without launching
    // external processes, opening file pickers, or installing dependencies.
    QtObject {
        id: backend
        property bool running: false
        property var savedDefaults: ({})
        property bool saveDefaultsOk: true
        property var refreshSavedDefaults: null
        property int previewCalls: 0
        property int runCalls: 0
        property string statusText: "就绪"
        property string consoleText: ""
        property var selectedTool: ({})
        readonly property var toolsModel: drawerTools
        readonly property string toolSortMode: "added_time"
        readonly property string toolSortModeLabel: "按添加时间"
        function selectTool(id) {
            const entry = toolsModel.get(toolsModel.indexOfTool(id))
            selectedTool = { id: id, title: entry.title, executor: { kind: entry.executorKind }, editable: true }
            toolsModel.select(id)
        }
        signal stateChanged()
        property int guideCalls: 0
        property string pythonEnvironmentDirectory: "test-python"
        property bool pythonDependencyInstalling: false
        property bool pythonRuntimeBusy: false
        property string installedPackages: ""
        property int cancelCalls: 0
        property bool loaded: true
        property bool mediaAvailable: true
        property bool mediaRepairable: false
        property bool mediaInstalling: false
        property string mediaPluginVersion: "FFmpeg 9.1"
        property string mediaPluginDirectory: "C:/FastCmd/plugins/ffmpeg"
        property int mediaInstallProgress: 0
        property string mediaInstallStatus: ""
        property int mediaInstallCalls: 0
        property int mediaCancelCalls: 0
        property bool mediaCancelDeferred: false
        signal mediaInstallFinished(bool success, string message)
        property bool busy: false
        property bool playing: false
        property real duration: 60
        property real position: 0
        property real nominalFps: 30
        property bool detailed: true
        property var thumbnails: []
        property real previewTarget: 0
        property real previewTime: 0
        property string previewSource: ""
        property bool previewBusy: false
        signal changed()
        signal fitRequested()
        signal zoomRequested(real factor)
        onPlayingChanged: changed()
        property real rate: 1
        property real volume: 1
        property int resolution: 0
        property var resolutionOptions: [{label: "Original", value: 0}, {label: "240p", value: 240}]
        property var playlist: []
        property bool deferPlaylistEdits: false
        property bool listVisible: false
        property string fileName: "fixture.mp4"
        property string frameSource: ""
        property string message: ""
        property bool previewOptimizing: false
        property bool previewReady: true
        property int lastStep: 0
        property int stepCalls: 0
        property int scrubCalls: 0
        property real lastSeek: -1
        property int openCalls: 0
        property int clearPlaylistCalls: 0
        property int selectVideoCalls: 0
        property int lastSelectedVideo: -1
        property int removeVideoCalls: 0
        property int lastRemovedVideo: -1
        property int reorderVideoCalls: 0
        property int lastReorderFrom: -1
        property int lastReorderTo: -1
        property var androidDevices: [{serial: "fixture-1", model: "Test_Device"}, {serial: "fixture-2", model: "Other_Device"}]
        property bool androidDeviceRefreshing: false
        property var selectedAndroidDevice: ({serial: "fixture-1", available: true, label: "Test Device"})
        property string selectedSerial: ""
        property string processSerial: ""
        property bool processRefreshing: false
        property string processError: ""
        property var processes: [{label: "fixture · PID 123"}]
        property int refreshCalls: 0
        property int pluginManagementCalls: 0

        function saveParameterDefaults(values) {
            savedDefaults = values
            if (saveDefaultsOk && refreshSavedDefaults)
                refreshSavedDefaults(values)
            return saveDefaultsOk
        }
        function previewAndroidDetection(kind, command, mode) { return "无需 Android 设备" }
        function previewCommandTemplate(command) {
            ++previewCalls
            if (command === "invalid")
                return {parameters: [], result: "", error: "invalid parameter type"}
            if (command.includes("${Name:old}"))
                return {parameters: [{id: "Name", label: "Name", kind: "text", default: "old"}],
                        result: command.replace("${Name:old}", "old"), error: ""}
            if (command.includes("${参数名:VIN123}"))
                return {parameters: [{id: "参数名", label: "参数名", kind: "text", default: "VIN123"}],
                        result: command.replace("${参数名:VIN123}", "VIN123"), error: ""}
            return {parameters: [], result: command, error: ""}
        }
        function runSelected(values) { ++runCalls; return true }
        property string copiedText: ""
        function copyTextToClipboard(text) { copiedText = text; return true }
        function clearConsole() { consoleText = "" }
        function previewGuideTemplate(text, values) {
            ++guideCalls
            return {parameters: [{id: "name", label: "Name", kind: "text", default: "old"}],
                    result: text.replace("PLACEHOLDER", values.name === undefined ? "old" : values.name), error: ""}
        }
        function installPythonDependencies(packages) {
            installedPackages = packages
            pythonDependencyInstalling = true
            pythonRuntimeBusy = true
        }
        function cancelPythonDependencyInstall() {
            ++cancelCalls
            pythonDependencyInstalling = false
            pythonRuntimeBusy = false
        }
        function chooseFiles() { ++openCalls }
        function installMediaRuntime() { ++mediaInstallCalls; mediaInstalling = true; return true }
        function cancelMediaInstall() { ++mediaCancelCalls; if (!mediaCancelDeferred) mediaInstalling = false; return true }
        function clearPlaylist() { ++clearPlaylistCalls; playlist = []; loaded = false; playing = false }
        function selectVideo(index) {
            if (index < 0 || index >= playlist.length) return
            ++selectVideoCalls
            lastSelectedVideo = index
            playlist = playlist.map((entry, i) => Object.assign({}, entry, {selected: i === index}))
            fileName = playlist[index].name
            position = playlist[index].position || 0
            loaded = true
        }
        function removeVideo(index) {
            if (index < 0 || index >= playlist.length) return
            ++removeVideoCalls
            lastRemovedVideo = index
            if (deferPlaylistEdits) return
            const next = playlist.slice()
            next.splice(index, 1)
            playlist = next
            if (!playlist.length) { loaded = false; playing = false }
        }
        function reorderVideo(from, to) {
            if (from < 0 || to < 0 || from >= playlist.length || to >= playlist.length) return
            ++reorderVideoCalls
            lastReorderFrom = from
            lastReorderTo = to
            if (deferPlaylistEdits) return
            const next = playlist.slice()
            next.splice(to, 0, next.splice(from, 1)[0])
            playlist = next
        }
        function step(direction) { lastStep = direction; ++stepCalls }
        function seek(target) { lastSeek = target; position = target }
        function beginScrub() {}
        function scrub(target) { ++scrubCalls; position = target }
        function endScrub(target) { position = target }
        function fit() { fitRequested() }
        function zoom(factor) { zoomRequested(factor) }
        function requestThumbnails(start, end, scale) {}
        function requestPreview(time) { previewTarget = time }
        function clearPreview() {}
        function togglePlayback() { playing = !playing }
        function play() { playing = true }
        function pause() { playing = false }
        function closeList() { listVisible = false }
        function setRate(value) { rate = value }
        function setResolution(value) { resolution = value }
        function toggleList() { listVisible = !listVisible }
        function toggleMute() { volume = volume > 0 ? 0 : 1 }
        function refreshAndroidDevices() { ++refreshCalls }
        function managePlugins() { ++pluginManagementCalls }
        function selectAndroidDevice(serial) { selectedSerial = serial }
        function availableDeviceForTool(toolId) { return selectedSerial }
        function refreshProcesses(serial) { processSerial = serial }
    }

    Component {
        id: scriptEditorComponent
        ScriptCodeEditor { width: 600; height: 400 }
    }
    Component {
        id: mockEditorComponent
        QtObject {
            property bool externalEditActive: false
            property string externalEditPath: ""
            property string externalEditStatus: ""
            property string openedContent: ""
            property int attachCalls: 0
            property int updateCalls: 0
            property int stopCalls: 0
            signal externalContentUpdated(string content)
            signal externalEditStateChanged()
            function attachHighlighter(document, language, dark) { ++attachCalls }
            function updateHighlighter(document, language, dark) { ++updateCalls }
            function detachHighlighter(document) {}
            function openInExternalEditor(content, language, titleHint) {
                openedContent = content
                externalEditStatus = "已在外部编辑器打开，保存后自动同步"
                externalEditActive = true
                externalEditStateChanged()
                return true
            }
            function stopExternalEdit() {
                ++stopCalls
                externalEditStatus = ""
                externalEditActive = false
                externalEditStateChanged()
            }
        }
    }
    Component {
        id: parameterComponent
        ParameterField { width: 400; height: 44 }
    }
    Component {
        id: parameterRadioGroupComponent
        ParameterRadioGroup {
            width: 300
            height: implicitHeight
        }
    }
    ListModel {
        id: collectionTools
        property string selectedToolId: "collection.only"
        ListElement {
            toolId: "collection.only"; title: "Only fixture"; iconName: "terminal"
            executorKind: "powershell"; selected: true; running: false
        }
        function indexOfTool(id, kind) {
            for (let i = 0; i < count; ++i)
                if (get(i).toolId === id)
                    return i
            return -1
        }
    }
    Component {
        id: scriptCollectionComponent
        ScriptCollectionView { width: 320; height: 240 }
    }
    Component {
        id: commandEditorComponent
        CommandEditorDialog {}
    }
    Component {
        id: pinnedEditorControllerComponent
        QtObject {
            id: pinnedEditorCtrl
            property var selectedTool: ({})
            property int saveToolCalls: 0
            property int saveSelectedCalls: 0
            property string savedToolId: ""
            property var savedArguments: null
            readonly property var _tools: ({
                a: {
                    id: "a", title: "Tool A", description: "Alpha", editable: true,
                    presentation: { icon: "terminal" },
                    executor: { kind: "powershell", command: "echo a", args: [],
                                android_device_mode: "auto" }
                },
                b: {
                    id: "b", title: "Tool B", description: "Beta", editable: true,
                    presentation: { icon: "code" },
                    executor: { kind: "batch", command: "echo b", args: [],
                                android_device_mode: "none" }
                }
            })
            function toolData(id) { return _tools[id] || ({}) }
            function selectTool(id) { selectedTool = _tools[id] || ({}) }
            function saveTool(toolId, title, description, kind, command, icon, mode) {
                ++saveToolCalls
                savedToolId = toolId
                savedArguments = { title: title, description: description, kind: kind,
                                   command: command, icon: icon, mode: mode }
                return true
            }
            function saveSelected(title, description, kind, command, icon, mode) {
                ++saveSelectedCalls
                return true
            }
            function createCommand() { return true }
            function previewCommandTemplate(command) { return {parameters: [], result: command, error: ""} }
            function previewAndroidDetection(kind, command, mode) { return "无需 Android 设备" }
        }
    }
    Component {
        id: commandEditorLayoutWindow
        ApplicationWindow {
            width: Theme.windowDefaultWidth
            height: Theme.windowDefaultHeight
            minimumWidth: Theme.windowMinimumWidth
            minimumHeight: Theme.windowMinimumHeight
            visible: true
        }
    }
    Component {
        id: motionDialogComponent
        AppDialog { width: 260; height: 180 }
    }
    Component {
        id: runConfirmationComponent
        ConfirmRunDialog {}
    }
    Component {
        id: confirmRunToolControllerComponent
        QtObject {
            property var selectedTool: ({})
            property int lastRevision: 0
            property int runToolCalls: 0
            property int runSelectedCalls: 0
            property string lastRunToolId: ""
            property var lastRunValues: null
            readonly property var _tools: ({
                a: { id: "a", revision: 1, title: "Tool A", executor: { kind: "batch", command: "echo a" } },
                b: { id: "b", revision: 1, title: "Tool B", executor: { kind: "batch", command: "echo b" } }
            })
            function selectTool(id) { selectedTool = _tools[id] || ({}) }
            function toolData(id) { return _tools[id] || ({}) }
            function runTool(id, values, revision) {
                lastRevision = revision
                ++runToolCalls
                lastRunToolId = id
                lastRunValues = values
                return true
            }
            function runSelected(values) { ++runSelectedCalls; return true }
        }
    }
    Component {
        id: motionComboComponent
        AppComboBox { width: 160; model: ["First", "Second"] }
    }
    Component {
        id: navigationMotionComponent
        Item {
            width: 64; height: 160
            property alias firstItem: first
            property alias secondItem: second
            property alias marker: marker
            NavigationIndicator { id: marker; currentItem: first }
            NavItem {
                id: first
                z: 1; y: 8; width: parent.width; height: 40
                label: "终端"; iconName: "terminal"; compact: true
                sharedSelectionBackground: true
                selected: marker.currentItem === first
                selectedForeground: marker.covers(first)
            }
            NavItem {
                id: second
                z: 1; y: 54; width: parent.width; height: 40
                label: "自定义"; iconName: "code"; compact: true
                sharedSelectionBackground: true
                selected: marker.currentItem === second
                selectedForeground: marker.covers(second)
            }
        }
    }
    Component {
        id: statusToastComponent
        StatusToast { width: 320; y: 10 }
    }
    QtObject {
        id: testMotionPreferences
        property bool reducedMotion: false
    }
    Component {
        id: modernCardComponent
        RecentToolDialog {}
    }
    QtObject {
        id: nativeCardBackdrop
        property bool cardFramesSupported: true
        function prepareCardWindow(window) {}
    }
    ListModel {
        id: drawerTools
        property string selectedToolId: "custom.modern"
        readonly property int totalCount: count
        ListElement {
            toolId: "custom.modern"; title: "Modern fixture"; iconName: "terminal"
            executorKind: "powershell"; selected: true; running: false
        }
        ListElement {
            toolId: "custom.second"; title: "Second fixture"; iconName: "terminal"
            executorKind: "python"; selected: false; running: false
        }
        function countForKind(kind) { return kind === "all" ? count : kind === "powershell" || kind === "python" ? 1 : 0 }
        function indexOfTool(id, kind = "all") {
            for (let i = 0; i < count; ++i) {
                const entry = get(i)
                if (entry.toolId === id && (kind === "all" || kind === entry.executorKind))
                    return i
            }
            return -1
        }
        function select(id) {
            for (let i = 0; i < count; ++i)
                setProperty(i, "selected", get(i).toolId === id)
            selectedToolId = id
        }
        function adjacentToolId(direction, kind) {
            const next = indexOfTool(selectedToolId, kind) + direction
            return next >= 0 && next < count ? get(next).toolId : ""
        }
    }
    QtObject {
        id: drawerBackend
        property var toolsModel: drawerTools
        property bool visible: true
        property bool expanded: true
        property bool dragging: false
        property bool pinned: false
        property string style: "card"
        property int drawerTipOffset: 0
        property var openCardIds: []
        readonly property int openCardCount: openCardIds.length
        property int runningScriptCount: 0
        property string toolSortMode: "added_time"
        property string toolSortModeLabel: "按添加时间"
        property string launchedToolId: ""
        property int openPaletteCalls: 0
        property int showMainWindowCalls: 0
        property int hideFloatingLauncherCalls: 0
        property string searchQuery: ""
        signal stateChanged()
        signal settingsRequested()
        property var attachedDimensions: []
        function attachDrawerWindow(window, tipWidth, tipHeight, panelWidth, panelHeight) {
            attachedDimensions = [tipWidth, tipHeight, panelWidth, panelHeight]
            // Real native placement is applied after the window is attached.
            Qt.callLater(() => {
                window.width = tipWidth + panelWidth
                window.height = panelHeight
            })
        }
        function setDrawerAnimating(value) {}
        function setDrawerProgress(value) {}
        function reposition() {}
        function setMenuOpen(value) {}
        function launchTool(id) { launchedToolId = id }
        function pointerChanged() {}
        function togglePinned() { pinned = !pinned }
        function collapse() { expanded = false; stateChanged() }
        function toggleExpanded() {
            // The panel notch has no drawer: it toggles the command palette.
            if (style === "panel") { openPalette(); return }
            expanded = !expanded; stateChanged()
        }
        function recallAllCards() {}
        function openPalette() { ++openPaletteCalls }
        function showMainWindow() { ++showMainWindowCalls }
        function hideFloatingLauncher() { ++hideFloatingLauncherCalls }
        function openSettings() { collapse(); settingsRequested() }
        function setToolSearchQuery(query) { searchQuery = query }
        function setToolSortMode(mode) { return true }
    }
    Component {
        id: modernDrawerComponent
        FloatingLauncher { controller: drawerBackend }
    }
    Component {
        id: detailPanelComponent
        CustomToolDetailPanel { width: 800; height: 620 }
    }
    Component {
        id: guideComponent
        GuideTemplatePreview { width: 600 }
    }
    QtObject {
        id: tabbedViewsBackend
        readonly property var userGuideSections: [
            { id: "overview", title: "概览", icon: "info", cards: [] },
            { id: "tools", title: "工具与运行环境", icon: "extension", cards: [] }
        ]
        property var selectedTool: ({})
        readonly property var presetNavigationItems: [
            { id: "preset.android.recording", title: "记录日志与视频", iconName: "videocam", command: "recording" },
            { id: "preset.android.scrcpy", title: "Android 设备投屏", iconName: "cast_connected", command: "scrcpy" },
            { id: "preset.video_preview", title: "视频预览", iconName: "video_library", command: "video_preview" },
            { id: "preset.colors", title: "调色盘", iconName: "palette", command: "colors" }
        ]
        property string toolSortModeLabel: "按添加时间"
        property bool running: false
        property bool recording: false
        property bool exporting: false
        property string recordingOutputDirectory: ""
        property var androidDevices: []
        property bool androidDeviceRefreshing: false
        property var selectedAndroidDevice: ({ serial: "", available: false, label: "未连接设备" })
        property var scrcpyDisplays: null
        signal recordingError(string message)
        signal recordingSaved(string path)
        signal stateChanged()
        signal screenColorPicked(string color)
        signal screenColorPickingCancelled()
        function markUserGuideSeen() {}
        function updateScrcpyGeometry(x, y, width, height, visible) {}
        function selectTool(id) {
            const item = presetNavigationItems.find(entry => entry.id === id)
            selectedTool = { id, workspace: item.command === "scrcpy" ? "scrcpy" : "preset",
                             executor: { command: item.command } }
        }
    }
    Component {
        id: tabbedGuideComponent
        UserGuideDialog { controller: tabbedViewsBackend; parentWindow: harness.Window.window }
    }
    Component {
        id: scriptFilterComponent
        CustomScriptList { controller: tabbedViewsBackend; listModel: drawerTools; width: 150; height: 380 }
    }
    Component {
        id: sortModeBackendComponent
        QtObject {
            property string toolSortMode: "added_time"
            property string toolSortModeLabel: "按添加时间"
            function setToolSortMode(mode) {
                toolSortMode = mode
                return true
            }
        }
    }
    Component {
        id: toolSortButtonComponent
        ToolSortButton { cycleOnClick: false }
    }
    Component {
        id: customScriptsPageComponent
        CustomScriptsPage {
            width: 900; height: 650
            controller: backend
            androidBackend: backend
            parentWindow: harness.Window.window
            parameterValues: ({})
        }
    }
    Component {
        id: shortcutRailComponent
        MainNavigationRail {
            activePage: "custom"
            presetItems: tabbedViewsBackend.presetNavigationItems
            height: 400
            property int requests: 0
            onPageRequested: pageId => {
                ++requests
                activePage = pageId
            }
        }
    }
    Component {
        id: presetWorkspaceComponent
        PresetWorkspace {
            width: 850; height: 570
            toolController: tabbedViewsBackend
            utilities: tabbedViewsBackend
            androidBackend: tabbedViewsBackend
            actionsInTitleBar: true
        }
    }
    Component {
        id: presetNavigationComponent
        Item {
            width: 900; height: 570
            property alias rail: rail
            property alias page: page
            MainNavigationRail {
                id: rail
                height: parent.height
                z: 1
                presetItems: tabbedViewsBackend.presetNavigationItems
                activePage: tabbedViewsBackend.selectedTool.id || "custom"
                onPageRequested: pageId => tabbedViewsBackend.selectTool(pageId)
            }
            PresetFunctionsPage {
                id: page
                anchors.fill: parent
                anchors.leftMargin: rail.width
                controller: tabbedViewsBackend
                parentWindow: harness.Window.window
                parameterValues: ({})
                presetUtilities: tabbedViewsBackend
                androidBackend: tabbedViewsBackend
                actionsInTitleBar: true
            }
        }
    }
    Component {
        id: doctorComponent
        PythonDoctorDialog {}
    }
    Component {
        id: ffmpegDialogComponent
        FfmpegPluginDialog {}
    }
    Component {
        id: powerShellDialogComponent
        PowerShellPluginDialog {
            controller: QtObject {
                property bool pluginInstalling: true
                property bool pluginInstalled: false
                property string pluginVersion: "7"
                property string pluginInstallStatus: "正在解压…"
                property string pluginDirectory: "test"
                property int pluginInstallProgress: 70
                signal pluginStateChanged()
                signal pluginInstallFinished(bool success, string message)
                function cancelPowerShellPluginInstall() { return true }
            }
        }
    }
    Component {
        id: pluginPanelComponent
        PluginManagerPanel { width: 650 }
    }
    Component {
        id: pluginBackendComponent
        QtObject {
            property var plugins: []
            function operate(id, action) {}
        }
    }
    Component {
        id: toolbarComponent
        VideoToolbar { width: 850; height: 48 }
    }
    Component {
        id: timelineComponent
        VideoTimeline { width: 600 }
    }
    Component {
        id: signalSpyComponent
        SignalSpy {}
    }
    Component {
        id: videoWorkspaceComponent
        VideoPreviewWorkspace { width: 850; height: 600 }
    }
    Component {
        id: deviceSelectorComponent
        DeviceSelector { width: 200; compact: true }
    }
    Component {
        id: pickerComponent
        AndroidDevicePicker { width: 400 }
    }
    QtObject {
        id: settingsBackend
        property string themeMode: "system"
        property string themeStyle: "material3"
        property var themeStyles: [
            {id: "material3", name: "Material"}, {id: "glass", name: "Glass"},
            {id: "mario", name: "热烈"}, {id: "winxp", name: "经典"}
        ]
        property var savedThemeStyles: []
        property var savedThemeModes: []
        property bool floatingLauncherEnabled: true
        property string floatingLauncherStyle: "card"
        property bool globalHotkeyEnabled: true
        property bool rejectHotkeyToggle: false
        property string globalHotkey: "Ctrl+Alt+K"
        property bool globalHotkeyRegistered: true
        property bool globalHotkeyConflict: false
        property string globalHotkeyStatus: "已生效"
        property string configurationDirectory: "fixture-config"
        property string configurationStatus: ""
        property var pluginManager: null
        property var runtimePlugins: []
        property string appVersion: "test"
        property string appInfoUrl: "https://example.invalid"
        property string websiteUrl: "https://website.example.invalid/"
        function saveThemeStyle(style) {
            savedThemeStyles = savedThemeStyles.concat([style])
            themeStyle = style
            return true
        }
        function saveThemeMode(mode) {
            savedThemeModes = savedThemeModes.concat([mode])
            themeMode = mode
            return true
        }
        function saveFloatingLauncherStyle(style) {
            if (style !== "off")
                floatingLauncherStyle = style
            floatingLauncherEnabled = style !== "off"
            return true
        }
        function saveGlobalHotkeyEnabled(enabled) {
            if (rejectHotkeyToggle) {
                configurationStatus = "快捷键已被其他应用占用"
                return false
            }
            globalHotkeyEnabled = enabled
            return true
        }
        function saveGlobalHotkey(hotkey) {
            if (hotkey === "Ctrl+Alt+P") {
                globalHotkeyConflict = true
                globalHotkeyRegistered = false
                globalHotkeyStatus = "快捷键已被其他应用占用"
                configurationStatus = "注册全局快捷键失败：快捷键已被其他应用占用"
                return false
            }
            globalHotkey = hotkey
            globalHotkeyEnabled = true
            globalHotkeyConflict = false
            globalHotkeyRegistered = true
            globalHotkeyStatus = "已生效"
            configurationStatus = ""
            return true
        }
        function resetGlobalHotkey() {
            globalHotkey = "Ctrl+Alt+K"
            globalHotkeyEnabled = true
            globalHotkeyConflict = false
            globalHotkeyRegistered = true
            globalHotkeyStatus = "已生效"
            return true
        }
        function formatRecordedHotkey(key, modifiers) {
            const parts = []
            if (modifiers & Qt.ControlModifier) parts.push("Ctrl")
            if (modifiers & Qt.AltModifier) parts.push("Alt")
            if (modifiers & Qt.ShiftModifier) parts.push("Shift")
            if (modifiers & Qt.MetaModifier) parts.push("Win")
            let label = ""
            if (key >= Qt.Key_A && key <= Qt.Key_Z)
                label = String.fromCharCode("A".charCodeAt(0) + (key - Qt.Key_A))
            else if (key === Qt.Key_F5)
                label = "F5"
            else
                return ""
            parts.push(label)
            return parts.join("+")
        }
    }
    QtObject {
        id: updateBackend
        property string currentVersion: "2.0.0-alpha.1"
        property string currentEditionLabel: "集成插件版"
        property string updateCheckFrequency: "weekly"
        property bool canChangeUpdateChannel: true
        property bool prereleaseUpdatesEnabled: false
        property string state: "idle"
        property string status: ""
        function setUpdateCheckFrequency(value) { updateCheckFrequency = value }
    }
    Component {
        id: settingsComponent
        SettingsPage { width: 440; height: harness.height }
    }
    Component {
        id: settingsHotkeyComponent
        Item {
            id: settingsHotkeyRoot
            width: 440
            height: 600
            property alias page: settingsHotkeyPage
            readonly property var updater: updateBackend
            // A window-level shortcut that must never steal the chord while
            // the global hotkey recorder below is capturing input.
            property int ctrlKActivations: 0
            Shortcut {
                sequence: "Ctrl+K"
                context: Qt.WindowShortcut
                onActivated: ++settingsHotkeyRoot.ctrlKActivations
            }
            SettingsPage {
                id: settingsHotkeyPage
                anchors.fill: parent
                controller: settingsBackend
                updateBackend: settingsHotkeyRoot.updater
            }
        }
    }

    Component {
        id: primaryButtonComponent
        PrimaryButton { width: 160; text: "Run script" }
    }
    Component {
        id: hoverTipWindow
        Window {
            width: 320
            height: 240
            visible: true
            property alias tip: tip
            Item {
                x: 260
                y: 12
                width: 64
                height: 40
                scale: 0.75
                transformOrigin: Item.TopLeft
                clip: true
                HoverTips {
                    id: tip
                    text: "运行脚本"
                    background: Rectangle { anchors.fill: parent }
                    foreground: Item { anchors.fill: parent }
                }
            }
        }
    }

    Component {
        id: directionTestWindow
        Window { width: 480; height: 320; visible: true }
    }

    TestCase {
        name: "ParityComponents"
        when: windowShown

        function byText(item, value) {
            if (item.text === value && item.visible && typeof item.clicked === "function")
                return item
            const children = item.children || []
            for (let i = 0; i < children.length; ++i) {
                const found = byText(children[i], value)
                if (found) return found
            }
            return null
        }
        function click(item) {
            verify(item !== null)
            verify(item.enabled)
            mouseClick(item, item.width / 2, item.height / 2)
        }

        function test_dialogPresentationCanReverse() {
            const dialog = createTemporaryObject(motionDialogComponent, harness)
            verify(dialog)
            dialog.open()
            verify(dialog.opened)
            dialog.close()
            verify(!dialog.visible)

            dialog.animatePresentation = true
            dialog.open()
            verify(dialog.visible && !dialog.opened)
            compare(dialog.opacity, 0)
            compare(dialog.scale, 0.96)
            tryVerify(() => dialog.opened)
            compare(dialog.opacity, 1)
            compare(dialog.scale, 1)

            dialog.close()
            verify(dialog.visible && dialog.closing)
            tryVerify(() => dialog.opacity < 1 && dialog.opacity > 0)
            const opacityWhileClosing = dialog.opacity
            dialog.open()
            compare(dialog.opacity, opacityWhileClosing)
            verify(!dialog.closing)
            tryVerify(() => dialog.opened)
            compare(dialog.opacity, 1)
            compare(dialog.scale, 1)

            dialog.close()
            tryVerify(() => !dialog.visible)
            verify(!dialog.closing)
        }

        function test_runConfirmationSubmitsOnlyOnceWhileClosing() {
            const dialog = createTemporaryObject(runConfirmationComponent, harness, {
                controller: backend, parentWindow: harness.Window.window
            })
            verify(dialog)
            dialog.openForRun({ name: "fixture" })
            verify(dialog.visible && !dialog.opened)
            tryCompare(dialog, "opened", true)
            const run = byText(dialog.contentItem, "继续运行")
            click(run)
            verify(dialog.visible && dialog.closing)
            run.clicked()
            compare(backend.runCalls, 1)
            tryCompare(dialog, "visible", false)
        }

        function test_runConfirmationCallbackIsScopedToOneOpening() {
            const dialog = createTemporaryObject(runConfirmationComponent, harness, {
                controller: backend, parentWindow: harness.Window.window
            })
            let confirmed = 0
            dialog.openForRun({}, function() { ++confirmed })
            tryCompare(dialog, "opened", true)
            click(byText(dialog.contentItem, "取消"))
            tryCompare(dialog, "visible", false)
            compare(confirmed, 0)
            compare(dialog.confirmCallback, null)

            dialog.openForRun({}, function() { ++confirmed })
            tryCompare(dialog, "opened", true)
            click(byText(dialog.contentItem, "继续运行"))
            tryCompare(dialog, "visible", false)
            compare(confirmed, 1)
            compare(backend.runCalls, 0)
            compare(dialog.confirmCallback, null)

            dialog.openForRun({})
            tryCompare(dialog, "opened", true)
            click(byText(dialog.contentItem, "继续运行"))
            tryCompare(dialog, "visible", false)
            compare(confirmed, 1)
            compare(backend.runCalls, 1)
        }

        function test_runConfirmationInvalidatesChangedRevision() {
            const ctrl = createTemporaryObject(confirmRunToolControllerComponent, harness)
            const dialog = createTemporaryObject(runConfirmationComponent, harness, {
                controller: ctrl, parentWindow: harness.Window.window
            })
            ctrl.selectTool("a")
            let callbacks = 0
            verify(dialog.openForRun({}, () => ++callbacks))
            tryCompare(dialog, "opened", true)
            // A refresh of the same definition must keep the confirmation.
            ctrl.selectedTool = Object.assign({}, ctrl.selectedTool)
            verify(dialog.opened && !dialog.closing)
            ctrl._tools.a = Object.assign({}, ctrl.selectedTool, {revision: 2})
            ctrl.selectTool("a")
            tryCompare(dialog, "visible", false)
            compare(callbacks, 0)
            // Delayed Loader incubation must not substitute the new revision.
            verify(!dialog.openForRun({}, null, "a", "Tool A", 1))
            verify(!dialog.visible)
            // A catalog edit can precede delivery of the invalidation signal.
            verify(dialog.openForRun({}, () => ++callbacks))
            tryCompare(dialog, "opened", true)
            ctrl._tools.a = Object.assign({}, ctrl.selectedTool, {revision: 3})
            click(byText(dialog.contentItem, "继续运行"))
            tryCompare(dialog, "visible", false)
            compare(callbacks, 0)
            compare(ctrl.runToolCalls + ctrl.runSelectedCalls, 0)
        }

        function test_runConfirmationFreezesTargetTool() {
            const ctrl = createTemporaryObject(confirmRunToolControllerComponent, harness)
            verify(ctrl)
            const dialog = createTemporaryObject(runConfirmationComponent, harness, {
                controller: ctrl, parentWindow: harness.Window.window
            })
            verify(dialog)
            ctrl.selectTool("a")
            dialog.openForRun({ n: "1" }, null, "a", "Tool A")
            tryCompare(dialog, "opened", true)
            compare(dialog.targetToolId, "a")
            compare(dialog.targetToolTitle, "Tool A")

            // The selection moves while the confirmation is open: the frozen
            // snapshot keeps the title stable and the run call addressed to
            // the originally confirmed tool (Audit #2).
            ctrl.selectTool("b")
            compare(dialog.targetToolId, "a")
            compare(dialog.targetToolTitle, "Tool A")
            // The rendered heading must not follow the new selection either.
            const heading = dialog.contentItem.children[0]
            verify(heading && String(heading.title).indexOf("Tool A") >= 0)
            compare(heading.title, "运行“Tool A”？")

            click(byText(dialog.contentItem, "继续运行"))
            tryCompare(dialog, "visible", false)
            compare(ctrl.runToolCalls, 1)
            compare(ctrl.lastRunToolId, "a")
            compare(ctrl.lastRevision, 1)
            compare(ctrl.lastRunValues.n, "1")
            compare(ctrl.runSelectedCalls, 0)
            compare(dialog.targetToolId, "")
            compare(dialog.targetToolTitle, "")
        }

        function test_primaryButtonPressPreservesHitArea() {
            const button = createTemporaryObject(primaryButtonComponent, harness)
            verify(button)
            const surface = findChild(button, "hoverTipSurface")
            const content = findChild(button, "hoverTipControlContent")
            verify(surface && content)
            const spy = createTemporaryObject(signalSpyComponent, harness, {
                target: button, signalName: "clicked"
            })
            verify(spy.valid)
            mousePress(button, 1, button.height / 2)
            tryCompare(surface, "scale", 0.97)
            compare(content.scale, 0.97)
            mouseRelease(button, 1, button.height / 2)
            compare(spy.count, 1)
            tryCompare(surface, "scale", 1)
            compare(content.scale, 1)
        }

        function test_comboPresentationTracksPointerAndKeepsKeyboardInstant() {
            const combo = createTemporaryObject(motionComboComponent, harness, { x: 200, y: 140 })
            verify(combo)
            waitForRendering(combo)
            click(combo)
            verify(combo.popup.visible && !combo.popup.opened)
            compare(combo.popup.transformOrigin, Popup.Top)
            compare(combo.popup.scale, 0.95)
            tryVerify(() => combo.popup.opened)
            compare(combo.popup.opacity, 1)

            keyClick(Qt.Key_Escape)
            verify(!combo.popup.visible)
            click(combo)
            verify(combo.popup.visible && !combo.popup.opened)
            keyClick(Qt.Key_Escape)
            verify(!combo.popup.visible)

            combo.forceActiveFocus()
            keyClick(Qt.Key_Space)
            verify(combo.popup.opened)
            compare(combo.popup.scale, 1)
            compare(combo.popup.opacity, 1)
            keyClick(Qt.Key_Down)
            keyClick(Qt.Key_Return)
            compare(combo.currentIndex, 1)
            verify(!combo.popup.visible)
        }

        function test_navigationSelectionBackgroundMovesBetweenItems() {
            const rail = createTemporaryObject(navigationMotionComponent, harness)
            verify(rail)
            const marker = rail.marker
            const translation = marker.transform[0]
            const navInset = Theme.navigationItemInset
            const firstOffset = rail.firstItem.y + navInset
            const secondOffset = rail.secondItem.y + navInset
            compare(marker.x, navInset)
            compare(marker.width, rail.firstItem.width - 2 * navInset)
            compare(marker.height, rail.firstItem.height - 2 * navInset)
            compare(marker.radius, Theme.radiusSmall)
            const firstBackground = findChild(rail.firstItem, "navItemBackground")
            compare(firstBackground.color, Qt.rgba(0, 0, 0, 0))
            compare(translation.y, firstOffset)
            verify(rail.firstItem.selectedForeground)
            marker.animateChange = true
            marker.currentItem = rail.secondItem
            marker.animateChange = false
            verify(translation.y < secondOffset)
            const secondBackground = findChild(rail.secondItem, "navItemBackground")
            compare(secondBackground.color, Qt.rgba(0, 0, 0, 0))
            tryVerify(() => translation.y > firstOffset && translation.y < secondOffset)
            tryCompare(translation, "y", secondOffset)
            verify(rail.secondItem.selectedForeground)
            verify(!rail.firstItem.selectedForeground)
            marker.currentItem = rail.firstItem
            compare(translation.y, firstOffset)

            const previousPreferences = Theme.motionPreferences
            try {
                Theme.motionPreferences = testMotionPreferences
                testMotionPreferences.reducedMotion = true
                marker.animateChange = true
                marker.currentItem = rail.secondItem
                compare(translation.y, secondOffset)
            } finally {
                testMotionPreferences.reducedMotion = false
                Theme.motionPreferences = previousPreferences
            }
        }

        function test_statusToastReappearsFromCurrentOpacity() {
            const toast = createTemporaryObject(statusToastComponent, harness)
            verify(toast)
            toast.showMessage("first", false)
            compare(toast.opacity, 0)
            tryCompare(toast, "opacity", 1)
            toast.close()
            tryVerify(() => toast.opacity > 0 && toast.opacity < 1)
            const closingOpacity = toast.opacity
            toast.showMessage("updated", true)
            compare(toast.opacity, closingOpacity)
            compare(toast.message, "updated")
            compare(toast.error, true)
            tryCompare(toast, "opacity", 1)
            toast.close()
            tryCompare(toast, "visible", false)
        }

        function test_scriptListOmitsKindFilterChips() {
            const scriptList = createTemporaryObject(scriptFilterComponent, harness)
            verify(scriptList)
            // The kind filter strip is gone entirely: no chips and no sliding
            // selection background may remain in the wrapped list.
            const removed = ["scriptFilter_all", "scriptFilter_batch",
                             "scriptFilter_powershell", "scriptFilter_python"]
            removed.forEach(name => verify(findChild(scriptList, name) === null))
            verify(findChild(scriptList, "scriptFilterSelectionBackground") === null)
            compare(scriptList.visibleCount, 2)
        }

        function test_toolSortButtonIconTracksSortMode() {
            const backend = createTemporaryObject(sortModeBackendComponent, harness)
            const button = createTemporaryObject(toolSortButtonComponent, harness,
                                                 { controller: backend })
            verify(button)
            // Menu-style buttons (CommandPaletteWindow, CustomScriptsPage) keep
            // cycleOnClick off, yet the glyph must always mirror the sort mode.
            compare(button.cycleOnClick, false)
            compare(button.iconName, "schedule")
            backend.setToolSortMode("name")
            compare(button.iconName, "sort_by_alpha")
            backend.setToolSortMode("usage")
            compare(button.iconName, "trending_up")
            backend.setToolSortMode("custom")
            compare(button.iconName, "drag_indicator")
            backend.setToolSortMode("added_time")
            compare(button.iconName, "schedule")
        }

        function test_mainScriptListSelectionSlidesAndKeyboardSnaps() {
            backend.selectTool("custom.modern")
            const page = createTemporaryObject(customScriptsPageComponent, harness)
            const list = findChild(page, "sharedScriptList")
            const marker = findChild(list, "scriptListSelectionBackground")
            verify(list && marker)
            tryVerify(() => list.itemAtIndex(1) !== null)
            const first = list.itemAtIndex(0)
            const second = list.itemAtIndex(1)
            compare(marker.currentItem, first)

            mouseClick(second, 32, second.height / 2)
            compare(backend.selectedTool.id, "custom.second")
            verify(!findChild(second, "scriptRowActions_custom.second"))
            verify(marker._visualRect.y < second.selectionRect.y)
            tryCompare(marker, "_visualRect", second.selectionRect)

            keyClick(Qt.Key_Up)
            compare(backend.selectedTool.id, "custom.modern")
            compare(marker._visualRect, first.selectionRect)
        }

        function test_guideSectionPointerSlidesAndKeyboardSnaps() {
            const guide = createTemporaryObject(tabbedGuideComponent, harness)
            guide.open()
            tryCompare(guide, "opened", true)
            const first = findChild(guide.contentItem, "guideSection_overview")
            const target = findChild(guide.contentItem, "guideSection_tools")
            const marker = findChild(guide.contentItem, "guideSectionSelectionBackground")
            verify(first && target && marker)
            mouseClick(target)
            compare(guide.sectionIndex, 1)
            verify(marker._visualRect.x < target.x)
            tryCompare(marker, "_visualRect", Qt.rect(target.x, target.y, target.width, target.height))
            first.forceActiveFocus()
            keyClick(Qt.Key_Space)
            compare(guide.sectionIndex, 0)
            compare(marker._visualRect, Qt.rect(first.x, first.y, first.width, first.height))
            guide.close()
        }

        function checkNavShortcut(button, digit) {
            const text = "Ctrl+" + digit
            compare(button.shortcutKey, String(digit))
            compare(button.shortcutText, text)
            compare(findChild(button, "navItemHoverTip").text, button.label + " (" + text + ")")
            const morph = findChild(button, "navItemShortcutMorph")
            verify(morph.supported)
            compare(morph.shortcutKey, String(digit))
            compare(morph.iconName, button.iconName)
        }

        function test_navigationCtrlShortcutsAndHints() {
            const rail = createTemporaryObject(shortcutRailComponent, harness)
            // Closing a native tool card can leave the shortcut host inactive.
            const hostWindow = harness.Window.window
            hostWindow.requestActivate()
            tryCompare(hostWindow, "active", true)
            const pages = ["terminal", "custom", "preset.android.recording",
                           "preset.android.scrcpy", "preset.video_preview", "preset.colors", "settings"]
            const buttons = pages.map(id => findChild(rail, id + "NavButton"))
            const workspace = findChild(rail, "workspaceNavButton")
            const toggle = findChild(rail, "workspaceModeToggleNavButton")
            const merge = createTemporaryObject(signalSpyComponent, harness, {target: rail, signalName: "mergeRequested"})
            const unmerge = createTemporaryObject(signalSpyComponent, harness, {target: rail, signalName: "unmergeRequested"})
            const update = findChild(rail, "updateNavButton")
            const marker = findChild(rail, "primaryNavigationIndicator")
            verify(marker)
            mouseMove(harness, 450, 400)
            waitForRendering(rail)
            compare(Theme.shortcutHintDelay, 240)
            tryCompare(rail, "hintsVisible", false)
            compare(rail.shortcutHintsVisible, false)
            // A short press of Ctrl reveals neither keycaps nor overlay hints.
            rail.ctrlHeld = true
            verify(!rail.shortcutHintsVisible)
            verify(buttons.every(button => !button.shortcutBadgeShown))
            rail.ctrlHeld = false
            wait(Theme.shortcutHintDelay + 60)
            verify(!rail.shortcutHintsVisible)
            verify(buttons.every(button => !button.shortcutBadgeShown))
            // Holding Ctrl past the threshold reveals in-place keycaps only:
            // the hover tips stay closed and nothing expands into the overlay.
            rail.ctrlHeld = true
            tryCompare(rail, "shortcutHintsVisible", true)
            tryVerify(() => buttons.every(button => button.shortcutBadgeShown))
            verify(buttons.every(button => !button.labelExpanded))
            compare(rail.hintsVisible, false)
            const projectionTip = findChild(buttons[3], "navItemHoverTip")
            compare(projectionTip.inOverlay, false)
            verify(!update.visible)
            // The shared selection background starts settled on the custom entry.
            compare(marker.currentItem, buttons[1])
            tryCompare(marker.transform[0], "y", buttons[1].y + buttons[1].selectionInset)
            // Every mapped page activates through its Ctrl+digit shortcut and
            // slides the shared background exactly like a pointer click.
            for (let i = 0; i < pages.length; ++i) {
                checkNavShortcut(buttons[i], i + 1)
                keyClick(Qt.Key_1 + i, Qt.ControlModifier)
                compare(rail.requests, i + 1)
                compare(rail.activePage, pages[i])
                verify(buttons[i].selected)
                verify(buttons.every(button => button.shortcutBadgeShown))
                compare(marker.currentItem, buttons[i])
                verify(marker.transform[0].y !== buttons[i].y + buttons[i].selectionInset)
                tryCompare(marker.transform[0], "y", buttons[i].y + buttons[i].selectionInset)
                verify(buttons[i].selectedForeground)
            }
            // Reduced motion snaps the shared background instantly on Ctrl+digit.
            const previousMotionPreferences = Theme.motionPreferences
            try {
                Theme.motionPreferences = testMotionPreferences
                testMotionPreferences.reducedMotion = true
                keyClick(Qt.Key_1, Qt.ControlModifier)
                compare(rail.requests, pages.length + 1)
                compare(rail.activePage, "terminal")
                compare(marker.currentItem, buttons[0])
                compare(marker.transform[0].y, buttons[0].y + buttons[0].selectionInset)
            } finally {
                testMotionPreferences.reducedMotion = false
                Theme.motionPreferences = previousMotionPreferences
            }
            // The update shortcut is inactive while hidden.
            keyClick(Qt.Key_9, Qt.ControlModifier)
            compare(rail.requests, pages.length + 1)
            rail.updateLabel = "有新版本可用"
            tryCompare(update, "shortcutBadgeShown", true)
            checkNavShortcut(update, 9)
            for (const key of [Qt.Key_T, Qt.Key_Q, Qt.Key_R, Qt.Key_P, Qt.Key_V, Qt.Key_C,
                               Qt.Key_S, Qt.Key_M, Qt.Key_U, Qt.Key_1, Qt.Key_8, Qt.Key_9])
                keyClick(key, Qt.AltModifier)
            compare(rail.requests, pages.length + 1)
            compare(merge.count, 0)
            keyClick(Qt.Key_9, Qt.ControlModifier)
            compare(rail.requests, 9)
            compare(rail.activePage, "update")
            // Disabling shortcuts hides the in-place keycaps and blocks navigation.
            rail.shortcutsEnabled = false
            compare(rail.shortcutHintsVisible, false)
            verify(buttons.every(button => !button.shortcutBadgeShown))
            verify(!update.shortcutBadgeShown)
            keyClick(Qt.Key_4, Qt.ControlModifier)
            compare(rail.requests, 9)
            rail.ctrlHeld = false
            tryCompare(rail, "shortcutHintsVisible", false)
            // Pointer hover on a single item still counts as a visible overlay hint.
            mouseMove(buttons[1], buttons[1].width / 2, buttons[1].height / 2)
            tryCompare(rail, "hintsVisible", true)
            tryCompare(buttons[1], "labelExpanded", true)
            mouseMove(harness, 450, 400)
            tryCompare(rail, "hintsVisible", false)
            tryCompare(buttons[1], "labelExpanded", false)
            // Shortcuts return once re-enabled.
            rail.shortcutsEnabled = true
            rail.ctrlHeld = true
            keyClick(Qt.Key_4, Qt.ControlModifier)
            compare(rail.requests, 10)
            compare(rail.activePage, "preset.android.scrcpy")
            tryCompare(rail, "shortcutHintsVisible", true)
            compare(rail.hintsVisible, false)
            checkNavShortcut(toggle, 8)
            compare(toggle.iconName, "view_quilt")
            keyClick(Qt.Key_8, Qt.ControlModifier)
            compare(merge.count, 1)
            rail.navMerged = true
            compare(toggle.iconName, "call_split")
            checkNavShortcut(toggle, 6)
            checkNavShortcut(update, 7)
            verify(workspace.cornerBadgeText === undefined)
            verify(!workspace.children.some(child => child.children.some(label => label.text === "3合1")))
            for (const hidden of [buttons[0], buttons[1], buttons[3]])
                compare(hidden.shortcutText, "")
            const merged = [workspace, buttons[2], buttons[4], buttons[5], buttons[6]]
            for (let i = 0; i < merged.length; ++i) {
                checkNavShortcut(merged[i], i + 1)
                verify(merged[i].shortcutBadgeShown)
                keyClick(Qt.Key_1 + i, Qt.ControlModifier)
                compare(rail.activePage, merged[i].pageId)
            }
            keyClick(Qt.Key_7, Qt.ControlModifier)
            compare(rail.activePage, "update")
            keyClick(Qt.Key_W, Qt.AltModifier)
            keyClick(Qt.Key_8, Qt.ControlModifier)
            keyClick(Qt.Key_9, Qt.ControlModifier)
            compare(rail.requests, 10 + merged.length + 1)
            compare(merge.count, 1)
            compare(unmerge.count, 0)
            keyClick(Qt.Key_6, Qt.ControlModifier)
            compare(unmerge.count, 1)
            rail.navMerged = false
            checkNavShortcut(toggle, 8)
            checkNavShortcut(update, 9)
            rail.ctrlHeld = false
            tryCompare(rail, "shortcutHintsVisible", false)
        }

        function test_navigationShortcutsFollowPresetOrderAndLimit() {
            const rail = createTemporaryObject(shortcutRailComponent, harness)
            const presets = tabbedViewsBackend.presetNavigationItems
            const toggle = findChild(rail, "workspaceModeToggleNavButton")
            const update = findChild(rail, "updateNavButton")
            rail.updateLabel = "有新版本可用"
            rail.presetItems = [presets[3], presets[1], presets[0]]
            checkNavShortcut(findChild(rail, "preset.colorsNavButton"), 3)
            checkNavShortcut(toggle, 7)
            checkNavShortcut(update, 8)
            rail.navMerged = true
            checkNavShortcut(findChild(rail, "preset.colorsNavButton"), 2)
            checkNavShortcut(findChild(rail, "preset.android.recordingNavButton"), 3)
            checkNavShortcut(toggle, 5)
            checkNavShortcut(update, 6)
            rail.navMerged = false
            rail.presetItems = presets.concat([
                {id: "extra1", title: "Extra 1", iconName: "code"},
                {id: "extra2", title: "Extra 2", iconName: "code"}
            ])
            checkNavShortcut(findChild(rail, "settingsNavButton"), 9)
            compare(toggle.shortcutKey, "")
            compare(update.shortcutText, "")
            compare(rail.shortcutKeyForPage("unknown"), "")
        }

        function test_pinnedPresetSurvivesPaletteSelection() {
            const page = createTemporaryObject(presetWorkspaceComponent, harness)
            verify(page)
            const recording = findChild(page, "recordingSurface").parent
            const stack = recording.parent
            for (const preset of tabbedViewsBackend.presetNavigationItems) {
                if (preset.command === "scrcpy")
                    continue
                tabbedViewsBackend.selectTool(preset.id)
                const activeView = stack.children[stack.currentIndex]
                verify(activeView.visible)
                page.pinnedPresetId = preset.id
                tabbedViewsBackend.selectedTool = {id: "custom.modern", executor: {command: "echo hello"}}
                compare(page.workspaceCommand, preset.command)
                verify(activeView.visible)
                compare(recording.toolId, preset.id)
                page.pinnedPresetId = ""
                compare(page.workspaceCommand, "echo hello")
                compare(recording.toolId, "custom.modern")
            }
        }

        function test_primaryNavigationOpensFourFullWidthWorkspaces() {
            tabbedViewsBackend.selectedTool = ({})
            const view = createTemporaryObject(presetNavigationComponent, harness)
            verify(view)
            const rail = view.rail
            const marker = findChild(rail, "primaryNavigationIndicator")
            const custom = findChild(rail, "customNavButton")
            const settings = findChild(rail, "settingsNavButton")
            const buttons = rail.presetItems.map(item => findChild(rail, item.id + "NavButton"))
            const workspaces = view.page.children
            for (const name of ["recordingSurface", "projectionSurface", "videoSurface"])
                compare(findChild(view, name).radius, Theme.radiusMedium, name)
            verify(!findChild(view, "presetListPanel"))
            verify(!findChild(view, "presetListDivider"))
            verify(buttons.every(button => !!button))
            tryCompare(marker, "currentItem", custom)
            tryCompare(settings, "y", custom.y + 5 * custom.height)
            for (let i = 0; i < buttons.length; ++i) {
                const button = buttons[i]
                compare(button.y, custom.y + (i + 1) * custom.height)
                compare(button.width, custom.width)
                compare(button.iconName, rail.presetItems[i].iconName)
                compare(button.label, rail.presetItems[i].title)
                mouseClick(button)
                compare(tabbedViewsBackend.selectedTool.id, rail.presetItems[i].id)
                compare(marker.currentItem, button)
                verify(marker.transform[0].y < button.y + button.selectionInset)
                tryCompare(marker.transform[0], "y", button.y + button.selectionInset)
                verify(button.selectedForeground)
                const active = workspaces.filter(child => child.visible)
                compare(active.length, 1)
                compare(active[0].mapToItem(view, 0, 0).x, rail.width)
                compare(active[0].width, view.width - rail.width)
                compare(findChild(view, "projectionPlaceholder").visible, i === 1)
                compare(findChild(view, "videoSurface").visible, i === 2)
                compare(findChild(view, "colorValueInput").visible, i === 3)
            }

            const previousPreferences = Theme.motionPreferences
            try {
                Theme.motionPreferences = testMotionPreferences
                testMotionPreferences.reducedMotion = true
                mouseClick(buttons[0])
                compare(marker.transform[0].y, buttons[0].y + buttons[0].selectionInset)
            } finally {
                testMotionPreferences.reducedMotion = false
                Theme.motionPreferences = previousPreferences
            }
        }

        function init() {
            backend.savedDefaults = ({})
            backend.saveDefaultsOk = true
            backend.refreshSavedDefaults = null
            backend.previewCalls = 0
            backend.runCalls = 0
            backend.guideCalls = 0
            backend.installedPackages = ""
            backend.cancelCalls = 0
            backend.pythonDependencyInstalling = false
            backend.pythonRuntimeBusy = false
            backend.playing = false
            backend.loaded = true
            backend.mediaAvailable = true
            backend.mediaRepairable = false
            backend.mediaInstalling = false
            backend.mediaInstallProgress = 0
            backend.mediaInstallStatus = ""
            backend.mediaInstallCalls = 0
            backend.mediaCancelCalls = 0
            backend.mediaCancelDeferred = false
            backend.playlist = []
            backend.deferPlaylistEdits = false
            backend.busy = false
            backend.listVisible = false
            backend.openCalls = 0
            backend.clearPlaylistCalls = 0
            backend.selectVideoCalls = 0
            backend.lastSelectedVideo = -1
            backend.removeVideoCalls = 0
            backend.lastRemovedVideo = -1
            backend.reorderVideoCalls = 0
            backend.lastReorderFrom = -1
            backend.lastReorderTo = -1
            backend.duration = 60
            backend.fileName = "fixture.mp4"
            backend.thumbnails = []
            backend.position = 0
            backend.lastStep = 0
            backend.stepCalls = 0
            backend.scrubCalls = 0
            backend.lastSeek = -1
            backend.rate = 1
            backend.resolution = 0
            backend.selectedSerial = ""
            backend.processSerial = ""
            backend.refreshCalls = 0
            updateBackend.state = "idle"
            updateBackend.status = ""
            updateBackend.canChangeUpdateChannel = true
            updateBackend.updateCheckFrequency = "weekly"
            drawerTools.select("custom.modern")
        }
        function test_hoverTipInScaledClippedWindow() {
            const window = createTemporaryObject(hoverTipWindow, harness)
            verify(window)
            const tip = window.tip
            const surface = findChild(tip, "hoverTipSurface")
            const foreground = findChild(tip, "hoverTipControlContent")
            verify(surface && foreground)
            tip.hovered = true
            tryCompare(tip, "opened", true, 3000)
            const bubble = findChild(tip.hostLayer, "hoverTipReveal")
            verify(bubble && bubble.visible)
            compare(surface.parent, tip)
            compare(foreground.parent, bubble)
            compare(surface.visible, false)
            compare(surface.width, tip.width)
            compare(surface.height, tip.height)
            compare(bubble.parent, tip.hostLayer)
            verify(bubble.x >= 8 && bubble.x + bubble.width <= tip.hostLayer.width - 8)
            verify(bubble.y >= 8 && bubble.y + bubble.height <= tip.hostLayer.height - 8)
            compare(tip.resolvedDirection, "left")
            fuzzyCompare(bubble.x + bubble.width, tip.controlBounds.x + tip.controlBounds.width, 0.1)
            const mapped = foreground.mapToItem(tip.hostLayer, 0, 0, foreground.width, foreground.height)
            compare(mapped, tip.controlBounds)
            tip.dismiss()
            compare(tip.reveal, 0)
            verify(!bubble.visible)
            compare(foreground.parent, tip)
            verify(surface.visible)
        }

        function test_expandingTooltipDirections() {
            const window = createTemporaryObject(directionTestWindow, harness)
            verify(window)
            const button = createTemporaryObject(primaryButtonComponent, window.contentItem, {
                compact: true, width: 32, height: 32, text: "Save current default", radius: Theme.radiusTiny
            })
            verify(button)
            const tip = findChild(button, "primaryButtonHoverTip")
            const foreground = findChild(tip, "hoverTipControlContent")
            verify(tip && foreground)
            verify(waitForRendering(button))
            const cases = [
                {x: 0, y: 4, mode: Qt.Horizontal, direction: "right"},
                {x: window.width - 32, y: 0, mode: Qt.Horizontal, direction: "left"},
                {x: 16, y: window.height - 36, mode: Qt.Vertical, direction: "right"},
                {x: window.width - 48, y: window.height - 32, mode: Qt.Vertical, direction: "left"},
                // Prefer the right when both sides fit.
                {x: 224, y: 6, mode: Qt.Vertical, direction: "right"},
                // A wide control still has room for a label on the right.
                {x: 0, y: 4, width: 380, mode: Qt.Horizontal, direction: "right", partial: true},
                {x: 80, y: 120, width: 350, mode: Qt.Vertical, direction: "left", partial: true},
                {x: 50, y: 120, width: 380, mode: Qt.Horizontal, direction: "right", partial: true},
                // Neither side can accommodate even the label padding.
                {x: 16, y: 4, width: 448, mode: Qt.Horizontal, direction: "right", hidden: true},
                {x: 16, y: window.height - 36, width: 448, mode: Qt.Vertical, direction: "right", hidden: true}
            ]
            const pill = findChild(tip.hostLayer, "hoverTipReveal")
            verify(pill)
            for (const test of cases) {
                button.x = test.x
                button.y = test.y
                button.width = test.width || 32
                button.height = 32
                button.tipExpansionDirection = test.mode
                // Exercise the layout without depending on native window activation or cursor position.
                tip.hovered = true
                compare(tip.resolvedDirection, test.direction)
                verify(tip.expandedHorizontally)
                if (test.hidden) {
                    verify(tip.spaceRight <= Theme.space12 && tip.spaceLeft <= Theme.space12)
                    compare(tip.canShow, false)
                    wait(Theme.tooltipDelay + Theme.tooltipMotionDuration)
                    compare(tip.reveal, 0)
                    verify(!pill.visible)
                    tip.hovered = false
                    continue
                }
                tryCompare(tip, "opened", true, 3000, test.direction)
                verify(pill.visible)
                const bounds = tip.controlBounds
                compare(pill.radius, button.radius)
                compare(pill.height, bounds.height)
                compare(pill.y, bounds.y)
                compare(pill.width, bounds.width + tip.horizontalExtra)
                if (test.direction === "right") {
                    compare(pill.x, bounds.x)
                    verify(pill.x + pill.width <= tip.hostWidth - tip.edgeMargin)
                } else {
                    fuzzyCompare(pill.x + pill.width, bounds.x + bounds.width, 0.01)
                    verify(pill.x >= tip.edgeMargin)
                }
                if (test.partial) {
                    verify(tip.horizontalExtra < tip.desiredHorizontalExtra)
                    compare(tip.horizontalExtra, Math.max(tip.spaceRight, tip.spaceLeft))
                }
                verify(pill.width > bounds.width)
                compare(foreground.y, 0)
                compare(foreground.parent, pill)
                compare(foreground.mapToItem(tip.hostLayer, 0, 0), Qt.point(bounds.x, bounds.y))
                compare(foreground.width, tip.width)
                compare(foreground.height, tip.height)
                // Clicking the original control dismisses the pill without moving its content.
                mouseClick(button, button.width / 2, button.height / 2)
                compare(tip.reveal, 0)
                compare(foreground.parent, tip)
                compare(foreground.x, 0)
                compare(foreground.y, 0)
                verify(!pill.visible)
                tip.hovered = false
            }
        }

        function test_primaryButtonContentCentering() {
            const button = createTemporaryObject(primaryButtonComponent, harness, {
                compact: true, showHoverTips: false, width: 30, height: 30, glyphSize: 16
            })
            verify(button)
            const tip = findChild(button, "primaryButtonHoverTip")
            verify(tip)
            const foreground = findChild(tip, "hoverTipControlContent")
            verify(foreground)
            compare(foreground.children.length, 1)
            const row = foreground.children[0]

            for (const width of [30, 31]) {
                for (const height of [30, 31]) {
                    for (const glyphSize of [16, 17]) {
                        button.width = width
                        button.height = height
                        button.glyphSize = glyphSize
                        verify(waitForRendering(button))
                        verify(row.width > 0 && row.height > 0)
                        compare(row.x, (button.width - row.width) / 2)
                        compare(row.y, (button.height - row.height) / 2)
                    }
                }
            }
        }

        function test_primaryButtonHoverTipPolicy() {
            const button = createTemporaryObject(primaryButtonComponent, harness)
            verify(button)
            const tip = findChild(button, "primaryButtonHoverTip")
            verify(tip)
            waitForRendering(button)
            compare(button.labelTruncated, false)
            compare(button.showHoverTips, false)
            compare(tip.available, false)
            button.showHoverTips = true
            compare(tip.available, false)
            button.contentFillWidth = true
            button.labelElide = Text.ElideRight
            button.width = 40
            tryCompare(button, "labelTruncated", true)
            compare(tip.available, true)

            const iconButton = createTemporaryObject(primaryButtonComponent, harness, {compact: true})
            verify(iconButton)
            const iconTip = findChild(iconButton, "primaryButtonHoverTip")
            compare(iconButton.showHoverTips, true)
            compare(iconTip.available, true)
            compare(iconTip.textColor, Theme.textPrimary)
            iconButton.showHoverTips = false
            compare(iconTip.available, false)
        }

        function test_parameterDefault() {
            const field = createTemporaryObject(parameterComponent, harness, {
                controller: backend, parameter: {id: "message", label: "Message", kind: "text", default: "old"},
                parameterValues: ({})
            })
            verify(field)
            tryVerify(() => field.item !== null)
            field.item.text = "saved from form"
            waitForRendering(field)
            const button = findChild(field.item, "parameterDefaultButton")
            compare(button.compact, true)
            compare(button.text, "设为默认值")
            click(button)
            compare(backend.savedDefaults.message, "saved from form")
            compare(field.parameterValues.message, "saved from form")
        }
        function test_parameterResetAndExternalSync() {
            const field = createTemporaryObject(parameterComponent, harness, {
                controller: backend, parameter: {id: "value", label: "Value", kind: "secret", default: "private-default"},
                parameterValues: ({value: "private-default"})
            })
            tryVerify(() => field.item !== null)
            const reset = findChild(field.item, "parameterResetButton")
            verify(!reset.visible)
            field.parameterValues = {value: "external"}
            tryCompare(field.item, "text", "external")
            tryVerify(() => reset.visible)
            compare(reset.text, "恢复默认值")
            field.item.cursorPosition = 2
            field.parameterValues = {value: "external"}
            compare(field.item.cursorPosition, 2)
            click(reset)
            tryCompare(field.item, "text", "private-default")
            verify(!reset.visible)
        }
        function test_commandEditorDialogLayoutAndMargins() {
            const window = createTemporaryObject(commandEditorLayoutWindow, harness)
            verify(window)
            const dialog = createTemporaryObject(commandEditorComponent, window.contentItem, {
                controller: backend
            })
            verify(dialog)
            const overlay = window.Overlay.overlay
            verify(overlay)

            function verifyMargins(horizontal, vertical) {
                tryVerify(() => dialog.opened)
                compare(dialog.scale, 1)
                waitForRendering(dialog.contentItem)
                // Measure the actual rendered bounds, not only the requested position.
                const origin = dialog.contentItem.mapToItem(overlay, 0, 0)
                const left = origin.x
                const right = overlay.width - origin.x - dialog.width
                const top = origin.y
                const bottom = overlay.height - origin.y - dialog.height
                verify(Math.abs(left - right) <= 1, "horizontal margins: " + left + ", " + right)
                verify(Math.abs(top - bottom) <= 1, "vertical margins: " + top + ", " + bottom)
                verify(left >= horizontal && right >= horizontal)
                verify(top >= vertical && bottom >= vertical)
            }

            function verifyFormFits() {
                const scroll = findChild(dialog.contentItem, "commandEditorFormScroll")
                const preview = findChild(dialog.contentItem, "commandEditorTemplatePreview")
                verify(scroll && preview)
                waitForRendering(dialog.contentItem)
                verify(scroll.contentItem.contentHeight <= scroll.height + 1,
                       "form content height: " + scroll.contentItem.contentHeight + ", viewport: " + scroll.height)
                const bottom = preview.mapToItem(scroll, 0, preview.height).y
                verify(bottom <= scroll.height + 1, "preview card bottom: " + bottom)
            }

            function verifyFullscreenRoundTrip() {
                const expand = findChild(dialog.contentItem, "commandEditorExpandButton")
                const fields = findChild(dialog.contentItem, "commandEditorMetadataFields")
                const codePanel = findChild(dialog.contentItem, "commandEditorCodePanel")
                const viewport = findChild(dialog.contentItem, "scriptEditorViewport")
                const header = findChild(dialog.contentItem, "commandEditorHeader")
                const heading = findChild(header, "commandEditorHeading")
                const preview = findChild(dialog.contentItem, "commandEditorTemplatePreview")
                verify(expand && fields && codePanel && viewport && header && heading && preview)
                verify(waitForPolish(window))
                const fieldWidth = fields.width
                const codeText = dialog.commandArea.text
                const compactY = codePanel.y
                const headerHeight = header.height
                const headingInset = heading.mapToItem(header, 0, 0).y
                verify(headingInset >= Theme.space8)
                dialog.commandArea.forceActiveFocus()
                dialog.commandArea.select(0, 4)

                function pathPoints() {
                    return {
                        heading: heading.mapToItem(overlay, 0, 0),
                        panelTopLeft: codePanel.mapToItem(overlay, 0, 0),
                        panelBottomRight: codePanel.mapToItem(overlay, codePanel.width, codePanel.height),
                        toolbarButton: expand.mapToItem(overlay, expand.width / 2, expand.height / 2),
                        preview: preview.mapToItem(overlay, 0, 0)
                    }
                }

                function verifyIntermediateLayout(documentWidth, documentHeight) {
                    let sample = null
                    function captureFrame() {
                        const progress = dialog.expandProgress
                        if (sample || progress <= 0.15 || progress >= 0.85
                                || codePanel.y <= dialog.expandedCodeTopMargin || codePanel.y >= compactY)
                            return
                        sample = {
                            progress, points: pathPoints(), fieldsWidth: fields.width,
                            documentWidth: dialog.commandArea.width, documentHeight: dialog.commandArea.height,
                            headerHeight: header.height
                        }
                    }
                    window.frameSwapped.connect(captureFrame)
                    try {
                        tryVerify(() => sample !== null)
                    } finally {
                        window.frameSwapped.disconnect(captureFrame)
                    }
                    compare(sample.fieldsWidth, fieldWidth)
                    compare(sample.documentWidth, documentWidth)
                    compare(sample.documentHeight, documentHeight)
                    compare(sample.headerHeight, headerHeight)
                    return sample
                }

                const compactPath = pathPoints()
                const compactDocumentWidth = dialog.commandArea.width
                const compactDocumentHeight = dialog.commandArea.height
                compare(dialog.expandMotion.easing.type, Easing.InOutSine)
                click(expand)
                verify(dialog.expandedEditor)
                const entering = Theme.reducedMotion ? null
                    : verifyIntermediateLayout(compactDocumentWidth, compactDocumentHeight)
                tryCompare(dialog, "expandProgress", 1)
                tryCompare(codePanel, "y", dialog.expandedCodeTopMargin)
                compare(dialog.width, dialog.expandedWidth)
                compare(dialog.height, dialog.expandedHeight)
                compare(dialog.commandArea.selectedText, "echo")
                verifyMargins(20, 20)
                compare(header.height, headerHeight)
                compare(heading.mapToItem(header, 0, 0).y, headingInset)
                fuzzyCompare(codePanel.mapToItem(header, 0, 0).y - header.height,
                    dialog.expandedCodeTopMargin, 1)
                verifyFormFits()
                compare(dialog.commandArea.width, viewport.width)
                const expandedDocumentWidth = dialog.commandArea.width
                const expandedDocumentHeight = dialog.commandArea.height
                const expandedPath = pathPoints()

                function verifyPath(sample, direction) {
                    for (const name of Object.keys(compactPath)) {
                        for (const axis of ["x", "y"]) {
                            const start = compactPath[name][axis]
                            const end = expandedPath[name][axis]
                            const expected = start + (end - start) * sample.progress
                            fuzzyCompare(sample.points[name][axis], expected, 3,
                                direction + " " + name + "." + axis + " at " + sample.progress)
                        }
                    }
                }
                if (entering)
                    verifyPath(entering, "expand")

                click(expand)
                verify(!dialog.expandedEditor)
                if (!Theme.reducedMotion)
                    verifyPath(verifyIntermediateLayout(expandedDocumentWidth, expandedDocumentHeight), "collapse")
                tryCompare(dialog, "expandProgress", 0)
                tryCompare(codePanel, "y", compactY)
                compare(dialog.width, dialog.normalWidth)
                compare(dialog.height, dialog.normalHeight)
                compare(dialog.commandArea.width, viewport.width)
                compare(dialog.commandArea.text, codeText)
                compare(dialog.commandArea.selectedText, "echo")
            }

            dialog.openForCreate("echo new", "powershell")
            tryVerify(() => dialog.androidDetectionText.length > 0)
            compare(dialog.width, 740)
            compare(dialog.height, 640)
            verifyMargins(32, 40)
            verifyFormFits()
            verifyFullscreenRoundTrip()
            dialog.close()
            tryCompare(dialog, "visible", false)

            backend.selectedTool = {
                title: "Layout fixture",
                executor: {kind: "powershell", command: "echo ${Name:old}"}
            }
            dialog.openForEdit()
            verify(dialog.editMode)
            verifyMargins(32, 40)
            verifyFormFits()

            window.width = Theme.windowMinimumWidth
            window.height = Theme.windowMinimumHeight
            tryCompare(overlay, "width", Theme.windowMinimumWidth)
            tryCompare(overlay, "height", Theme.windowMinimumHeight)
            tryCompare(dialog, "height", 576)
            verifyMargins(24, 24)

            verifyFullscreenRoundTrip()
            if (!Theme.reducedMotion) {
                const expand = findChild(dialog.contentItem, "commandEditorExpandButton")
                click(expand)
                tryVerify(() => dialog.expandProgress > 0.2 && dialog.expandProgress < 0.85)
                click(expand)
                verify(!dialog.expandedEditor)
                verify(dialog.width > dialog.normalWidth)
                tryCompare(dialog, "expandProgress", 0)
                compare(dialog.width, dialog.normalWidth)
            }
            dialog.close()
            tryCompare(dialog, "visible", false)
            backend.selectedTool = ({})
        }

        function test_commandEditorLastLineSelectionAcrossFullscreen_data() {
            return [
                {tag: "unwrapped", wrapped: false, reduced: false},
                {tag: "wrapped", wrapped: true, reduced: false},
                {tag: "wrappedReducedMotion", wrapped: true, reduced: true}
            ]
        }

        function test_commandEditorLastLineSelectionAcrossFullscreen(data) {
            const previousPreferences = Theme.motionPreferences
            const previousReduced = testMotionPreferences.reducedMotion
            const previousTool = backend.selectedTool
            try {
                Theme.motionPreferences = testMotionPreferences
                testMotionPreferences.reducedMotion = data.reduced
                const marker = "last-line-selection"
                const lines = []
                for (let i = 1; i <= 150; ++i)
                    lines.push("echo line-" + i + (i % 10 === 0 ? " long-column".repeat(18) : ""))
                lines[149] += " " + marker
                backend.selectedTool = {title: "150 lines", executor: {kind: "powershell", command: lines.join("\n")}}
                const window = createTemporaryObject(commandEditorLayoutWindow, harness)
                verify(window)
                const dialog = createTemporaryObject(commandEditorComponent, window.contentItem, {controller: backend})
                verify(dialog)
                dialog.openForEdit()
                tryCompare(dialog, "opened", true)
                verify(waitForPolish(window))
                const script = dialog.commandArea
                const viewport = findChild(dialog.contentItem, "scriptEditorViewport")
                const toggle = findChild(dialog.contentItem, "commandEditorExpandButton")
                verify(viewport && toggle)
                if (data.wrapped)
                    click(findChild(dialog.contentItem, "scriptEditorWrapToggle"))
                compare(script.wrapMode, data.wrapped ? TextEdit.Wrap : TextEdit.NoWrap)
                script.forceActiveFocus()
                script.cursorPosition = 0
                script.select(script.length - marker.length, script.length)

                function caretInViewport() {
                    const rect = script.cursorRectangle
                    const topLeft = script.mapToItem(viewport, rect.x, rect.y)
                    const bottomRight = script.mapToItem(viewport, rect.x + rect.width, rect.y + rect.height)
                    return rect.height > 0 && topLeft.x >= -1 && topLeft.y >= -1
                        && bottomRight.x <= viewport.width + 1 && bottomRight.y <= viewport.height + 1
                }
                function verifyLastLineVisible(state) {
                    compare(script.selectedText, marker, state)
                    compare(script.cursorPosition, script.length, state)
                    tryVerify(caretInViewport, 1000, state + ": last-line caret outside the editor viewport")
                }

                verifyLastLineVisible("before expanding")
                for (const target of [1, 0]) {
                    click(toggle)
                    if (target === 0 && !data.wrapped && !data.reduced) {
                        let visibleOnFrame
                        function captureFrame() {
                            const progress = dialog.expandProgress
                            if (visibleOnFrame === undefined && progress >= 0.2 && progress <= 0.65)
                                visibleOnFrame = caretInViewport()
                        }
                        window.frameSwapped.connect(captureFrame)
                        try {
                            tryVerify(() => visibleOnFrame !== undefined, 1000, "missing mid-collapse frame")
                            verify(visibleOnFrame, "last-line caret left the viewport during collapse")
                        } finally {
                            window.frameSwapped.disconnect(captureFrame)
                        }
                    }
                    tryCompare(dialog, "expandProgress", target)
                    verify(waitForPolish(window))
                    if (data.wrapped)
                        tryCompare(script, "width", viewport.width)
                    verifyLastLineVisible(target ? "expanded" : "collapsed")
                }
                dialog.close()
                tryCompare(dialog, "visible", false)
            } finally {
                backend.selectedTool = previousTool
                testMotionPreferences.reducedMotion = previousReduced
                Theme.motionPreferences = previousPreferences
            }
        }

        function test_commandEditorToolbarStopSyncAndExpandMotion_data() {
            return [
                {tag: "standardMotion", reduced: false},
                {tag: "reducedMotion", reduced: true}
            ]
        }

        function test_commandEditorToolbarStopSyncAndExpandMotion(data) {
            const previousPreferences = Theme.motionPreferences
            try {
                Theme.motionPreferences = testMotionPreferences
                testMotionPreferences.reducedMotion = data.reduced
                const mock = createTemporaryObject(mockEditorComponent, harness)
                const dialog = createTemporaryObject(commandEditorComponent, harness, {
                    controller: backend, editorController: mock
                })
                verify(mock && dialog)
                dialog.openForCreate("echo test", "powershell")
                tryVerify(() => dialog.opened)
                verify(waitForPolish(harness.Window.window))

                const expand = findChild(dialog.contentItem, "commandEditorExpandButton")
                const external = findChild(dialog.contentItem, "commandEditorExternalEditButton")
                const insert = findChild(dialog.contentItem, "commandEditorInsertParamButton")
                const stop = findChild(dialog.contentItem, "commandEditorStopExternalButton")
                const slot = findChild(dialog.contentItem, "commandEditorStopExternalSlot")
                const banner = findChild(dialog.contentItem, "commandEditorExternalBanner")
                const statusText = findChild(banner, "commandEditorExternalStatusText")
                const metadata = findChild(dialog.contentItem, "commandEditorMetadataSection")
                const title = findChild(dialog.contentItem, "commandEditorTitleField")
                const expandAnimation = dialog.expandMotion
                const stopAnimation = dialog.stopSyncMotion
                verify(expand && external && insert && stop && slot && banner && metadata && title)
                verify(expandAnimation && stopAnimation)
                compare(expandAnimation.duration, data.reduced ? 0 : Theme.motionDialog)
                compare(stopAnimation.duration, data.reduced ? 0 : Theme.motionStandard)

                // The insert button has a different parent; compare all coordinates
                // in the same space so its movement and alignment are measured correctly.
                function position(button) {
                    return button.mapToItem(dialog.contentItem, 0, button.height / 2)
                }
                function verifyProgress(property, target, intermediate) {
                    if (!data.reduced) {
                        verify(dialog[property] !== target)
                        tryVerify(() => dialog[property] > 0 && dialog[property] < 1
                            && (!intermediate || intermediate()))
                        tryCompare(dialog, property, target)
                    } else {
                        compare(dialog[property], target)
                    }
                    verify(waitForPolish(harness.Window.window))
                }
                function verifyCentered() {
                    const overlay = dialog.parent
                    const origin = dialog.contentItem.mapToItem(overlay, 0, 0)
                    verify(Math.abs(2 * origin.x + dialog.width - overlay.width) <= 1)
                    verify(Math.abs(2 * origin.y + dialog.height - overlay.height) <= 1)
                }

                const buttons = [expand, external, insert]
                const before = buttons.map(button => position(button).x)
                compare(dialog.stopSyncProgress, 0)
                verify(!slot.visible || slot.width === 0)
                verify(!banner.visible)
                click(external)
                verify(mock.externalEditActive)
                verifyProgress("stopSyncProgress", 1, () => slot.width > 0 && slot.width < slot.targetWidth
                    && stop.opacity === 0 && !stop.visible && position(expand).x < before[0])
                verify(banner.visible)
                compare(banner.height, 26)
                verify(statusText && statusText.text.length > 0)
                const syncingStatus = statusText.text
                verify(stop.visible && stop.enabled)
                const allButtons = buttons.concat([stop])
                const positions = allButtons.map(position)
                for (let i = 0; i < allButtons.length; ++i) {
                    const button = allButtons[i]
                    compare(button.height, 28)
                    compare(button.glyphSize, 16)
                    compare(button.tonal, true)
                    compare(button.labelFontSize, Theme.fontCaption)
                    compare(button.horizontalPadding, expand.horizontalPadding)
                    compare(button.radius, expand.radius)
                    verify(Math.abs(positions[i].y - positions[0].y) <= 1)
                    if (i < buttons.length) {
                        verify(positions[i].x < before[i])
                        verify(positions[i].x + button.width <= positions[i + 1].x)
                    }
                }
                compare(stop.x + stop.width, slot.width)

                click(stop)
                verify(!mock.externalEditActive)
                compare(mock.externalEditStatus, "")
                if (!data.reduced) {
                    compare(statusText.text, syncingStatus)
                    compare(slot.width, slot.targetWidth)
                    verify(!stop.enabled)
                }
                verifyProgress("stopSyncProgress", 0, () => stop.opacity < 1 && slot.width === slot.targetWidth)
                verify(!slot.visible && !banner.visible)
                for (let i = 0; i < buttons.length; ++i)
                    verify(Math.abs(position(buttons[i]).x - before[i]) <= 1)

                const normalWidth = dialog.width
                const normalHeight = dialog.height
                const normalX = dialog.x
                const normalY = dialog.y
                const normalMetadataHeight = metadata.height
                const command = dialog.commandArea.text
                function betweenDialogSizes() {
                    return dialog.width > normalWidth && dialog.width < dialog.expandedWidth
                        && dialog.height > normalHeight && dialog.height < dialog.expandedHeight
                }
                verifyCentered()
                click(expand)
                verify(dialog.expandedEditor)
                verify(dialog.commandArea.activeFocus)
                verifyProgress("expandProgress", 1, betweenDialogSizes)
                compare(dialog.width, dialog.expandedWidth)
                compare(dialog.height, dialog.expandedHeight)
                verify(dialog.width > normalWidth && dialog.height > normalHeight)
                verify(!metadata.visible && !title.visible)
                compare(dialog.commandArea.text, command)
                verifyCentered()

                click(expand)
                verify(!dialog.expandedEditor)
                verify(dialog.commandArea.activeFocus)
                verifyProgress("expandProgress", 0, betweenDialogSizes)
                compare(dialog.width, normalWidth)
                compare(dialog.height, normalHeight)
                compare(dialog.x, normalX)
                compare(dialog.y, normalY)
                compare(metadata.height, normalMetadataHeight)
                verify(metadata.visible && title.visible)
                compare(dialog.commandArea.text, command)
                verifyCentered()

                // Reopen after closing in fullscreen with active sync; both
                // progress bindings must reset and remain live on the next open.
                click(expand)
                tryCompare(dialog, "expandProgress", 1)
                verify(waitForPolish(harness.Window.window))
                click(external)
                tryCompare(dialog, "stopSyncProgress", 1)
                dialog.close()
                tryCompare(dialog, "visible", false)
                dialog.openForCreate("echo test", "powershell")
                tryVerify(() => dialog.opened)
                compare(dialog.expandProgress, 0)
                compare(dialog.stopSyncProgress, 0)
                verify(!slot.visible && metadata.visible)
                dialog.close()
                tryCompare(dialog, "visible", false)
            } finally {
                testMotionPreferences.reducedMotion = false
                Theme.motionPreferences = previousPreferences
            }
        }

        function test_commandEditorContentInsets() {
            const dialog = createTemporaryObject(commandEditorComponent, harness, { controller: backend })
            verify(dialog)
            function verifyInsets() {
                tryCompare(dialog, "opened", true)
                waitForRendering(dialog.contentItem)
                const header = findChild(dialog.contentItem, "commandEditorHeaderContent")
                const footer = findChild(dialog.contentItem, "commandEditorFooterActions")
                const codePanel = findChild(dialog.contentItem, "commandEditorCodePanel")
                verify(header && footer && codePanel)
                for (const item of [header, codePanel, footer]) {
                    const x = item.mapToItem(dialog.contentItem, 0, 0).x
                    compare(x, Theme.space20, item.objectName + " left inset")
                    compare(dialog.contentItem.width - x - item.width, Theme.space20,
                            item.objectName + " right inset")
                }
                compare(header.mapToItem(dialog.contentItem, 0, 0).y, Theme.space20)
                compare(dialog.contentItem.height - footer.mapToItem(dialog.contentItem, 0, footer.height).y,
                        Theme.space20)
            }

            dialog.openForCreate("echo new", "powershell")
            verifyInsets()
            dialog.close()
            tryCompare(dialog, "visible", false)

            const previousTool = backend.selectedTool
            try {
                backend.selectedTool = { title: "Layout fixture", executor: { kind: "powershell", command: "echo edit" } }
                dialog.openForEdit()
                verify(dialog.editMode)
                verifyInsets()
            } finally {
                dialog.close()
                backend.selectedTool = previousTool
            }
        }
        function test_commandEditorTemplatePreview() {
            const editor = createTemporaryObject(commandEditorComponent, harness, {controller: backend})
            verify(editor)
            editor.openForCreate("echo ${Name:old}", "powershell")
            tryVerify(() => editor.opened)
            compare(backend.previewCalls, 1)
            const chip = findChild(editor.contentItem, "commandEditorParameterChip")
            verify(chip)
            compare(chip.children[0].text, "文本 · Name [old]")
            const result = findChild(editor.contentItem, "commandEditorRenderedResult")
            verify(result.readOnly)
            verify(!result.visible)
            const toggle = findChild(editor.contentItem, "commandEditorPreviewResultToggle")
            verify(toggle, "preview toggle")
            const form = findChild(editor.contentItem, "commandEditorFormScroll").contentItem
            function revealInForm(item) {
                const y = item.mapToItem(form.contentItem, 0, 0).y
                form.contentY = Math.max(0, Math.min(y - form.height / 2, form.contentHeight - form.height))
            }
            revealInForm(toggle)
            click(toggle)
            tryVerify(() => result.visible)
            compare(result.text, "echo old")
            revealInForm(toggle)
            click(toggle)
            tryVerify(() => !result.visible)

            const script = findChild(editor.contentItem, "commandEditorScriptText")
            script.text = "invalid"
            compare(backend.previewCalls, 1)
            tryCompare(editor, "templatePreviewError", "invalid parameter type")
            const message = findChild(editor.contentItem, "commandEditorPreviewMessage")
            verify(message.visible)
            compare(message.text, "invalid parameter type")

            script.text = "echo tail"
            script.forceActiveFocus()
            script.cursorPosition = 5
            const insertButton = findChild(editor.contentItem, "commandEditorInsertParamButton")
            verify(insertButton, "snippet picker button")
            revealInForm(insertButton)
            click(insertButton)
            const popup = findChild(editor.contentItem, "commandEditorInsertParamPopup")
            tryVerify(() => popup.opened)
            compare(popup.contentItem.count, 11)
            tryVerify(() => popup.contentItem.itemAtIndex(0) !== null, 2000, "snippet delegate")
            click(popup.contentItem.itemAtIndex(0))
            tryCompare(script, "text", "echo ${参数名:默认值}tail")
            compare(script.selectedText, "参数名")
            verify(script.activeFocus)
            editor.close()
            tryCompare(editor, "visible", false)
        }
        function dragText(editor, rectA, rectB) {
            const a = Qt.point(Math.round(rectA.x), Math.round(rectA.y + rectA.height / 2))
            const b = Qt.point(Math.round(rectB.x), Math.round(rectB.y + rectB.height / 2))
            mousePress(editor, a.x, a.y, Qt.LeftButton)
            for (let step = 1; step <= 5; ++step)
                mouseMove(editor, a.x + (b.x - a.x) * step / 5,
                          a.y + (b.y - a.y) * step / 5, 30, Qt.LeftButton)
            mouseRelease(editor, b.x, b.y, Qt.LeftButton)
        }

        function test_scriptEditorMouseDragSelection() {
            const editor = createTemporaryObject(scriptEditorComponent, harness)
            verify(editor)
            const script = editor.textArea
            const viewport = findChild(editor, "scriptEditorViewport")
            for (const wrap of [false, true]) {
                editor.wordWrap = wrap
                for (const value of ["abcdefghijklmno", Array(36).fill("abcdefghijklmno").join("\n")]) {
                    editor.text = value
                    script.cursorPosition = 0
                    waitForRendering(editor)
                    const a = script.positionToRectangle(2)
                    const b = script.positionToRectangle(value.includes("\n") ? 38 : 12)
                    dragText(script, a, b)
                    compare(script.selectedText, value.substring(2, value.includes("\n") ? 38 : 12))
                    mouseClick(script, a.x, a.y + a.height / 2, Qt.RightButton)
                    const menu = findChild(script, "appTextEditMenu")
                    tryVerify(() => menu.opened)
                    compare(script.selectedText, value.substring(2, value.includes("\n") ? 38 : 12))
                    menu.close()
                    tryCompare(menu, "opened", false)
                }
                verify(viewport.contentHeight > viewport.height)
                const verticalBar = viewport.ScrollBar.vertical
                verify(verticalBar.size < 1)
                verticalBar.position = (1 - verticalBar.size) / 2
                tryVerify(() => viewport.contentY > 0)
                viewport.contentY = 0
                mouseWheel(viewport, viewport.width / 2, viewport.height / 2, 0, -120)
                tryVerify(() => viewport.contentY > 0)
                viewport.contentY = 0
                script.cursorPosition = 0
                const start = script.positionToRectangle(2)
                mousePress(script, start.x, start.y + start.height / 2)
                mouseMove(viewport, viewport.width / 2, viewport.height + 5, 50, Qt.LeftButton)
                const beforeScroll = viewport.contentY
                tryVerify(() => viewport.contentY > beforeScroll)
                mouseRelease(viewport, viewport.width / 2, viewport.height + 5, Qt.LeftButton)
                verify(script.selectedText.startsWith("cdefghijklmno"))
                verify(!findChild(editor, "scriptEditorEdgeTimer").running)
            }

            editor.text = "abcdefghijklmnopqrstuvwxyz".repeat(20)
            editor.wordWrap = false
            script.cursorPosition = 0
            waitForRendering(editor)
            verify(viewport.contentWidth > viewport.width)
            const horizontalBar = viewport.ScrollBar.horizontal
            verify(horizontalBar.size < 1)
            horizontalBar.position = (1 - horizontalBar.size) / 2
            tryVerify(() => viewport.contentX > 0)
            viewport.contentX = 0
            dragText(script, script.positionToRectangle(2), script.positionToRectangle(30))
            compare(script.selectedText, editor.text.substring(2, 30))
            const horizontalStart = script.positionToRectangle(2)
            mousePress(script, horizontalStart.x, horizontalStart.y + horizontalStart.height / 2)
            mouseMove(viewport, viewport.width + 5, horizontalStart.y + horizontalStart.height / 2, 50, Qt.LeftButton)
            const beforeHorizontalScroll = viewport.contentX
            tryVerify(() => viewport.contentX > beforeHorizontalScroll)
            mouseRelease(viewport, viewport.width + 5, horizontalStart.y + horizontalStart.height / 2, Qt.LeftButton)
            verify(script.selectedText.startsWith("cdefghijklmnopqrstuvwxyz"))
            editor.wordWrap = true
            compare(horizontalBar.policy, ScrollBar.AlwaysOff)
            compare(horizontalBar.size, 1)
            script.cursorPosition = 0
            viewport.contentY = 0
            waitForRendering(editor)
            const wrappedEnd = script.positionToRectangle(90)
            verify(wrappedEnd.y > script.positionToRectangle(2).y)
            dragText(script, script.positionToRectangle(2), wrappedEnd)
            compare(script.selectedText, editor.text.substring(2, 90))
            editor.visible = false
            const field = createTemporaryObject(parameterComponent, harness, {
                controller: backend, parameter: {id: "message", label: "Message", kind: "text", default: "abcdefghijklmno"},
                parameterValues: ({})
            })
            verify(field)
            tryVerify(() => field.item !== null)
            waitForRendering(field)
            const input = field.item
            function inputRect(position) {
                const rect = input.positionToRectangle(position)
                for (let x = Math.max(0, Math.floor(rect.x - 20)); x < rect.x + 30; ++x) {
                    if (input.positionAt(x, rect.y + rect.height / 2) === position)
                        return Qt.rect(x + 2, rect.y, rect.width, rect.height)
                }
                return rect
            }
            dragText(input, inputRect(2), inputRect(12))
            compare(input.selectedText, "cdefghijkl")
            const outside = inputRect(1)
            mouseClick(input, outside.x, outside.y + outside.height / 2, Qt.RightButton)
            const fieldMenu = findChild(input, "appTextEditMenu")
            tryVerify(() => fieldMenu.opened)
            compare(input.selectedText, "cdefghijkl")
            fieldMenu.close()
        }

        function test_scriptEditorKeyboardAndFindReplace() {
            const mock = createTemporaryObject(mockEditorComponent, harness)
            const editor = createTemporaryObject(scriptEditorComponent, harness, {editorController: mock})
            verify(editor)
            const script = editor.textArea
            compare(mock.attachCalls, 1)
            waitForRendering(editor)
            script.forceActiveFocus()
            script.text = "abc"
            script.cursorPosition = 1
            keyClick(Qt.Key_Tab)
            compare(script.text, "a    bc")
            script.text = "one\ntwo"
            script.selectAll()
            keyClick(Qt.Key_Tab)
            compare(script.text, "    one\n    two")
            compare(script.selectedText, script.text)
            keyClick(Qt.Key_Backtab, Qt.ShiftModifier)
            compare(script.text, "one\ntwo")
            script.text = "  if {"
            script.cursorPosition = script.length
            keyClick(Qt.Key_Return)
            compare(script.text, "  if {\n      ")
            script.text = "  one\ntwo"
            script.selectAll()
            keyClick(Qt.Key_Slash, Qt.ControlModifier)
            compare(script.text, "  # one\n# two")
            keyClick(Qt.Key_Slash, Qt.ControlModifier)
            compare(script.text, "  one\ntwo")
            editor.language = "batch"
            verify(mock.updateCalls > 0)
            keyClick(Qt.Key_Slash, Qt.ControlModifier)
            compare(script.text, "  REM one\nREM two")
            keyClick(Qt.Key_Slash, Qt.ControlModifier)
            compare(script.text, "  one\ntwo")
            script.cursorPosition = 3
            keyClick(Qt.Key_D, Qt.ControlModifier)
            compare(script.text, "  one\n  one\ntwo")
            script.text = "foo FOO foo"
            script.select(0, 3)
            keyClick(Qt.Key_F, Qt.ControlModifier)
            const findInput = findChild(editor, "scriptEditorFindInput")
            const count = findChild(editor, "scriptEditorFindCount")
            verify(findInput.activeFocus)
            compare(findInput.text, "foo")
            compare(count.text, "1 / 3")
            keyClick(Qt.Key_Return)
            compare(script.selectedText, "FOO")
            tryCompare(count, "text", "2 / 3")
            keyClick(Qt.Key_Return, Qt.ShiftModifier)
            compare(count.text, "1 / 3")
            const caseToggle = findChild(editor, "scriptEditorCaseToggle")
            waitForRendering(editor)
            click(caseToggle)
            tryCompare(count, "text", "1 / 2")
            keyClick(Qt.Key_Escape)
            verify(!editor.findBarOpen)
            keyClick(Qt.Key_H, Qt.ControlModifier)
            verify(editor.replaceExpanded)
            const replacement = findChild(editor, "scriptEditorReplaceInput")
            replacement.text = "bar"
            waitForRendering(editor)
            click(findChild(editor, "scriptEditorReplaceOneButton"))
            compare(script.text, "bar FOO foo")
            click(findChild(editor, "scriptEditorReplaceAllButton"))
            compare(script.text, "bar FOO bar")
            compare(count.text, "0 / 0")
            editor.closeFind()
            const initialSize = editor.editorFontSize
            keyClick(Qt.Key_Equal, Qt.ControlModifier)
            compare(editor.editorFontSize, initialSize + 1)
            keyClick(Qt.Key_Minus, Qt.ControlModifier)
            compare(editor.editorFontSize, initialSize)
            keyClick(Qt.Key_Plus, Qt.ControlModifier)
            keyClick(Qt.Key_0, Qt.ControlModifier)
            compare(editor.editorFontSize, initialSize)
            const viewport = findChild(editor, "scriptEditorViewport")
            mouseWheel(viewport, viewport.width / 2, viewport.height / 2, 0, 120, Qt.NoButton, Qt.ControlModifier)
            compare(editor.editorFontSize, initialSize + 1)
            keyClick(Qt.Key_0, Qt.ControlModifier)
            const saveSpy = createTemporaryObject(signalSpyComponent, harness, {target: editor, signalName: "saveRequested"})
            keyClick(Qt.Key_S, Qt.ControlModifier)
            compare(saveSpy.count, 1)
            script.text = "left right"
            script.select(5, 10)
            const drop = findChild(editor, "scriptEditorFileDropArea")
            drop.insertUrls(["file:///C:/fixture.txt"])
            compare(script.text, "left " + drop.localPath("file:///C:/fixture.txt"))
            verify(script.canUndo)
            compare(script.cursorPosition, script.length)
            script.text = "abcdefghij".repeat(30) + "\nsecond logical line"
            script.cursorPosition = 0
            const wrapToggle = findChild(editor, "scriptEditorWrapToggle")
            compare(script.wrapMode, TextEdit.NoWrap)
            verify(viewport.contentWidth > viewport.width)
            const r1 = script.positionToRectangle(0)
            const r2 = script.positionToRectangle(301)
            verify(r2.y < r1.y + r1.height * 1.8)
            viewport.contentX = 120
            compare(viewport.contentX, 120)
            click(wrapToggle)
            verify(editor.wordWrap)
            compare(script.wrapMode, TextEdit.Wrap)
            verify(script.width <= viewport.width + 1)
            verify(viewport.contentWidth <= viewport.width + 1)
            compare(viewport.contentX, 0)
            verify(script.positionToRectangle(301).y >= r1.y + r1.height * 2.5)
            const second = findChild(editor, "scriptEditorLineNumber_2")
            tryCompare(second, "y", script.positionToRectangle(301).y - viewport.contentY)
            const wrappedY = script.positionToRectangle(301).y
            editor.width = 340
            tryVerify(() => script.width === viewport.width && script.positionToRectangle(301).y > wrappedY)
            tryCompare(second, "y", script.positionToRectangle(301).y - viewport.contentY)
            editor.width = 600
            tryVerify(() => script.width === viewport.width && script.positionToRectangle(301).y === wrappedY)
            tryCompare(second, "y", wrappedY - viewport.contentY)
            script.cursorPosition = 100
            const highlight = findChild(editor, "scriptEditorCurrentLineHighlight")
            compare(highlight.y, script.cursorRectangle.y)
            compare(highlight.height, script.cursorRectangle.height)
            compare(highlight.width, script.width)
            click(wrapToggle)
            verify(!editor.wordWrap)
            compare(script.wrapMode, TextEdit.NoWrap)
            verify(viewport.contentWidth > viewport.width)
            verify(script.positionToRectangle(301).y < r1.y + r1.height * 1.8)
            tryCompare(second, "y", script.positionToRectangle(301).y - viewport.contentY)
            const unwrappedWidth = viewport.contentWidth
            editor.width = 340
            tryVerify(() => viewport.width < 340 && viewport.contentWidth === unwrappedWidth)
            editor.width = 600
            tryVerify(() => viewport.width > 500 && viewport.contentWidth === unwrappedWidth)
            script.text = "short line"
            tryCompare(viewport, "contentWidth", viewport.width)
            compare(script.width, viewport.width)
            compare(viewport.contentX, 0)
            script.text = "word with spaces ".repeat(25) + "\nsecond logical line"
            script.cursorPosition = 0
            const secondStart = script.text.indexOf("\n") + 1
            click(wrapToggle)
            verify(script.positionToRectangle(secondStart).y >= r1.y + r1.height * 2.5)
            tryCompare(findChild(editor, "scriptEditorLineNumber_2"), "y", script.positionToRectangle(secondStart).y - viewport.contentY)
        }

        function test_scriptEditorExtractJumpExpandGuardExternal() {
            const mock = createTemporaryObject(mockEditorComponent, harness)
            const dialog = createTemporaryObject(commandEditorComponent, harness, {controller: backend, editorController: mock})
            verify(dialog)
            dialog.openForCreate("VIN123", "powershell")
            tryVerify(() => dialog.opened)
            const script = findChild(dialog.contentItem, "commandEditorScriptText")
            const title = findChild(dialog.contentItem, "commandEditorTitleField")
            verify(!dialog.hasUnsavedChanges)
            verify(mock.attachCalls > 0)
            script.selectAll()
            const selectionRect = script.positionToRectangle(2)
            mouseClick(script, selectionRect.x, selectionRect.y + selectionRect.height / 2, Qt.RightButton)
            const contextMenu = findChild(script, "appTextEditMenu")
            tryVerify(() => contextMenu.opened)
            compare(script.selectedText, "VIN123")
            const extractAction = contextMenu.itemAt(contextMenu.count - 1)
            verify(extractAction.enabled)
            waitForRendering(contextMenu.contentItem)
            click(extractAction)
            tryCompare(contextMenu, "opened", false)
            compare(script.text, "${参数名:VIN123}")
            compare(script.selectedText, "参数名")
            tryVerify(() => dialog.templatePreviewParameters.length === 1)
            const chip = findChild(dialog.contentItem, "commandEditorParameterChip")
            waitForRendering(dialog.contentItem)
            const scroll = findChild(dialog.contentItem, "commandEditorFormScroll")
            mouseWheel(scroll, scroll.width / 2, scroll.height - 10, 0, -120)
            tryVerify(() => scroll.contentItem.contentY > 0)
            scroll.contentItem.contentY = Math.max(0, scroll.contentItem.contentHeight - scroll.contentItem.height)
            waitForRendering(dialog.contentItem)
            click(chip)
            compare(script.selectedText, "${参数名:VIN123}")
            scroll.contentItem.contentY = 0
            script.text = "VIN123"
            script.selectAll()
            click(findChild(dialog.contentItem, "commandEditorInsertParamButton"))
            const popup = findChild(dialog.contentItem, "commandEditorInsertParamPopup")
            tryVerify(() => popup.opened)
            tryVerify(() => popup.contentItem.itemAtIndex(0) !== null)
            click(popup.contentItem.itemAtIndex(0))
            compare(script.text, "${参数名:VIN123}")
            compare(script.selectedText, "参数名")
            const normalWidth = dialog.width
            click(findChild(dialog.contentItem, "commandEditorExpandButton"))
            verify(dialog.expandedEditor)
            tryCompare(dialog, "expandProgress", 1)
            verify(dialog.width > normalWidth)
            verify(!title.visible)
            click(findChild(dialog.contentItem, "commandEditorExpandButton"))
            verify(!dialog.expandedEditor)
            tryCompare(dialog, "expandProgress", 0)
            verify(title.visible)
            click(findChild(dialog.contentItem, "commandEditorExpandButton"))
            verify(dialog.expandedEditor)
            tryCompare(dialog, "expandProgress", 1)
            verify(waitForPolish(harness.Window.window))
            click(findChild(dialog.contentItem, "commandEditorExternalEditButton"))
            verify(mock.externalEditActive)
            compare(mock.openedContent, script.text)
            tryCompare(dialog, "stopSyncProgress", 1)
            verify(findChild(dialog.contentItem, "commandEditorExternalBanner").visible)
            mock.externalContentUpdated("echo ${Name:old}")
            compare(script.text, "echo ${Name:old}")
            compare(dialog.templatePreviewResult, "echo old")
            click(findChild(dialog.contentItem, "commandEditorStopExternalButton"))
            verify(!mock.externalEditActive)
            tryCompare(dialog, "stopSyncProgress", 0)
            tryCompare(findChild(dialog.contentItem, "commandEditorExternalBanner"), "visible", false)
            click(findChild(dialog.contentItem, "commandEditorExternalEditButton"))
            verify(mock.externalEditActive)
            const hostWindow = harness.Window.window
            hostWindow.requestActivate()
            tryCompare(hostWindow, "active", true)
            script.forceActiveFocus()
            keyClick(Qt.Key_Escape)
            const confirm = findChild(dialog, "commandEditorDiscardConfirm")
            tryVerify(() => confirm.opened)
            click(findChild(confirm.contentItem, "commandEditorKeepEditingButton"))
            tryCompare(confirm, "visible", false)
            verify(script.activeFocus)
            verify(dialog.opened)
            dialog.requestClose()
            tryVerify(() => confirm.opened)
            click(findChild(confirm.contentItem, "commandEditorConfirmDiscardButton"))
            tryCompare(dialog, "visible", false)
            tryCompare(mock, "externalEditActive", false)
            compare(mock.stopCalls, 2)
        }

        function test_parameterDefaultKinds_data() {
            return [
                {tag: "text", kind: "text", old: "old", value: "new"},
                {tag: "multiline", kind: "multiline", old: "old", value: "new\nline"},
                {tag: "integer", kind: "integer", old: "1", value: "2"},
                {tag: "number", kind: "number", old: "1.2", value: "2.5"},
                {tag: "file", kind: "file", old: "old.txt", value: "new.txt"},
                {tag: "directory", kind: "directory", old: "old", value: "new"},
                {tag: "secret", kind: "secret", old: "old", value: "new"},
                {tag: "boolean_true", kind: "boolean", old: "false", value: true},
                {tag: "boolean_false", kind: "boolean", old: true, value: false},
                {tag: "choice", kind: "choice", old: "a", value: "b"},
                {tag: "radio", kind: "radio", old: "a", value: "b"}
            ]
        }
        function test_parameterDefaultKinds(data) {
            const parameter = {id: "value", label: "Value", kind: data.kind, default: data.old,
                               options: [{label: "First", value: "a"}, {label: "Second", value: "b"}]}
            const field = createTemporaryObject(parameterComponent, harness, {
                controller: backend, parameter: parameter, parameterValues: ({})
            })
            verify(field)
            tryVerify(() => field.item !== null)
            verify(!field.dirty)
            const saved = createTemporaryObject(signalSpyComponent, harness, {target: field, signalName: "defaultSaved"})
            const edited = createTemporaryObject(signalSpyComponent, harness, {target: field, signalName: "valueEdited"})
            waitForRendering(field)
            if (data.kind === "boolean")
                mouseClick(field.item, 22, field.item.height / 2)
            else if (data.kind === "choice")
                field.item.currentIndex = 1
            else if (data.kind === "radio")
                click(byText(field.item, "Second"))
            else
                field.item.text = data.value
            tryVerify(() => field.dirty)
            compare(edited.count, 1)
            compare(edited.signalArguments[0][0], "value")
            click(findChild(field.item, "parameterDefaultButton"))
            compare(backend.savedDefaults.value, data.value)
            compare(saved.count, 1)
            compare(Array.from(saved.signalArguments[0]), ["value", true])
            field.parameter = Object.assign({}, parameter, {default: data.value})
            tryVerify(() => !field.dirty)
            field.parameterValues = {value: data.old}
            tryVerify(() => field.dirty)
            compare(field.normalizedValue(field.item.valueForDefault), field.normalizedValue(data.old))
            field.parameterValues = {value: data.value}
            tryVerify(() => !field.dirty)
            backend.saveDefaultsOk = false
            click(findChild(field.item, "parameterDefaultButton"))
            compare(Array.from(saved.signalArguments[1]), ["value", false])
        }
        function test_parameterRadioGroupAlignsWrappedColumnsAndPadding() {
            const labels = ["慢思考", "快思考", "收起", "展开", "隐藏"]
            const group = createTemporaryObject(parameterRadioGroupComponent, harness, {
                options: labels
            })
            verify(group)
            tryVerify(() => group.implicitHeight > 0)
            waitForRendering(group)
            const flow = findChild(group, "parameterRadioChoices")
            verify(flow)
            const items = labels.map(label => findChild(group, "parameterRadioOption_" + label))
            for (const item of items)
                verify(item && item.width > 0 && item.height > 0 && item.visible)
            // Wrapped into exactly two rows, preserving model order.
            const row1 = items.filter(item => Math.abs(item.y - items[0].y) < 1)
            const row2 = items.filter(item => item.y - items[0].y >= 1)
            compare(row1.map(item => item.text), ["慢思考", "快思考", "收起"])
            compare(row2.map(item => item.text), ["展开", "隐藏"])
            // Wrapped rows share pixel-aligned columns.
            tryCompare(items[3], "x", items[0].x)
            tryCompare(items[4], "x", items[1].x)
            // Container padding: >= 8px above row 1 and below row 2.
            verify(items[0].y + flow.y >= 8)
            const last = items[4]
            verify(group.height - (flow.y + last.y + last.height) >= 8)
            // Refined 16x16 radio indicator.
            compare(items[0].indicator.width, 16)
            compare(items[0].indicator.height, 16)
        }
        function test_modernDefaultDrawer() {
            const originalMotionPreferences = Theme.motionPreferences
            try {
                Theme.motionPreferences = testMotionPreferences
                testMotionPreferences.reducedMotion = true
                drawerBackend.openCardIds = []
                drawerBackend.expanded = true
                const drawer = createTemporaryObject(modernDrawerComponent, harness)
                verify(drawer)
                const window = findChild(drawer, "floatingScriptPanelWindow")
                tryCompare(window, "revealProgress", 1)
                const tip = findChild(drawer, "floatingDrawerTip")
                compare(tip.width, 40)
                compare(tip.height, 56)
                compare(drawerBackend.attachedDimensions, [40, 56, 304, 440])
                tryCompare(findChild(drawer, "floatingPanelSurface"), "width", 304)
                const animation = findChild(drawer, "floatingPanelSlideAnimation")
                compare(animation.duration, 0)
                const dot = findChild(drawer, "floatingTipActiveDot")
                const badge = findChild(drawer, "floatingOpenCountBadge")
                verify(!dot.visible && !badge.visible)
                const recall = findChild(drawer, "floatingRecallAllButton")
                verify(!recall.enabled)
                compare(recall.opacity, 0.45)
                drawerBackend.openCardIds = ["custom.modern"]
                tryVerify(() => dot.visible && badge.visible)
                const list = findChild(drawer, "floatingScriptList")
                tryVerify(() => list.collectionView && list.collectionView.itemAtIndex(0))
                const row = list.collectionView.itemAtIndex(0)
                compare(row.height, 40)
                compare(findChild(drawer, "scriptListSearch").height, 34)
                const pin = findChild(drawer, "floatingPinButton")
                const collapse = findChild(drawer, "floatingCollapseButton")
                compare(pin.width, 30)
                compare(recall.disabledOpacity, 0.45)
                mouseMove(collapse, collapse.width / 2, collapse.height / 2)
                tryVerify(() => collapse.hovered)
                compare(collapse.contentColor, Theme.textPrimary)
                compare(pin.contentColor, Theme.textSecondary)
                compare(recall.contentColor, Theme.textSecondary)
                mouseMove(recall, recall.width / 2, recall.height / 2)
                tryVerify(() => recall.hovered)
                compare(recall.contentColor, Theme.textPrimary)
                // Activation opens the card immediately while the background moves.
                testMotionPreferences.reducedMotion = false
                const marker = findChild(list.collectionView, "scriptListSelectionBackground")
                compare(marker.color, Theme.listSelected)
                compare(marker.border.width, 1)
                tryVerify(() => list.collectionView.itemAtIndex(1) !== null)
                const second = list.collectionView.itemAtIndex(1)
                mouseClick(second, second.width / 2, second.height / 2)
                compare(drawerBackend.launchedToolId, "custom.second")
                compare(drawerTools.selectedToolId, "custom.second")
                compare(marker.border.width, 0)
                verify(marker._visualRect.y < second.selectionRect.y)
                tryCompare(marker, "_visualRect", second.selectionRect)

                testMotionPreferences.reducedMotion = true
                mouseClick(row, row.width / 2, row.height / 2)
                compare(drawerBackend.launchedToolId, "custom.modern")
                compare(marker._visualRect, row.selectionRect)
                compare(marker.border.width, 1)
                drawerBackend.collapse()
                tryCompare(window, "revealProgress", 0)
            } finally {
                drawerTools.select("custom.modern")
                drawerBackend.openCardIds = []
                testMotionPreferences.reducedMotion = false
                Theme.motionPreferences = originalMotionPreferences
            }
        }

        function test_modernNativeFrameCard() {
            backend.selectedTool = {id: "custom.modern", title: "Native frame fixture",
                section: "custom", workspace: "command", executor: {kind: "powershell"}, parameters: []}
            const card = createTemporaryObject(modernCardComponent, harness, {
                toolController: backend, deviceController: backend, toolId: "custom.modern",
                backdropBackend: nativeCardBackdrop
            })
            verify(card)
            verify(card.nativeCardFrame)
            const loader = findChild(card, "recentToolFormLoader")
            loader.active = true
            tryCompare(loader, "status", Loader.Ready)
            card.visible = true
            const surface = findChild(loader.item, "recentToolCardSurface")
            compare(surface.border.width, 0)
            compare(surface.radius, 0)
            const header = findChild(loader.item, "recentToolTitleBar")
            compare(header.y, 0)
            compare(header.height, 50)
            const title = findChild(header, "recentToolTitle")
            fuzzyCompare(title.mapToItem(header, 0, title.height / 2).y, header.height / 2, 1)
            verify(!findChild(loader.item, "recentToolCardSurface").border.width)
            // No description: the strip stays collapsed under the title bar.
            verify(!findChild(loader.item, "recentToolDescriptionStrip").visible)
            card.dismissCard()
            tryCompare(card, "closing", true)
            verify(!card.visible)
        }

        function verifyConsoleCorners(consolePanel, collapsed) {
            const header = findChild(consolePanel, "customConsoleHeader").parent
            const divider = findChild(header, "customConsoleDivider")
            const expectedRadius = collapsed ? consolePanel.radius : 0
            compare(header.bottomLeftRadius, expectedRadius)
            compare(header.bottomRightRadius, expectedRadius)
            compare(divider.visible, !collapsed)
        }

        function test_modernDefaultCard() {
            backend.selectedTool = {id: "custom.modern", title: "Modern fixture",
                section: "custom", workspace: "command", executor: {kind: "powershell"},
                description: "Compact card", parameters: []}
            const card = createTemporaryObject(modernCardComponent, harness, {
                toolController: backend, deviceController: backend, toolId: "custom.modern"
            })
            verify(card)
            compare(card.width, 368)
            compare(card.height, Math.min(476, Screen.height - 80))
            verify(!card.nativeCardFrame)
            const loader = findChild(card, "recentToolFormLoader")
            loader.active = true
            card.visible = true
            tryCompare(loader, "status", Loader.Ready)
            const content = loader.item
            const surface = findChild(content, "recentToolCardSurface")
            compare(surface.border.width, 1)
            compare(surface.radius, Theme.radiusMedium)
            const header = findChild(content, "recentToolTitleBar")
            compare(header.height, 50)
            compare(findChild(header, "recentToolAppIcon").width, 32)
            compare(findChild(header, "recentToolPinButton").height, 28)
            compare(findChild(header, "recentToolCloseButton").height, 28)
            // Plan B: the title bar is a clean single row — no executor badge
            // pill and no inline description below the title.
            const title = findChild(header, "recentToolTitle")
            compare(title.text, "Modern fixture")
            compare(title.font.pixelSize, 15)
            verify(!findChild(header, "recentToolExecutorBadge"))
            // The description moved into its own strip under the title bar.
            const strip = findChild(content, "recentToolDescriptionStrip")
            verify(strip.visible)
            const description = findChild(content, "recentToolDescription")
            verify(description.visible)
            compare(description.text, "Compact card")
            compare(description.maximumLineCount, 2)
            tryCompare(strip, "height", description.implicitHeight + Theme.space16)
            const actions = findChild(content, "recentToolActionRow")
            verify(!actions.visible)
            const footer = findChild(content, "standardCardFooter")
            const run = findChild(content, "recentToolRunButton")
            verify(footer.visible && run.visible)
            compare(footer.height, 44)
            compare(run.height, 30)
            backend.selectedTool = Object.assign({}, backend.selectedTool, {uses_android_device: true})
            tryVerify(() => actions.visible)
            const selector = findChild(content, "recentToolDeviceSelector")
            compare(selector.controlHeight, 32)
            tryCompare(actions, "height", 32 + Theme.space12)
            backend.selectedTool = Object.assign({}, backend.selectedTool, {
                uses_android_device: false, requires_android_device: true
            })
            tryVerify(() => actions.visible)
            backend.selectedTool = Object.assign({}, backend.selectedTool, {requires_android_device: false})
            tryVerify(() => !actions.visible)
            const panel = findChild(content, "customToolDetailPanel")
            const consolePanel = findChild(panel, "customConsolePanel")
            // The fractional description-strip height gets rounded per layout row.
            tryVerify(() => Math.abs(panel.height - (surface.height - 2 * surface.border.width
                - header.height - strip.height - footer.height)) <= 1.5)
            verify(panel.cardMode && panel.splitConsole)
            compare(panel.panelPadding, 14)
            compare(panel.separatorHeight, Theme.space8)
            compare(findChild(panel, "customParameterEmptyState").height, 36)
            verify(panel.consoleExpanded)
            tryCompare(panel, "consoleReveal", 1)
            compare(consolePanel.height, consolePanel.maximumSplitHeight)
            verify(consolePanel.height >= 200)
            const bottom = consolePanel.y + consolePanel.height
            findChild(panel, "customConsoleToggle").clicked()
            tryCompare(consolePanel, "height", 34)
            verifyConsoleCorners(consolePanel, true)
            findChild(panel, "customConsoleToggle").clicked()
            tryCompare(panel, "consoleReveal", 1)
            verifyConsoleCorners(consolePanel, false)
            compare(consolePanel.height, consolePanel.maximumSplitHeight)
            compare(consolePanel.y + consolePanel.height, bottom)
            const splitHeight = consolePanel.height
            const maximize = findChild(panel, "customConsoleMaximizeButton")
            maximize.clicked()
            tryCompare(panel, "consoleMaximizeProgress", 1)
            compare(consolePanel.height, panel.height - 2 * panel.panelPadding)
            compare(consolePanel.y + consolePanel.height, bottom)
            compare(findChild(panel, "customParameterPanel").opacity, 0)
            maximize.clicked()
            tryCompare(panel, "consoleMaximizeProgress", 0)
            tryVerify(() => Math.abs(consolePanel.height - splitHeight) < 0.1)
            const revealAnimation = findChild(panel, "customConsoleRevealAnimation")
            const maximizeAnimation = findChild(panel, "customConsoleMaximizeAnimation")
            compare(revealAnimation.easing.type, Easing.BezierSpline)
            compare(maximizeAnimation.easing.type, Easing.BezierSpline)
            // Changing mode must not leak the standard card's easing into the split console.
            panel.cardMode = false
            compare(revealAnimation.easing.type, Easing.InOutCubic)
            compare(maximizeAnimation.easing.type, Easing.InOutCubic)
            panel.cardMode = true
            backend.selectedTool = Object.assign({}, backend.selectedTool, {
                id: "custom.modern.parameters",
                parameters: [{id: "name", label: "名称", kind: "text", required: true, default: ""}]
            })
            verify(!panel.consoleExpanded)
            panel.consoleExpanded = true
            // tryCompare on a real value can succeed one frame before the
            // easing curve reaches its exact endpoint. Height uses both tracks.
            tryVerify(() => panel.consoleReveal === 1 && panel.consoleMaximizeProgress === 0)
            compare(panel.consoleHeightRatioCard, 0.54)
            compare(consolePanel.height, Math.max(consolePanel.minimumSplitHeight,
                Math.min(consolePanel.maximumSplitHeight, panel.height * 0.54)))
            run.clicked()
            compare(backend.runCalls, 0)
            compare(panel.missingParameterIds, ["name"])
            verify(findChild(panel, "customParameterMissingHint_name").visible)
            findChild(panel, "customParameterInput_name").item.text = "fixture"
            run.clicked()
            compare(backend.runCalls, 1)
            const originalMotionPreferences = Theme.motionPreferences
            try {
                Theme.motionPreferences = testMotionPreferences
                testMotionPreferences.reducedMotion = true
                verify(Theme.reducedMotion)
                compare(findChild(panel, "customConsoleRevealAnimation").duration, 0)
                compare(findChild(panel, "customConsoleMaximizeAnimation").duration, 0)
                panel.consoleExpanded = false
                compare(panel.consoleReveal, 0)
                backend.running = true
                verify(findChild(content, "recentToolRunningDot").visible)
                verify(panel.consoleExpanded)
                backend.running = false
                backend.selectedTool = Object.assign({}, backend.selectedTool, {
                    id: "custom.modern.empty", parameters: []
                })
                verify(panel.consoleExpanded)
                compare(consolePanel.height, consolePanel.maximumSplitHeight)
                // An empty description collapses the strip back under the title bar.
                backend.selectedTool = Object.assign({}, backend.selectedTool, {description: ""})
                tryVerify(() => !strip.visible)
                verify(description.text.length === 0)
            } finally {
                backend.running = false
                testMotionPreferences.reducedMotion = false
                Theme.motionPreferences = originalMotionPreferences
                card.visible = false
            }
        }

        function test_recentToolEscDismissesCard() {
            backend.selectedTool = {id: "custom.modern", title: "Esc fixture",
                section: "custom", workspace: "command", executor: {kind: "powershell"},
                description: "Esc dismisses this card", uses_android_device: true,
                parameters: []}
            const card = createTemporaryObject(modernCardComponent, harness, {
                toolController: backend, deviceController: backend, toolId: "custom.modern"
            })
            verify(card)
            const loader = findChild(card, "recentToolFormLoader")
            loader.active = true
            card.visible = true
            tryCompare(loader, "status", Loader.Ready)
            const content = loader.item
            const dismissed = createTemporaryObject(signalSpyComponent, harness,
                {target: card, signalName: "dismissed"})
            card.requestActivate()
            tryCompare(card, "active", true, 5000)
            // An open device popup swallows the first Esc press.
            const selector = findChild(content, "recentToolDeviceSelector")
            selector.openDeviceMenu()
            tryCompare(selector, "popupVisible", true)
            verify(content.hasOpenPopup)
            keyClick(Qt.Key_Escape)
            tryCompare(selector, "popupVisible", false)
            verify(!content.hasOpenPopup)
            verify(card.visible)
            compare(dismissed.count, 0)
            // With no popup left, Esc dismisses the card and emits dismissed.
            keyClick(Qt.Key_Escape)
            tryCompare(card, "closing", true)
            verify(!card.visible)
            compare(dismissed.count, 1)
            compare(dismissed.signalArguments[0][0], "custom.modern")
        }

        function test_floatingPanelModeLauncher() {
            drawerBackend.style = "panel"
            drawerBackend.expanded = false
            drawerBackend.openCardIds = []
            drawerBackend.runningScriptCount = 0
            drawerBackend.openPaletteCalls = 0
            try {
                const drawer = createTemporaryObject(modernDrawerComponent, harness)
                verify(drawer)
                const window = findChild(drawer, "floatingScriptPanelWindow")
                verify(window)
                const tip = findChild(drawer, "floatingDrawerTip")
                compare(tip.width, 40)
                compare(tip.height, 56)
                compare(drawerBackend.attachedDimensions, [40, 56, 304, 440])
                // The panel notch never reveals the drawer surface.
                tryCompare(window, "revealProgress", 0)
                verify(!findChild(drawer, "floatingPanelSurface").visible)
                const dot = findChild(drawer, "floatingTipActiveDot")
                verify(!dot.visible)
                drawerBackend.runningScriptCount = 2
                tryVerify(() => dot.visible)
                // A click (without dragging) toggles the command palette.
                const grip = findChild(drawer, "floatingDragGrip")
                mouseClick(grip, grip.width / 2, grip.height / 2)
                compare(drawerBackend.openPaletteCalls, 1)
                compare(drawerBackend.expanded, false)
            } finally {
                drawerBackend.style = "card"
                drawerBackend.runningScriptCount = 0
                drawerBackend.expanded = true
            }
        }

        function test_splitScriptDetail() {
            backend.consoleText = ""
            const panel = createTemporaryObject(detailPanelComponent, harness, {
                controller: backend, androidBackend: backend, parentWindow: harness.Window.window,
                splitConsole: true, actionsInTitleBar: true, consoleExpanded: true, consoleHeightRatio: 1,
                displayedTool: {id: "custom.fixture", title: "Fixture", description: " ",
                    executor: {kind: "powershell"},
                    parameters: [{id: "body", label: "Body", kind: "multiline", required: true, default: "saved"}]},
                parameterValues: ({})
            })
            verify(panel)
            waitForRendering(panel)
            const subtitle = findChild(panel, "customScriptDescription")
            verify(!subtitle.visible)
            const area = findChild(panel, "customParameterArea")
            const form = findChild(panel, "customParameterForm")
            const firstRow = findChild(panel, "customParameterRow_body")
            const section = findChild(panel, "customParameterSectionHeader")
            tryVerify(() => form.firstItemHeight >= firstRow.height)
            tryVerify(() => area.height >= section.height + Theme.space8 + form.firstItemHeight)
            panel.missingParameterIds = ["body"]
            tryVerify(() => findChild(panel, "customParameterMissingHint_body").visible)
            tryVerify(() => form.firstItemHeight > firstRow.height)
            tryVerify(() => area.height >= section.height + Theme.space8 + form.firstItemHeight)
            const reset = findChild(panel, "customParameterResetButton")
            verify(!reset.visible)
            findChild(panel, "customParameterInput_body").item.text = "edited"
            tryVerify(() => reset.visible)
            const dot = findChild(panel, "parameterDirtyDot_body")
            tryVerify(() => dot.visible)
            compare(form.dirtyParameterCount, 1)
            compare(findChild(panel, "customParameterDirtyCount").text, "已修改 1 项")
            const fieldReset = findChild(findChild(panel, "customParameterInput_body").item, "parameterResetButton")
            compare(fieldReset.text, "恢复默认值：saved")
            click(fieldReset)
            tryVerify(() => !dot.visible)
            findChild(panel, "customParameterInput_body").item.text = "edited again"
            tryVerify(() => reset.visible)
            click(reset)
            tryCompare(findChild(panel, "customParameterInput_body").item, "text", "saved")
            compare(form.dirtyParameterCount, 0)
            verify(!dot.visible)
            tryVerify(() => !reset.visible)
            tryCompare(form, "firstItemHeight", firstRow.height)
            waitForRendering(panel)
            const maximize = findChild(panel, "customConsoleMaximizeButton")
            const consolePanel = findChild(panel, "customConsolePanel")
            const formPanel = findChild(panel, "customParameterPanel")
            const toast = createTemporaryObject(signalSpyComponent, harness, {target: panel, signalName: "toastRequested"})
            const normalHeight = consolePanel.height
            click(maximize)
            compare(panel.consoleMaximized, true)
            compare(Array.from(toast.signalArguments[0]), ["已最大化控制台，点击「还原」恢复分栏", false])
            tryCompare(formPanel, "height", 0)
            tryCompare(consolePanel, "height", panel.height)
            click(maximize)
            compare(panel.consoleMaximized, false)
            compare(Array.from(toast.signalArguments[1]), ["已还原脚本详情分栏", false])
            tryCompare(consolePanel, "height", normalHeight)
            tryVerify(() => area.height >= form.firstItemHeight)
            click(maximize)
            tryCompare(panel, "consoleMaximizeProgress", 1)
            click(findChild(panel, "customConsoleToggle"))
            compare(panel.consoleMaximized, false)
            compare(panel.consoleExpanded, false)
            tryCompare(panel, "consoleReveal", 0)
            tryCompare(panel, "consoleMaximizeProgress", 0)
            verifyConsoleCorners(consolePanel, true)
            panel.consoleExpanded = true
            tryCompare(panel, "consoleReveal", 1)
            verifyConsoleCorners(consolePanel, false)
            const handle = findChild(panel, "customConsoleResizeHandle")
            const hint = findChild(panel, "customConsoleDragHintPill")
            const hintText = findChild(panel, "customConsoleDragHintText")
            mousePress(handle, handle.width / 2, handle.height / 2)
            mouseMove(handle, handle.width / 2, handle.height / 2 - 12, 50, Qt.LeftButton)
            tryVerify(() => hint.visible)
            compare(hintText.text, "已达防裁剪下限 · 完整保留第 1 个参数")
            mouseMove(handle, handle.width / 2, handle.height / 2 - 35, 50, Qt.LeftButton)
            tryCompare(hintText, "text", "继续上拖将磁吸最大化控制台（不裁剪参数）")
            mouseMove(handle, handle.width / 2, handle.height / 2 - 70, 50, Qt.LeftButton)
            tryCompare(panel, "consoleMaximized", true)
            mouseRelease(panel)
            compare(Array.from(toast.signalArguments[3]), ["已磁吸切换为「控制台最大化」，点击「还原」恢复分栏", false])
            tryCompare(hint, "visible", false)
            tryCompare(consolePanel, "height", panel.height)
            tryCompare(formPanel, "height", 0)
            panel.displayedTool = Object.assign({}, panel.displayedTool, {id: "custom.other"})
            tryCompare(panel, "consoleMaximized", false)
            tryCompare(panel, "consoleMaximizeProgress", 0)
            const copy = findChild(panel, "customConsoleCopyButton")
            const clear = findChild(panel, "customConsoleClearButton")
            verify(!copy.enabled && !clear.enabled)
            backend.consoleText = "fixture output"
            tryVerify(() => copy.enabled && clear.enabled)
            const lineCount = findChild(panel, "customConsoleLineCount")
            tryCompare(lineCount, "text", "1 行")
            toast.clear()
            click(copy)
            compare(backend.copiedText, "fixture output")
            compare(Array.from(toast.signalArguments[0]), ["已复制控制台输出", false])
            panel.displayedTool = Object.assign({}, panel.displayedTool, {id: "custom.third"})
            backend.consoleText = "fixture output from third"
            tryCompare(findChild(panel, "customConsoleText"), "text", backend.consoleText)
            backend.consoleText += "\nsecond line\n"
            tryCompare(lineCount, "text", "2 行")
            click(clear)
            tryVerify(() => !copy.enabled && !clear.enabled)
            panel.displayedTool = {id: "custom.empty", title: "Empty", parameters: []}
            tryVerify(() => findChild(panel, "customParameterEmptyState").visible)
            panel.displayedTool = ({})
            tryVerify(() => subtitle.visible)
            compare(subtitle.text, "选择脚本以查看参数、运行状态和输出")
        }
        function test_parameterDirtyCountAndIndependentReset() {
            const panel = createTemporaryObject(detailPanelComponent, harness, {
                controller: backend, androidBackend: backend, parentWindow: harness.Window.window,
                splitConsole: true, displayedTool: {id: "custom.fixture", title: "Fixture",
                    parameters: [{id: "a", label: "A", kind: "text", default: "first"},
                                 {id: "b", label: "B", kind: "text", default: "second"}]},
                parameterValues: ({a: "first", b: "second"})
            })
            verify(panel)
            const form = findChild(panel, "customParameterForm")
            const a = findChild(panel, "customParameterInput_a")
            const b = findChild(panel, "customParameterInput_b")
            tryVerify(() => a.item && b.item)
            panel.parameterValues = {a: "", b: "working"}
            tryCompare(form, "dirtyParameterCount", 2)
            tryCompare(a.item, "text", "")
            verify(findChild(panel, "parameterDirtyDot_a").visible)
            verify(findChild(panel, "parameterDirtyDot_b").visible)
            click(findChild(a.item, "parameterResetButton"))
            tryCompare(form, "dirtyParameterCount", 1)
            compare(a.item.text, "first")
            compare(b.item.text, "working")
            verify(!findChild(panel, "parameterDirtyDot_a").visible)
            verify(findChild(panel, "parameterDirtyDot_b").visible)
            backend.refreshSavedDefaults = values => {
                panel.displayedTool = Object.assign({}, panel.displayedTool, {
                    parameters: panel.displayedTool.parameters.map(p =>
                        values[p.id] === undefined ? p : Object.assign({}, p, {default: values[p.id]}))
                })
            }
            click(findChild(b.item, "parameterDefaultButton"))
            tryCompare(form, "dirtyParameterCount", 0)
            verify(!findChild(panel, "parameterDirtyDot_b").visible)
        }
        function test_requiredParameterValidation() {
            const panel = createTemporaryObject(detailPanelComponent, harness, {
                controller: backend, androidBackend: backend, parentWindow: harness.Window.window,
                displayedTool: {id: "custom.fixture", title: "Fixture", executor: {kind: "powershell"},
                    parameters: [{id: "name", label: "名称", kind: "text", required: true, default: ""},
                                 {id: "enabled", label: "启用", kind: "boolean", required: true, default: false}]},
                parameterValues: ({})
            })
            verify(panel)
            const toast = createTemporaryObject(signalSpyComponent, harness, {target: panel, signalName: "toastRequested"})
            const row = findChild(panel, "customParameterRow_name")
            const input = findChild(panel, "customParameterInput_name")
            const hint = findChild(panel, "customParameterMissingHint_name")
            verify(row && input && hint)
            waitForRendering(panel)
            click(findChild(panel, "customRunButton"))
            compare(panel.missingParameterIds, ["name"])
            compare(backend.runCalls, 0)
            verify(row.isMissing)
            compare(row.border.width, 2)
            verify(hint.visible)
            tryVerify(() => input.item.activeFocus)
            compare(Array.from(toast.signalArguments[0]), ["请先填写必填参数：名称", true])
            keyClick(Qt.Key_F)
            compare(panel.missingParameterIds.length, 0)
            verify(!row.isMissing)
            verify(!hint.visible)
            backend.refreshSavedDefaults = values => {
                const parameters = panel.displayedTool.parameters.map(parameter =>
                    values[parameter.id] === undefined ? parameter
                        : Object.assign({}, parameter, {default: values[parameter.id]}))
                panel.displayedTool = Object.assign({}, panel.displayedTool, {parameters: parameters})
            }
            click(findChild(input.item, "parameterDefaultButton"))
            compare(Array.from(toast.signalArguments[1]), ["已设为默认值", false])
            const refreshedInput = findChild(panel, "customParameterInput_name")
            tryVerify(() => refreshedInput.item && !refreshedInput.dirty)
            backend.saveDefaultsOk = false
            click(findChild(refreshedInput.item, "parameterDefaultButton"))
            compare(Array.from(toast.signalArguments[2]), ["保存默认值失败", true])
            compare(panel.parameterValues.name, refreshedInput.item.text)
            verify(panel.parameterValues.name.length > 0)
            waitForRendering(panel)
            panel.runSelectedTool()
            compare(backend.runCalls, 1)
        }
        function test_settingsUpdateActions() {
            const page = createTemporaryObject(settingsComponent, harness, {
                controller: settingsBackend, updateBackend: updateBackend
            })
            verify(page)
            waitForRendering(page)
            const version = findChild(page, "currentUpdateVersionLabel")
            const button = findChild(page, "updateDialogButton")
            const scroll = findChild(page, "settingsScroll")
            verify(version && button && scroll)
            compare(version.text, "当前版本：v2.0.0-alpha.1 · 集成插件版")
            const requested = createTemporaryObject(signalSpyComponent, harness, {
                target: page, signalName: "updateDialogRequested"
            })
            verify(requested && requested.valid)
            verify(!button.visible)
            const states = [
                {state: "available", text: "查看新版本"},
                {state: "downloading", text: "查看下载进度"},
                {state: "downloaded", text: "立即重启更新"}
            ]
            for (let i = 0; i < states.length; ++i) {
                updateBackend.state = states[i].state
                tryCompare(button, "visible", true)
                compare(button.text, states[i].text)
                waitForRendering(page)
                const y = button.mapToItem(scroll.contentItem, 0, 0).y
                scroll.contentY = Math.max(0, Math.min(y - scroll.height / 2,
                    scroll.contentHeight - scroll.height))
                waitForRendering(page)
                click(button)
                compare(requested.count, i + 1)
            }
            updateBackend.state = "idle"
            tryCompare(button, "visible", false)
        }
        function clickSlidingSettingsChoice(row, from, to) {
            const background = findChild(row, "settingsChoiceBackground")
            verify(background && background.visible)
            const slide = background.transform[0]
            compare(slide.x, from.x)
            compare(slide.y, from.y)
            compare(background.width, from.width)
            click(to)
            verify(to.chosen)
            verify(slide.x !== to.x || slide.y !== to.y)
            tryCompare(slide, "x", to.x)
            tryCompare(slide, "y", to.y)
            compare(background.width, to.width)
        }

        function test_themeModeAndLauncherBackgroundsSlide() {
            settingsBackend.themeStyle = "material3"
            settingsBackend.themeMode = "system"
            settingsBackend.floatingLauncherEnabled = true
            settingsBackend.floatingLauncherStyle = "card"
            settingsBackend.globalHotkeyEnabled = true
            settingsBackend.globalHotkey = "Ctrl+Alt+K"
            settingsBackend.globalHotkeyConflict = false
            settingsBackend.globalHotkeyStatus = "已生效"
            settingsBackend.configurationStatus = ""
            const page = createTemporaryObject(settingsComponent, harness, {
                controller: settingsBackend, updateBackend: updateBackend
            })
            verify(page)
            waitForRendering(page)
            clickSlidingSettingsChoice(findChild(page, "themeModeRow"),
                findChild(page, "themeChoice_system"), findChild(page, "themeChoice_dark"))
            compare(settingsBackend.themeMode, "dark")
            // Three floating launcher modes: off / card / panel.
            const styleRow = findChild(page, "launcherStyleRow")
            verify(findChild(styleRow, "launcherStyleChoice_off"))
            verify(findChild(styleRow, "launcherStyleChoice_card"))
            verify(findChild(styleRow, "launcherStyleChoice_panel"))
            verify(!findChild(styleRow, "launcherStyleChoice_default"))
            verify(!findChild(styleRow, "launcherStyleChoice_decade"))
            verify(!findChild(styleRow, "launcherStyleChoice_zio"))
            clickSlidingSettingsChoice(styleRow,
                findChild(styleRow, "launcherStyleChoice_card"), findChild(styleRow, "launcherStyleChoice_panel"))
            compare(settingsBackend.floatingLauncherStyle, "panel")
            clickSlidingSettingsChoice(styleRow,
                findChild(styleRow, "launcherStyleChoice_panel"), findChild(styleRow, "launcherStyleChoice_off"))
            verify(!settingsBackend.floatingLauncherEnabled)
            clickSlidingSettingsChoice(styleRow,
                findChild(styleRow, "launcherStyleChoice_off"), findChild(styleRow, "launcherStyleChoice_card"))
            verify(settingsBackend.floatingLauncherEnabled)
            compare(settingsBackend.floatingLauncherStyle, "card")
        }

        function test_globalHotkeySettings() {
            settingsBackend.globalHotkeyEnabled = true
            settingsBackend.globalHotkey = "Ctrl+Alt+K"
            settingsBackend.globalHotkeyConflict = false
            settingsBackend.globalHotkeyRegistered = true
            settingsBackend.globalHotkeyStatus = "已生效"
            settingsBackend.configurationStatus = ""
            const page = createTemporaryObject(settingsComponent, harness, {
                controller: settingsBackend, updateBackend: updateBackend
            })
            verify(page)
            waitForRendering(page)

            // The toggle drives the hotkey row visibility.
            const toggle = findChild(page, "globalHotkeyToggle")
            verify(toggle)
            verify(toggle.checked)
            const row = findChild(page, "globalHotkeyRow")
            verify(row && row.visible)
            const recorder = findChild(page, "globalHotkeyRecorder")
            const reset = findChild(page, "globalHotkeyResetButton")
            const badge = findChild(page, "globalHotkeyStatusBadge")
            verify(recorder && reset && badge)
            compare(recorder.statusText, "Ctrl+Alt+K")
            verify(!recorder.recording)
            verify(badge.visible)
            compare(findChild(badge, "globalHotkeyStatusText").color, Theme.success)
            verify(!reset.enabled)

            // Recording captures a chord; conflicts keep focus and show the error.
            recorder.startRecording()
            verify(recorder.recording)
            compare(recorder.statusText, "请按下组合键（Esc 取消）...")
            keyClick(Qt.Key_J, Qt.ControlModifier | Qt.AltModifier)
            verify(!recorder.recording)
            compare(settingsBackend.globalHotkey, "Ctrl+Alt+J")
            verify(reset.enabled)

            recorder.startRecording()
            keyClick(Qt.Key_P, Qt.ControlModifier | Qt.AltModifier)
            verify(recorder.recording)
            verify(recorder.showError)
            compare(settingsBackend.configurationStatus, "注册全局快捷键失败：快捷键已被其他应用占用")
            compare(findChild(badge, "globalHotkeyStatusText").color, Theme.errorColor)
            compare(settingsBackend.globalHotkeyStatus, "快捷键已被其他应用占用")

            // Escape cancels recording without touching the stored chord.
            recorder.startRecording()
            keyClick(Qt.Key_Escape)
            verify(!recorder.recording)
            verify(!recorder.showError)
            compare(settingsBackend.globalHotkey, "Ctrl+Alt+J")

            click(reset)
            compare(settingsBackend.globalHotkey, "Ctrl+Alt+K")
            verify(!reset.enabled)

            // Disabling the hotkey hides the recorder row.
            const switchControl = findChild(page, "globalHotkeyToggleControl")
            verify(switchControl)
            verify(switchControl.visible)
            mouseClick(switchControl, switchControl.width / 2, switchControl.height / 2)
            tryVerify(() => !settingsBackend.globalHotkeyEnabled)
            verify(!switchControl.checked)
            tryVerify(() => !row.visible)
            // An occupied chord leaves the switch off but the recorder usable.
            settingsBackend.rejectHotkeyToggle = true
            try {
                mouseClick(switchControl)
                tryVerify(() => !switchControl.checked && row.visible)
                verify(!settingsBackend.globalHotkeyEnabled)
                verify(toggle.description.indexOf("占用") >= 0)
                recorder.startRecording()
                keyClick(Qt.Key_J, Qt.ControlModifier | Qt.AltModifier)
                tryVerify(() => settingsBackend.globalHotkeyEnabled && switchControl.checked)
                compare(settingsBackend.globalHotkey, "Ctrl+Alt+J")
                compare(toggle.description, "")
                // Failure while disabling must also restore the original value.
                mouseClick(switchControl)
                verify(switchControl.checked && settingsBackend.globalHotkeyEnabled)
            } finally {
                settingsBackend.rejectHotkeyToggle = false
            }
            mouseClick(switchControl)
            tryVerify(() => !switchControl.checked && !row.visible)
        }

        function test_updateFrequencyChoiceStyle() {
            const page = createTemporaryObject(settingsComponent, harness, {
                controller: settingsBackend, updateBackend: updateBackend
            })
            verify(page)
            waitForRendering(page)
            const weekly = findChild(page, "updateFrequency_weekly")
            const daily = findChild(page, "updateFrequency_daily")
            const scroll = findChild(page, "settingsScroll")
            verify(weekly && daily && scroll)
            verify(weekly.chosen)
            compare(weekly.border.width, 0)
            verify(weekly.iconName.length > 0)
            compare(weekly.implicitHeight, 32)
            verify(!daily.chosen)
            compare(daily.border.width, 0)
            const y = daily.mapToItem(scroll.contentItem, 0, 0).y
            scroll.contentY = Math.max(0, Math.min(y - scroll.height / 2,
                scroll.contentHeight - scroll.height))
            waitForRendering(page)
            const row = findChild(page, "updateFrequencyChoice")
            const background = findChild(row, "settingsChoiceBackground")
            compare(background.border.width, 1)
            clickSlidingSettingsChoice(row, weekly, daily)
            compare(updateBackend.updateCheckFrequency, "daily")
            compare(daily.border.width, 0)
            updateBackend.setUpdateCheckFrequency("weekly")
            compare(background.transform[0].x, weekly.x)
        }
        function test_themeStyleSelection() {
            settingsBackend.themeStyle = "material3"
            settingsBackend.themeMode = "system"
            settingsBackend.savedThemeStyles = []
            settingsBackend.savedThemeModes = []
            const page = createTemporaryObject(settingsComponent, harness, {
                controller: settingsBackend, updateBackend: updateBackend
            })
            verify(page)
            waitForRendering(page)
            verify(!findChild(page, "themeStyleChoice_glass"))
            const material = findChild(page, "themeStyleChoice_material3")
            const mario = findChild(page, "themeStyleChoice_mario")
            const winxp = findChild(page, "themeStyleChoice_winxp")
            const styleRow = findChild(page, "themeChoiceRow")
            const styleBackground = findChild(styleRow, "settingsChoiceBackground")
            verify(material && mario && winxp)
            compare(material.text, "Material")
            compare(mario.text, "热烈")
            compare(winxp.text, "经典")
            for (const button of [material, mario, winxp]) {
                compare(button.labelTruncated, false)
                compare(button.showHoverTips, false)
                compare(findChild(button, "primaryButtonHoverTip").available, false)
            }
            compare(material.iconName, "palette")
            compare(mario.iconName, "whatshot")
            compare(winxp.iconName, "history")
            verify(Math.abs(material.width - mario.width) <= 2)
            verify(Math.abs(mario.width - winxp.width) <= 2)
            verify(material.y === mario.y && mario.y === winxp.y)
            compare(material.x, 0)
            compare(mario.x - material.x - material.width, Theme.space8)
            compare(winxp.x - mario.x - mario.width, Theme.space8)
            verify(Math.abs(winxp.x + winxp.width - winxp.parent.width) <= 1)
            for (const button of [material, mario, winxp]) {
                verify(button.width >= button.implicitWidth - Theme.space32)
                compare(button.labelElide, Text.ElideNone)
                verify(!button.contentFillWidth)
            }
            const modeRow = findChild(page, "themeModeRow")
            const modeBackground = findChild(modeRow, "settingsChoiceBackground")
            const light = findChild(page, "themeChoice_light")
            const dark = findChild(page, "themeChoice_dark")
            const system = findChild(page, "themeChoice_system")
            const glassToggle = findChild(page, "glassMaterialToggle")
            const toggleControl = findChild(page, "glassMaterialToggleControl")
            verify(material.chosen)
            verify(modeRow.visible)
            verify(modeRow.enabled)
            verify(glassToggle.visible)
            verify(glassToggle.enabled)
            verify(!glassToggle.checked)
            verify(system.chosen)
            click(toggleControl)
            compare(settingsBackend.savedThemeStyles, ["glass"])
            verify(material.chosen)
            verify(glassToggle.checked)
            verify(modeRow.visible)
            verify(modeRow.enabled)
            click(material)
            compare(settingsBackend.savedThemeStyles, ["glass"])
            click(toggleControl)
            compare(settingsBackend.savedThemeStyles, ["glass", "material3"])
            verify(material.chosen)
            verify(!glassToggle.checked)
            const expectedStyles = ["glass", "material3"]
            let previousChoice = material
            for (const choice of [mario, winxp]) {
                clickSlidingSettingsChoice(styleRow, previousChoice, choice)
                previousChoice = choice
                expectedStyles.push(choice === mario ? "mario" : "winxp")
                compare(settingsBackend.savedThemeStyles, expectedStyles)
                compare(styleBackground.color, Theme.primaryContainer)
                compare(choice.color.a, 0)
                verify(choice.chosen)
                verify(modeRow.visible)
                verify(!modeRow.enabled)
                compare(modeRow.opacity, 0.48)
                verify(glassToggle.visible)
                verify(!glassToggle.enabled)
                compare(glassToggle.opacity, 0.48)
                verify(!glassToggle.checked)
                verify(!toggleControl.enabled)
                compare(glassToggle.description, "")
                verify(light.chosen)
                verify(!dark.chosen)
                verify(!system.chosen)
                for (const button of [light, dark, system]) {
                    verify(!button.enabled)
                    compare(button.foregroundColor, Theme.textSecondary)
                }
                compare(modeBackground.color, Theme.surfaceContainerHigh)
                compare(modeBackground.border.color, Theme.outline)
                compare(light.color.a, 0)
                compare(dark.color.a, 0)
                compare(system.color.a, 0)
                waitForRendering(page)
                mouseClick(dark, dark.width / 2, dark.height / 2)
                mouseClick(glassToggle, glassToggle.width / 2, glassToggle.height / 2)
                mouseClick(toggleControl, toggleControl.width / 2, toggleControl.height / 2)
                compare(settingsBackend.savedThemeModes, [])
                compare(settingsBackend.savedThemeStyles, expectedStyles)
                compare(settingsBackend.themeMode, "system")
                verify(!glassToggle.checked)
            }
            // The catalog is the source of truth, not a hard-coded list.
            const builtins = settingsBackend.themeStyles
            settingsBackend.themeStyles = builtins.concat([{id: "custom", name: "My theme"}])
            const custom = findChild(page, "themeStyleChoice_custom")
            verify(custom)
            compare(custom.text, "My theme")
            compare(custom.iconName, "style")
            tryVerify(() => custom.width >= custom.implicitWidth - Theme.space32)
            tryVerify(() => custom.y > findChild(page, "themeStyleChoice_material3").y)
            waitForRendering(page)
            clickSlidingSettingsChoice(styleRow, findChild(page, "themeStyleChoice_winxp"), custom)
            compare(settingsBackend.savedThemeStyles, ["glass", "material3", "mario", "winxp", "custom"])
            verify(styleRow)
            compare(styleRow.description, "")
            click(findChild(page, "themeStyleChoice_material3"))
            compare(settingsBackend.savedThemeStyles, ["glass", "material3", "mario", "winxp", "custom", "material3"])
            verify(modeRow.visible)
            verify(modeRow.enabled)
            verify(glassToggle.visible)
            verify(glassToggle.enabled)
            verify(toggleControl.enabled)
            verify(system.chosen)
            click(dark)
            compare(settingsBackend.savedThemeModes, ["dark"])
            verify(dark.chosen)
            click(toggleControl)
            compare(settingsBackend.savedThemeStyles, ["glass", "material3", "mario", "winxp", "custom", "material3", "glass"])
            verify(glassToggle.checked)
            compare(styleRow.description, "")
            compare(glassToggle.description, "")
            settingsBackend.themeStyles = builtins
        }
        function test_guidePreview() {
            const guide = createTemporaryObject(guideComponent, harness, {controller: backend})
            verify(guide)
            const editor = findChild(guide, "guideTemplateEditor")
            verify(editor)
            editor.text = "echo PLACEHOLDER"
            compare(guide.preview.result, "echo old")
            guide.setValue("name", "chosen")
            compare(findChild(guide, "guideTemplateResult").text, "echo chosen")
            verify(backend.guideCalls >= 2)
        }
        function test_pythonDoctor() {
            const dialog = createTemporaryObject(doctorComponent, harness, {
                controller: backend, parentWindow: harness, message: "Missing package", packageNames: "fixture-package"
            })
            verify(dialog)
            dialog.open()
            tryCompare(dialog, "opened", true)
            click(byText(dialog.contentItem, "确认安装"))
            compare(backend.installedPackages, "fixture-package")
            verify(dialog.installing)
            click(byText(dialog.contentItem, "取消"))
            compare(backend.cancelCalls, 1)
            verify(!dialog.installing)
            click(byText(dialog.contentItem, "取消"))
            tryCompare(dialog, "visible", false)
        }
        function test_videoToolbar() {
            const toolbar = createTemporaryObject(toolbarComponent, harness, {controller: backend, mode: "playback"})
            verify(toolbar)
            waitForRendering(toolbar)
            click(findChild(toolbar, "videoPreviousButton"))
            compare(backend.lastStep, -1)
            click(findChild(toolbar, "videoPlayButton"))
            compare(backend.playing, true)
            const rate = findChild(toolbar, "videoRateSelector")
            rate.currentIndex = 3
            rate.activated(3)
            compare(backend.rate, 1.5)
            const resolution = findChild(toolbar, "videoResolutionSelector")
            resolution.currentIndex = 1
            resolution.activated(1)
            compare(backend.resolution, 240)
        }
        function test_videoHoverPreviewHidesImmediatelyForScrubbing() {
            const timeline = createTemporaryObject(timelineComponent, harness, { controller: backend, y: 220 })
            verify(timeline)
            waitForRendering(timeline)
            const track = findChild(timeline, "videoTimelinePointer")
            const preview = findChild(timeline, "videoHoverPreview")
            verify(track && preview)
            mouseMove(harness, 10, 10)
            mouseMove(track, track.width / 2, track.height / 2)
            tryCompare(preview, "opened", true)
            verify(preview.enter !== null)
            mousePress(track, track.width / 2, track.height / 2)
            verify(!preview.visible)
            verify(backend.scrubCalls > 0)
            mouseRelease(track, track.width / 2, track.height / 2)
        }

        function test_videoTimelinePlayheadVisibility() {
            const timeline = createTemporaryObject(timelineComponent, harness, {controller: backend})
            verify(timeline)
            const track = findChild(timeline, "videoTimelineTrack")
            const playhead = findChild(timeline, "videoTimelinePlayhead")
            verify(track)
            verify(playhead)
            waitForRendering(timeline)
            verify(track.width > 0)
            timeline.pixelsPerSecond = track.width / 2.4
            timeline.followPlayback = false
            compare(timeline.viewStart, 0)

            backend.position = 2.943
            verify(timeline.viewStart > 0)
            verify(playhead.x >= 7 && playhead.x <= track.width - 7)
            const forwardStart = timeline.viewStart

            backend.position = 1.5
            verify(timeline.viewStart < forwardStart)
            verify(playhead.x >= 7 && playhead.x <= track.width - 7)

            // Pan before the anchor exits the viewport so its handle is not clipped.
            timeline.pan(10)
            backend.position = timeline.viewStart + timeline.viewSpan - 1 / timeline.pixelsPerSecond
            verify(timeline.viewStart > 10)
            verify(playhead.x >= 7 && playhead.x <= track.width - 7)
            const edgeStart = timeline.viewStart
            backend.position = edgeStart + 1 / timeline.pixelsPerSecond
            verify(timeline.viewStart < edgeStart)
            verify(playhead.x >= 7 && playhead.x <= track.width - 7)

            // Playback can still be inspected independently of the playhead.
            backend.playing = true
            timeline.followPlayback = false
            const manualStart = timeline.viewStart
            backend.position = 30
            compare(timeline.viewStart, manualStart)
            timeline.followPlayback = true
            backend.position = 31
            verify(timeline.viewStart > manualStart)
            verify(playhead.x >= 0 && playhead.x <= track.width)

            // A pending scrub must not move the viewport on frame delivery.
            backend.playing = false
            timeline.dragTime = backend.position
            const scrubStart = timeline.viewStart
            backend.position = 40
            compare(timeline.viewStart, scrubStart)
            timeline.dragTime = -1
        }
        function test_videoTimelineTimecodeJump() {
            const timeline = createTemporaryObject(timelineComponent, harness, {controller: backend})
            verify(timeline)
            compare(timeline.parseJumpTarget("12.5"), 12.5)
            compare(timeline.parseJumpTarget("01:05.250"), 65.25)
            compare(timeline.parseJumpTarget("01:02:03.125"), 3723.125)
            compare(timeline.parseJumpTarget("90f"), 3)
            compare(timeline.parseJumpTarget("90F"), 3)
            compare(timeline.parseJumpTarget("#30"), 1)
            verify(isNaN(timeline.parseJumpTarget("abc")))
            verify(isNaN(timeline.parseJumpTarget("00:99")))
            verify(isNaN(timeline.parseJumpTarget("")))
            backend.position = 3
            const timecode = findChild(timeline, "videoTimelineTimecode")
            verify(timecode.text.includes("第 90 帧"))
            waitForRendering(timeline)
            const input = findChild(timeline, "videoTimecodeJumpInput")
            click(timecode)
            verify(timeline.editingTimecode)
            verify(input.activeFocus)
            input.text = "90f"
            keyClick(Qt.Key_Return)
            compare(backend.lastSeek, 3)
            verify(!timeline.editingTimecode)
            click(timecode)
            input.text = "999"
            keyClick(Qt.Key_Return)
            compare(backend.lastSeek, backend.duration)
            click(timecode)
            input.text = "7"
            keyClick(Qt.Key_Escape)
            verify(!timeline.editingTimecode)
            compare(backend.lastSeek, backend.duration)
            click(timecode)
            input.text = "invalid"
            keyClick(Qt.Key_Return)
            verify(timeline.editingTimecode)
            timeline.forceActiveFocus()
            verify(!timeline.editingTimecode)
            compare(backend.lastSeek, backend.duration)
        }
        function test_videoTimelineLogZoom() {
            const timeline = createTemporaryObject(timelineComponent, harness, {controller: backend})
            verify(timeline)
            waitForRendering(timeline)
            timeline.fit()
            backend.position = 30
            const initial = timeline.pixelsPerSecond
            timeline.setZoomLevel(0.5)
            verify(timeline.pixelsPerSecond > initial)
            fuzzyCompare(timeline.zoomLevel, 0.5, 0.000001)
            verify(timeline.playheadTime >= timeline.viewStart)
            verify(timeline.playheadTime <= timeline.viewStart + timeline.viewSpan)
            timeline.pan(0)
            backend.zoom(1.6)
            verify(timeline.playheadTime >= timeline.viewStart)
            verify(timeline.playheadTime <= timeline.viewStart + timeline.viewSpan)
            const slider = findChild(timeline, "videoTimelineZoomSlider")
            compare(slider.value, timeline.zoomLevel)
            mouseDoubleClickSequence(slider, slider.width / 2, slider.height / 2)
            tryCompare(timeline, "zoomLevel", 0)
            compare(slider.value, 0)
            timeline.setZoomLevel(-1)
            compare(timeline.pixelsPerSecond, timeline.minimumScale)
        }
        function test_videoTimelineEdgeScroll() {
            const timeline = createTemporaryObject(timelineComponent, harness, {controller: backend})
            verify(timeline)
            waitForRendering(timeline)
            const track = findChild(timeline, "videoTimelineTrack")
            const pointer = findChild(timeline, "videoTimelinePointer")
            const timer = findChild(timeline, "videoTimelineEdgeScrollTimer")
            timeline.setZoomLevel(0.5)
            timeline.pan(15)
            const start = timeline.viewStart
            mousePress(pointer, track.width - 3, 50)
            tryVerify(() => timeline.viewStart > start)
            tryVerify(() => backend.scrubCalls > 1)
            verify(timer.running)
            compare(timeline.dragTime, timeline.hoverTime)
            mouseRelease(pointer, track.width - 3, 50)
            verify(!timer.running)
            const right = timeline.viewStart
            mousePress(pointer, 3, 50)
            tryVerify(() => timeline.viewStart < right)
            mouseRelease(pointer, 3, 50)
            verify(!timer.running)
            mousePress(pointer, track.width - 3, 50)
            tryCompare(timer, "running", true)
            timeline.visible = false
            verify(!timer.running)
            mouseRelease(pointer, track.width - 3, 50)
        }
        function test_videoTimelineFilmstripCache() {
            const timeline = createTemporaryObject(timelineComponent, harness, {controller: backend})
            verify(timeline)
            backend.thumbnails = [{start: 0, end: 60, source: ""}]
            compare(timeline.cachedThumbnails.length, 1)
            const thumbnail = findChild(timeline, "videoTimelineThumbnail")
            verify(thumbnail)
            backend.thumbnails = []
            timeline.setZoomLevel(0.5)
            compare(timeline.cachedThumbnails.length, 1)
            compare(findChild(timeline, "videoTimelineThumbnail"), thumbnail)
            backend.fileName = "another.mp4"
            compare(timeline.cachedThumbnails.length, 0)
            backend.thumbnails = [{start: 0, end: 10, source: ""}]
            compare(timeline.cachedThumbnails.length, 1)
            backend.duration = 0
            compare(timeline.cachedThumbnails.length, 0)
        }
        function test_videoToolbarZoomSlider() {
            const toolbar = createTemporaryObject(toolbarComponent, harness, {controller: backend, mode: "timeline"})
            verify(toolbar)
            waitForRendering(toolbar)
            const slider = findChild(toolbar, "videoTimelineZoomSlider")
            verify(slider && slider.visible)
            const edits = createTemporaryObject(signalSpyComponent, harness, {target: toolbar, signalName: "zoomLevelEdited"})
            const resets = createTemporaryObject(signalSpyComponent, harness, {target: toolbar, signalName: "resetZoomRequested"})
            verify(edits.valid && resets.valid)
            mousePress(slider, 8, slider.height / 2)
            mouseMove(slider, slider.width * 0.7, slider.height / 2, 20, Qt.LeftButton)
            mouseRelease(slider, slider.width * 0.7, slider.height / 2)
            verify(edits.count > 0)
            verify(edits.signalArguments[edits.count - 1][0] > 0.5)
            mouseDoubleClickSequence(slider, slider.width / 2, slider.height / 2)
            tryCompare(resets, "count", 1)
        }
        function test_videoToolbarStepRepeat() {
            const toolbar = createTemporaryObject(toolbarComponent, harness, {controller: backend, mode: "playback"})
            verify(toolbar)
            waitForRendering(toolbar)
            const next = findChild(toolbar, "videoNextButton")
            mousePress(next)
            tryVerify(() => backend.stepCalls >= 3)
            compare(backend.lastStep, 1)
            mouseRelease(next)
            const count = backend.stepCalls
            wait(120)
            compare(backend.stepCalls, count)
        }
        function test_zoomedVideoKeepsRoundedCorners() {
            const workspace = createTemporaryObject(videoWorkspaceComponent, harness,
                                                    {controller: backend, actionsInTitleBar: true})
            const surface = findChild(workspace, "videoSurface")
            const picture = findChild(workspace, "videoPicture")
            picture.source = "data:image/svg+xml," + encodeURIComponent(
                '<svg xmlns="http://www.w3.org/2000/svg" width="50" height="50"><rect width="50" height="50" fill="red"/></svg>')
            tryCompare(picture, "status", Image.Ready)
            surface.zoomFactor = 3
            tryCompare(surface, "pictureAtCorners", true)
            tryVerify(() => {
                const shot = grabImage(surface)
                return Qt.colorEqual(shot.pixel(0, 0), Theme.chromeBackground)
                    && Qt.colorEqual(shot.pixel(60, 60), "red")
            })
            surface.fitPicture()
            tryCompare(surface, "pictureAtCorners", false)
        }
        function test_videoWorkspaceShortcuts() {
            const workspace = createTemporaryObject(videoWorkspaceComponent, harness, {controller: backend})
            verify(workspace)
            waitForRendering(workspace)
            const hostWindow = harness.Window.window
            hostWindow.requestActivate()
            tryCompare(hostWindow, "active", true)
            workspace.forceActiveFocus()
            keyClick(Qt.Key_Left, Qt.ShiftModifier)
            compare(backend.lastStep, -5)
            keyClick(Qt.Key_Right, Qt.ShiftModifier)
            compare(backend.lastStep, 5)
            keyClick(Qt.Key_J)
            compare(backend.lastStep, -15)
            keyClick(Qt.Key_End)
            compare(backend.lastSeek, backend.duration)
            keyClick(Qt.Key_Home)
            compare(backend.lastSeek, 0)
            keyClick(Qt.Key_L)
            verify(backend.playing)
            keyClick(Qt.Key_L)
            compare(backend.rate, 1.5)
            keyClick(Qt.Key_L)
            compare(backend.rate, 2)
            keyClick(Qt.Key_K)
            verify(!backend.playing)
            const timeline = findChild(workspace, "videoTimeline")
            timeline.setZoomLevel(0.5)
            keyClick(Qt.Key_Z, Qt.ShiftModifier)
            compare(timeline.zoomLevel, 0)
            click(findChild(timeline, "videoTimelineTimecode"))
            verify(timeline.editingTimecode)
            verify(!workspace.playbackShortcutsEnabled)
            const calls = backend.stepCalls
            keyClick(Qt.Key_Right)
            keyClick(Qt.Key_Space)
            compare(backend.stepCalls, calls)
            verify(!backend.playing)
            keyClick(Qt.Key_Escape)
            verify(workspace.playbackShortcutsEnabled)
        }
        function playlistFixture() {
            return [
                {name: "first.mp4", path: "C:/Videos/First/first.mp4", position: 65, selected: true},
                {name: "second.mp4", path: "C:\\Videos\\Second\\second.mp4", position: 3661, selected: false},
                {name: "third.mp4", path: "C:/Videos/Third/third.mp4", position: 0, selected: false}
            ]
        }
        function test_videoPlaylistDrawer() {
            backend.playlist = playlistFixture().slice(0, 1)
            const workspace = createTemporaryObject(videoWorkspaceComponent, harness, {controller: backend})
            verify(workspace)
            waitForRendering(workspace)
            const button = findChild(workspace, "videoPlaylistButton")
            const drawer = findChild(workspace, "videoPlaylistDrawer")
            const surface = findChild(workspace, "videoSurface")
            const list = findChild(drawer, "videoPlaylist")
            verify(button && drawer && surface && list)
            compare(button.text, "播放列表 1")
            mouseMove(button, button.width / 2, button.height / 2)
            click(button)
            tryCompare(drawer, "opened", true)
            tryCompare(list, "count", 1)
            verify(drawer.height < surface.height / 2, "A single video must produce a compact popup")
            verify(drawer.parent !== surface, "The popup must stay outside viewport captures and clipping")
            verify(findChild(drawer, "videoPlaylistBackground"))
            click(button)
            tryCompare(drawer, "visible", false)
            compare(backend.listVisible, false)
            wait(180)
            verify(!drawer.visible, "The playlist button must close without reopening on release")

            click(button)
            tryCompare(drawer, "opened", true)
            const add = findChild(drawer, "videoPlaylistAddButton")
            compare(add.showHoverTips, false)
            click(add)
            compare(backend.openCalls, 1)
            backend.playlist = playlistFixture()
            tryCompare(list, "count", 3)
            tryVerify(() => list.itemAtIndex(1) !== null)
            backend.position = 65
            compare(list.itemAtIndex(0).subline, "已暂停 · 01:05 · First")
            backend.playing = true
            compare(list.itemAtIndex(0).subline, "正在播放 · 01:05 · First")
            backend.playing = false
            const second = list.itemAtIndex(1)
            compare(second.subline, "看到 1:01:01 · Second")
            const remove = findChild(second, "videoPlaylistRemoveButton")
            verify(remove && remove.visible)
            mouseMove(second, second.width / 2, second.height / 2)
            tryCompare(remove, "opacity", 1)
            click(remove)
            compare(backend.removeVideoCalls, 1)
            compare(backend.lastRemovedVideo, 1)
            tryCompare(list, "count", 2)
            compare(backend.playlist[1].name, "third.mp4")
            tryVerify(() => list.itemAtIndex(1) !== null)
            click(list.itemAtIndex(1))
            compare(backend.selectVideoCalls, 1)
            compare(backend.lastSelectedVideo, 1)
            tryCompare(drawer, "visible", false)

            backend.playlist = playlistFixture()
            mouseMove(button, button.width / 2, button.height / 2)
            click(button)
            tryCompare(drawer, "opened", true)
            compare(drawer.contentItem.keyboardIndex, 0)
            keyClick(Qt.Key_Up)
            compare(drawer.contentItem.keyboardIndex, 2)
            keyClick(Qt.Key_Down)
            compare(drawer.contentItem.keyboardIndex, 0)
            keyClick(Qt.Key_Down)
            compare(drawer.contentItem.keyboardIndex, 1)
            keyClick(Qt.Key_Down, Qt.AltModifier)
            compare(backend.reorderVideoCalls, 1)
            compare(backend.lastReorderFrom, 1)
            compare(backend.lastReorderTo, 2)
            compare(backend.playlist[2].name, "second.mp4")
            compare(drawer.contentItem.keyboardIndex, 2)
            keyClick(Qt.Key_Return)
            compare(backend.lastSelectedVideo, 2)
            tryCompare(drawer, "visible", false)

            click(button)
            tryCompare(drawer, "opened", true)
            compare(drawer.contentItem.keyboardIndex, 2)
            keyClick(Qt.Key_Delete)
            compare(backend.lastRemovedVideo, 2)
            tryCompare(list, "count", 2)
            compare(drawer.contentItem.keyboardIndex, 1)
            keyClick(Qt.Key_Backspace)
            compare(backend.lastRemovedVideo, 1)
            tryCompare(list, "count", 1)
            compare(drawer.contentItem.keyboardIndex, 0)
            const clear = findChild(drawer, "videoPlaylistClearButton")
            verify(clear && clear.visible)
            click(clear)
            compare(backend.clearPlaylistCalls, 1)
            tryCompare(list, "count", 0)
            compare(list.visible, false)
            compare(button.text, "播放列表")
            compare(drawer.contentItem.keyboardIndex, -1)
            const emptyTitle = findChild(drawer, "videoPlaylistEmptyTitle")
            verify(emptyTitle && emptyTitle.visible)
            compare(emptyTitle.text, "播放列表为空")
            verify(!clear.visible)
            click(byText(drawer.contentItem, "打开视频"))
            compare(backend.openCalls, 2)
            drawer.contentItem.forceActiveFocus()
            keyClick(Qt.Key_Escape)
            tryCompare(drawer, "visible", false)
            compare(backend.listVisible, false)
        }
        function test_videoPlaylistDeferredKeyboardFocus() {
            backend.playlist = playlistFixture()
            backend.deferPlaylistEdits = true
            const workspace = createTemporaryObject(videoWorkspaceComponent, harness, {controller: backend})
            verify(workspace)
            waitForRendering(workspace)
            click(findChild(workspace, "videoPlaylistButton"))
            const drawer = findChild(workspace, "videoPlaylistDrawer")
            tryCompare(drawer, "opened", true)
            compare(drawer.contentItem.keyboardIndex, 0)

            keyClick(Qt.Key_Down, Qt.AltModifier)
            compare(backend.lastReorderFrom, 0)
            compare(backend.lastReorderTo, 1)
            backend.busy = true
            compare(drawer.contentItem.keyboardIndex, 0)
            keyClick(Qt.Key_Delete)
            compare(backend.lastRemovedVideo, 0)
            const removedPath = backend.playlist[backend.lastRemovedVideo].path

            // Replay the row identities in submission order, like the controller.
            backend.deferPlaylistEdits = false
            backend.reorderVideo(backend.lastReorderFrom, backend.lastReorderTo)
            compare(drawer.contentItem.keyboardIndex, 1)
            backend.removeVideo(backend.playlist.findIndex(row => row.path === removedPath))
            backend.busy = false
            compare(backend.playlist.map(row => row.name), ["second.mp4", "third.mp4"])
            compare(drawer.contentItem.keyboardIndex, 1)
            backend.closeList()
            tryCompare(drawer, "visible", false)
        }
        function test_videoPlaylistDragReorder() {
            backend.playlist = playlistFixture()
            const workspace = createTemporaryObject(videoWorkspaceComponent, harness, {controller: backend})
            verify(workspace)
            waitForRendering(workspace)
            click(findChild(workspace, "videoPlaylistButton"))
            const drawer = findChild(workspace, "videoPlaylistDrawer")
            const list = findChild(drawer, "videoPlaylist")
            tryCompare(drawer, "opened", true)
            tryVerify(() => list.itemAtIndex(2) !== null)
            const first = list.itemAtIndex(0)
            const destinationY = first.height / 2 + 2 * (first.height + list.spacing)
            backend.deferPlaylistEdits = true
            mousePress(first, 18, first.height / 2)
            mouseMove(first, 18, destinationY, 20, Qt.LeftButton)
            mouseRelease(first, 18, destinationY)
            compare(backend.reorderVideoCalls, 1)
            compare(backend.lastReorderFrom, 0)
            compare(backend.lastReorderTo, 2)
            compare(drawer.contentItem.keyboardIndex, 0)
            backend.deferPlaylistEdits = false
            backend.reorderVideo(backend.lastReorderFrom, backend.lastReorderTo)
            compare(drawer.contentItem.keyboardIndex, 2)
            compare(backend.playlist[2].name, "first.mp4")
            compare(backend.selectVideoCalls, 0)
            verify(drawer.opened)
            backend.closeList()
            tryCompare(drawer, "visible", false)
        }
        function test_videoPlaylistTitleBarAnchor() {
            backend.playlist = playlistFixture().slice(0, 1)
            const toolbar = createTemporaryObject(toolbarComponent, harness, {
                controller: backend, chrome: true, x: 470, y: 8, width: 370, height: 32
            })
            verify(toolbar)
            const workspace = createTemporaryObject(videoWorkspaceComponent, harness, {
                controller: backend, actionsInTitleBar: true, playlistAnchor: toolbar.playlistButton,
                y: 60, height: 540
            })
            verify(workspace)
            waitForRendering(workspace)
            const button = toolbar.playlistButton
            verify(button && button.visible)
            compare(workspace.effectivePlaylistAnchor, button)
            mouseMove(button, button.width / 2, button.height / 2)
            click(button)
            const drawer = findChild(workspace, "videoPlaylistDrawer")
            const surface = findChild(workspace, "videoSurface")
            tryCompare(drawer, "opened", true)
            const anchorBounds = button.mapToItem(drawer.parent, 0, 0, button.width, button.height)
            const surfaceBounds = surface.mapToItem(drawer.parent, 0, 0, surface.width, surface.height)
            fuzzyCompare(drawer.x, Math.max(8, Math.min(anchorBounds.x, drawer.parent.width - drawer.width - 8)), 1)
            fuzzyCompare(drawer.y, Math.max(8, Math.min(Math.max(anchorBounds.y + anchorBounds.height + 6,
                surfaceBounds.y + 8), drawer.parent.height - drawer.height - 8)), 1)
            click(button)
            tryCompare(drawer, "visible", false)
            compare(backend.listVisible, false)
            click(button)
            tryCompare(drawer, "opened", true)
            const hostWindow = harness.Window.window
            const originalWidth = hostWindow.width
            try {
                hostWindow.width = 680
                tryCompare(drawer.parent, "width", 680)
                tryVerify(() => Math.abs(drawer.x - Math.max(8, Math.min(anchorBounds.x,
                    drawer.parent.width - drawer.width - 8))) <= 1)
            } finally {
                hostWindow.width = originalWidth
            }
            tryCompare(drawer.parent, "width", originalWidth)
            mouseMove(harness, harness.width - 10, harness.height - 10)
            tryCompare(button, "hovered", false)
            mouseClick(harness, harness.width - 10, harness.height - 10)
            tryCompare(drawer, "visible", false)
            compare(backend.listVisible, false)
        }
        function test_videoPlaylistScrollAndDrag() {
            const entries = []
            for (let i = 0; i < 12; ++i)
                entries.push({name: "video-" + i + ".mp4", path: "C:/Videos/video-" + i + ".mp4",
                    position: i * 65, selected: i === 0})
            backend.playlist = entries
            const workspace = createTemporaryObject(videoWorkspaceComponent, harness, {controller: backend})
            verify(workspace)
            waitForRendering(workspace)
            click(findChild(workspace, "videoPlaylistButton"))
            const drawer = findChild(workspace, "videoPlaylistDrawer")
            const list = findChild(drawer, "videoPlaylist")
            tryCompare(drawer, "opened", true)
            verify(list.contentHeight > list.height)
            verify(list.height <= drawer.maxListHeight)
            verify(drawer.height < findChild(workspace, "videoSurface").height)
            verify(drawer.contentItem.activeFocus)
            keyClick(Qt.Key_Up)
            compare(drawer.contentItem.keyboardIndex, 11)
            tryVerify(() => list.contentY > 0 && list.itemAtIndex(11) !== null)
            verify(list.itemAtIndex(11).keyboardFocused)
            keyClick(Qt.Key_Down)
            compare(drawer.contentItem.keyboardIndex, 0)
            tryCompare(list, "contentY", 0)
            tryVerify(() => list.itemAtIndex(0) !== null)
            const first = list.itemAtIndex(0)
            mousePress(first, 18, first.height / 2)
            mouseMove(list, 18, list.height - 4, 20, Qt.LeftButton)
            tryVerify(() => list.contentY >= first.height * 3)
            const destination = drawer.dropTargetIndex
            verify(destination > 3, "Dragging near the lower edge must scroll to offscreen videos")
            mouseRelease(list, 18, list.height - 4)
            compare(backend.reorderVideoCalls, 1)
            compare(backend.lastReorderFrom, 0)
            compare(backend.lastReorderTo, destination)
            compare(backend.playlist[destination].name, "video-0.mp4")
            compare(drawer.contentItem.keyboardIndex, destination)
            verify(drawer.contentItem.activeFocus)
            tryVerify(() => list.itemAtIndex(destination) !== null)
            verify(list.itemAtIndex(destination).keyboardFocused)
            keyClick(Qt.Key_Up)
            compare(drawer.contentItem.keyboardIndex, destination - 1)
            keyClick(Qt.Key_Escape)
            tryCompare(drawer, "visible", false)
        }
        function test_videoPluginInstallAndCancel() {
            backend.loaded = false
            backend.mediaAvailable = false
            backend.mediaInstallStatus = "未安装"
            const workspace = createTemporaryObject(videoWorkspaceComponent, harness, {controller: backend})
            verify(workspace)
            waitForRendering(workspace)
            const install = findChild(workspace, "installVideoPluginButton")
            const progress = findChild(workspace, "videoPluginInstallProgress")
            const cancel = findChild(workspace, "cancelVideoPluginInstallButton")
            const status = findChild(workspace, "videoPluginInstallStatus")
            verify(!status.visible)
            verify(!findChild(workspace, "videoEmptyOpenButton").visible)
            verify(!findChild(workspace, "videoOpenButton").enabled)
            verify(!findChild(workspace, "videoPlaylistAddButton").enabled)
            verify(install.visible && !progress.visible && !cancel.visible)
            click(install)
            compare(backend.mediaInstallCalls, 1)
            tryCompare(progress, "visible", true)
            verify(status.visible)
            verify(cancel.visible && !install.visible)
            backend.mediaInstallProgress = 43
            compare(progress.value, .43)
            click(cancel)
            compare(backend.mediaCancelCalls, 1)
            tryCompare(install, "visible", true)
            backend.mediaAvailable = true
            backend.loaded = true
            verify(!install.visible && !progress.visible && !cancel.visible)
            verify(findChild(workspace, "videoOpenButton").enabled)
            verify(findChild(workspace, "videoPlaylistAddButton").enabled)
        }
        function test_videoPluginRepairGuidanceAndCloseStyle() {
            backend.loaded = false
            backend.mediaAvailable = false
            backend.mediaRepairable = true
            backend.mediaInstallStatus = "已安装"
            const workspace = createTemporaryObject(videoWorkspaceComponent, harness, {controller: backend})
            verify(workspace)
            compare(findChild(workspace, "installVideoPluginButton").text, "修复视频插件")
            compare(findChild(workspace, "videoEmptyStateDescription").text,
                    "视频插件不完整或已损坏，修复后即可播放视频并使用逐帧预览。")
            const status = findChild(workspace, "videoPluginInstallStatus")
            verify(!status.visible)
            backend.mediaInstallStatus = "安装失败，请重试"
            verify(status.visible)
            const close = findChild(workspace, "videoCloseButton")
            compare(close.tonal, false)
            compare(close.glyphSize, 18)
            compare(close.border.width, 0)
            compare(close.foregroundColor, findChild(workspace, "videoFitPictureButton").foregroundColor)
        }
        function test_ffmpegPluginManagerActions() {
            const manager = createTemporaryObject(pluginBackendComponent, harness)
            manager.plugins = [{
                id: "ffmpeg", name: "FFmpeg 视频插件", version: "9.1", installed: true,
                recorded: true, managed: true, supportsCustom: false, busy: false,
                status: "已安装", latest: "", canUpdate: false, progress: 0
            }]
            const panel = createTemporaryObject(pluginPanelComponent, harness, {backend: manager})
            verify(panel)
            waitForRendering(panel)
            verify(!findChild(panel, "checkPluginUpdate_ffmpeg").visible)
            verify(!findChild(panel, "configureRuntime_ffmpeg").visible)
            verify(findChild(panel, "ffmpegPluginDescription").text.indexOf("仅用于视频预览") >= 0)
            click(byText(panel, "卸载"))
            const dialog = findChild(panel, "pluginUninstallDialog")
            tryCompare(dialog, "opened", true)
            verify(findChild(dialog, "pluginUninstallDescription").text.indexOf("视频预览与逐帧播放将不可用。") >= 0)
            click(byText(dialog.contentItem, "取消"))
            tryCompare(dialog, "visible", false)
            manager.plugins = [{
                id: "python", name: "Python", version: "3.14", installed: true,
                recorded: true, managed: true, supportsCustom: true, busy: false,
                status: "已安装", latest: "", canUpdate: false, progress: 0
            }]
            verify(findChild(panel, "checkPluginUpdate_python").visible)
        }
        function test_powerShellCancelExternalInstall() {
            const dialog = createTemporaryObject(powerShellDialogComponent, harness, {
                parentWindow: harness.Window.window
            })
            verify(dialog)
            dialog.open()
            tryCompare(dialog, "opened", true)
            dialog.cancel()
            verify(dialog.cancelRequested)
            dialog.controller.pluginStateChanged()
            verify(dialog.opened)
            dialog.controller.pluginInstalling = false
            dialog.controller.pluginStateChanged()
            tryCompare(dialog, "visible", false)
            verify(!dialog.cancelRequested)
        }
        function test_ffmpegPluginDialogInstallProgressCancel() {
            backend.mediaAvailable = false
            backend.mediaInstallStatus = "未安装"
            backend.mediaCancelDeferred = true
            const dialog = createTemporaryObject(ffmpegDialogComponent, harness, {
                controller: backend, parentWindow: harness.Window.window
            })
            verify(dialog)
            dialog.open()
            tryCompare(dialog, "opened", true)
            compare(findChild(dialog, "ffmpegPluginHeading").title, "安装 FFmpeg 视频插件")
            compare(findChild(dialog, "ffmpegPluginVersion").text, "FFmpeg 9.1")
            compare(findChild(dialog, "ffmpegPluginDirectory").text, backend.mediaPluginDirectory)
            compare(findChild(dialog, "ffmpegPluginStatus").text, "将下载应用专用的官方 FFmpeg 运行环境")
            const install = findChild(dialog, "ffmpegPluginInstallButton")
            const cancel = findChild(dialog, "ffmpegPluginCancelButton")
            const progress = findChild(dialog, "ffmpegPluginProgress")
            verify(install.primaryAction && install.enabled && !progress.visible)
            compare(install.text, "安装使用")
            click(install)
            compare(backend.mediaInstallCalls, 1)
            compare(install.text, "安装中…")
            compare(cancel.text, "取消安装")
            verify(!install.enabled && progress.visible && progress.indeterminate)
            compare(dialog.closePolicy, Popup.NoAutoClose)
            keyClick(Qt.Key_Escape)
            verify(dialog.opened)
            backend.mediaInstallProgress = 43
            compare(progress.value, 43)
            verify(!progress.indeterminate)
            click(cancel)
            verify(dialog.cancelRequested && !cancel.enabled)
            dialog.cancel()
            compare(backend.mediaCancelCalls, 1)
            backend.mediaInstalling = false
            backend.mediaInstallFinished(false, "已取消安装")
            tryCompare(dialog, "visible", false)
            verify(!dialog.cancelRequested)
        }
        function test_ffmpegPluginDialogRepairAndClose() {
            backend.mediaAvailable = false
            backend.mediaRepairable = true
            backend.mediaInstallStatus = "安装失败，请重试"
            const dialog = createTemporaryObject(ffmpegDialogComponent, harness, {
                controller: backend, parentWindow: harness.Window.window
            })
            verify(dialog)
            dialog.open()
            tryCompare(dialog, "opened", true)
            const install = findChild(dialog, "ffmpegPluginInstallButton")
            const status = findChild(dialog, "ffmpegPluginStatus")
            compare(findChild(dialog, "ffmpegPluginHeading").title, "修复 FFmpeg 视频插件")
            compare(install.text, "修复使用")
            compare(status.foregroundColor, status._visualPalette.errorColor)
            compare(dialog.closePolicy, Popup.CloseOnEscape)
            click(install)
            compare(backend.mediaInstallCalls, 1)
            backend.mediaInstalling = false
            backend.mediaAvailable = true
            backend.mediaRepairable = false
            compare(install.text, "已安装")
            verify(!install.enabled)
            compare(findChild(dialog, "ffmpegPluginHeading").title, "FFmpeg 视频插件")
            click(findChild(dialog, "ffmpegPluginCancelButton"))
            tryCompare(dialog, "visible", false)
            dialog.open()
            tryCompare(dialog, "opened", true)
            const hostWindow = harness.Window.window
            hostWindow.requestActivate()
            tryCompare(dialog, "activeFocus", true)
            keyClick(Qt.Key_Escape)
            tryCompare(dialog, "visible", false)
        }
        function test_deviceSelectorHoverTipsDisabled() {
            const selector = createTemporaryObject(deviceSelectorComponent, harness, {
                controller: backend, toolId: "fixture-tool"
            })
            verify(selector)
            compare(selector.showHoverTips, false)
            const tip = findChild(selector, "deviceSelectorHoverTip")
            verify(tip)
            compare(tip.available, false)
            selector.openDeviceMenu()
            tryCompare(selector, "popupVisible", true)
            const popup = findChild(selector, "toolDevicePopup")
            verify(popup)
            compare(popup.contentItem.showHoverTips, false)
            compare(findChild(popup.contentItem, "devicePopupRefresh").showHoverTips, false)
            selector.closeDeviceMenu()
        }
        function test_androidDevicePickerIssuesAndEmpty() {
            const original = backend.androidDevices
            const picker = createTemporaryObject(pickerComponent, harness, {
                controller: backend, deviceState: {serial: "", available: false}
            })
            try {
                backend.androidDevices = [
                    {serial: "unauthorized", state: "unauthorized", available: false, statusText: "未授权"},
                    {serial: "offline", state: "offline", available: false, statusText: "离线"}
                ]
                const list = findChild(picker, "androidDeviceChoicesList")
                tryCompare(list, "count", 2)
                verify(list.visible)
                waitForRendering(picker)
                for (let i = 0; i < 2; ++i) {
                    const row = list.itemAtIndex(i)
                    verify(row)
                    mouseClick(row, row.width / 2, row.height / 2)
                }
                compare(backend.selectedSerial, "")
                backend.androidDevices = [original[0], backend.androidDevices[0], original[1]]
                tryCompare(list, "count", 3)
                picker.forceActiveFocus()
                keyClick(Qt.Key_Down)
                compare(picker.keyboardIndex, 0)
                keyClick(Qt.Key_Down)
                compare(picker.keyboardIndex, 2)
                keyClick(Qt.Key_Return)
                compare(backend.selectedSerial, "fixture-2")
                backend.androidDevices = []
                tryCompare(list, "visible", false)
                const emptyTitle = findChild(picker, "devicePickerEmptyTitle")
                verify(emptyTitle.visible)
                compare(emptyTitle.text, "未连接设备")
            } finally {
                backend.androidDevices = original
            }
        }
        function test_deviceSelectorPluginMissing() {
            const original = backend.selectedAndroidDevice
            backend.selectedAndroidDevice = {serial: "", available: false, pluginMissing: true, label: "请先安装 Android 工具插件"}
            backend.pluginManagementCalls = 0
            const selector = createTemporaryObject(deviceSelectorComponent, harness, {
                controller: backend, toolId: "fixture-tool", width: 210
            })
            try {
                const label = findChild(selector, "deviceSelectorLabel")
                compare(label.text, "安装 Android 插件")
                selector.openDeviceMenu()
                const popup = findChild(selector, "toolDevicePopup")
                tryCompare(popup, "opened", true)
                const picker = popup.contentItem
                compare(findChild(picker, "devicePickerEmptyTitle").text, "未安装 Android 插件")
                verify(!findChild(picker, "androidDeviceChoicesList").visible)
                click(byText(picker, "前往安装"))
                compare(backend.pluginManagementCalls, 1)
                tryCompare(selector, "popupVisible", false)
            } finally {
                backend.selectedAndroidDevice = original
            }
        }
        function test_deviceSelectorPopupToggle() {
            const selector = createTemporaryObject(deviceSelectorComponent, harness, {
                controller: backend, toolId: "fixture-tool", width: 210
            })
            waitForRendering(selector)
            const nameTip = findChild(selector, "deviceNameToolTip")
            mouseMove(selector, 100, 12)
            tryCompare(nameTip, "opened", true)
            compare(nameTip.contentItem.Window.window, harness.Window.window)
            compare(selector.toolTipVisible, true)
            compare(selector.overlayVisible, true)
            mouseClick(selector, 100, 12)
            tryCompare(selector, "popupVisible", true)
            tryCompare(nameTip, "visible", false)
            const popup = findChild(selector, "toolDevicePopup")
            tryCompare(popup, "width", 210)
            tryCompare(popup, "opened", true)
            // The picker renders as an in-app Popup.Item inside the main window.
            compare(popup.contentItem.Window.window, harness.Window.window)
            compare(popup.surface.cornerRadius, Theme.radiusMedium)
            verify(!popup.surface.fillsPopupWindow)
            function verifyMenuWidth() {
                compare(popup.width, selector.width)
                compare(popup.surface.width, selector.width)
                compare(popup.contentItem.width, selector.width - popup.leftPadding - popup.rightPadding)
                const x = selector.mapToItem(popup.parent, 0, 0).x
                const anchor = Math.max(8, Math.min(x, popup.parent.width - selector.width - 8))
                fuzzyCompare(popup.x, anchor, 1)
            }
            verifyMenuWidth()
            // The status label gets shorter when the asynchronous scan finishes.
            backend.androidDeviceRefreshing = true
            verify(waitForPolish(popup.contentItem))
            backend.androidDeviceRefreshing = false
            verify(waitForPolish(popup.contentItem))
            verifyMenuWidth()
            popup.contentItem.showProcesses = true
            verify(waitForPolish(popup.contentItem))
            verifyMenuWidth()
            selector.width = 250
            tryCompare(popup, "width", 250)
            verifyMenuWidth()
            mouseClick(selector, 100, 12)
            tryCompare(selector, "popupVisible", false)
            // The next physical click follows the popup's dismissal event.
            tryCompare(popup, "dismissedThisEvent", false)
            mouseClick(selector, 100, 12)
            tryCompare(selector, "popupVisible", true)
            selector.closeDeviceMenu()
            mouseMove(harness, harness.width - 1, harness.height - 1)
            tryCompare(nameTip, "visible", false)
            tryCompare(selector, "overlayVisible", false)
        }
        function test_androidDevicePicker() {
            const picker = createTemporaryObject(pickerComponent, harness, {
                controller: backend, deviceState: {serial: "fixture-1", available: true}
            })
            verify(picker)
            compare(picker.showHoverTips, false)
            waitForRendering(picker)
            const refreshButton = findChild(picker, "devicePopupRefresh")
            compare(refreshButton.showHoverTips, false)
            click(refreshButton)
            compare(backend.refreshCalls, 1)
            const list = findChild(picker, "androidDeviceChoicesList")
            tryCompare(list, "count", 2)
            const second = list.itemAtIndex(1)
            verify(second)
            mouseClick(second, second.width / 2, second.height / 2)
            compare(backend.selectedSerial, "fixture-2")
            const processesButton = byText(picker, "查看设备进程")
            compare(processesButton.showHoverTips, false)
            click(processesButton)
            compare(backend.processSerial, "fixture-1")
            verify(picker.processListActive)
            const collapseButton = byText(picker, "收起")
            compare(collapseButton.showHoverTips, false)
            click(collapseButton)
            verify(!picker.showProcesses)
        }
        Component {
            id: fusionWorkspaceFixtureComponent
            Item {
                id: fixture
                width: 960
                height: 600
                property alias workspace: ws
                property alias mockSettings: settingsMock
                property alias mockApp: appMock

                QtObject {
                    id: settingsMock
                    property string workspaceOrientation: "portrait"
                    property bool workspaceOrientationLocked: false
                    property real workspacePortraitRatio: 0.0
                    property real workspaceLandscapeRatio: 0.0
                    property int portraitSaveCalls: 0
                    property int landscapeSaveCalls: 0
                    function saveWorkspaceOrientation(o) { workspaceOrientation = o; return true }
                    function saveWorkspaceOrientationLocked(l) { workspaceOrientationLocked = l; return true }
                    function saveWorkspacePortraitRatio(r) { workspacePortraitRatio = r; portraitSaveCalls++; return true }
                    function saveWorkspaceLandscapeRatio(r) { workspaceLandscapeRatio = r; landscapeSaveCalls++; return true }
                }
                QtObject {
                    id: appMock
                    property bool running: false
                    property bool scrcpyRunning: false
                    property size scrcpyVideoSize: Qt.size(1080, 1920)
                    property string statusText: "就绪"
                    property var selectedTool: ({ id: "tool.ps", title: "PS Script", workspace: "command", parameters: [] })
                    property var scrcpyDisplays: QtObject {
                        property string projectionState: "idle"
                        signal projectionRestored()
                    }
                    property bool scrcpyBackingActive: false
                    property string scrcpyBackingImageUrl: ""
                    property rect scrcpyBackingRect: Qt.rect(0, 0, 0, 0)
                    property var recentTools: []
                    property var lastScrcpyGeometry: ({})
                    function updateScrcpyGeometry(x, y, width, height, visible, overlayActive) {
                        lastScrcpyGeometry = { visible, overlayActive }
                    }
                    function parameterValuesFor(id) {
                        return id === "tool.ps" ? ({ n: "42" }) : ({})
                    }
                    function renderToolCommand(id, values) {
                        return id === "tool.ps" ? ("echo " + (values.n || "")) : "adb devices"
                    }
                    function runTool() { return true }
                    function stopTool() {}
                    function updateParameterValue() {}
                    function resetParameterValues() { return true }
                }
                QtObject {
                    id: terminalMock
                    property bool pluginInstalled: true
                    property bool running: false
                    property string terminalTabLayout: "horizontal"
                    property real terminalSidebarWidth: 216
                    property bool terminalSidebarCollapsed: false
                    property bool canCreateTerminalTab: true
                    property string activeTerminalTabId: ""
                    property string activeTerminalDirectory: ""
                    property string terminalName: "PowerShell 7"
                    property bool powerShellHistoryListViewEnabled: false
                    property var terminalTabs: []
                    property var terminalTabGroups: []
                    signal terminalData(string tabId, string chunk)
                    signal terminalSnapshotData(string tabId, string snapshot)
                    signal terminalResetRequested(string tabId)
                    signal terminalSessionRemoved(string tabId)
                    signal terminalGroupCreatedByDrop(string groupId)
                    function createTerminalTab() {}
                    function activateTerminalTab(id) { activeTerminalTabId = id }
                    function setTerminalTabLayout(l) { terminalTabLayout = l }
                    function toggleTerminalSidebar() {}
                    function setTerminalSidebarWidth(w) { terminalSidebarWidth = w }
                    function configureTerminalSyntaxColors() {}
                    function terminalDetached() {}
                    function terminalReady() {}
                    function clear() {}
                    function interrupt() {}
                    function restart() {}
                    function stop() {}
                    function openDirectoryInExplorer() { return true }
                }
                FusionWorkspace {
                    id: ws
                    anchors.fill: parent
                    appBackend: appMock
                    androidBackend: backend
                    terminalBackend: terminalMock
                    settingsBackend: settingsMock
                    parentWindow: fixture.Window.window
                    parameterValues: ({})
                    mode: "workspace"
                }
            }
        }
        function test_fusionProjectionStaysVisibleBehindOverlay() {
            const fixture = createTemporaryObject(fusionWorkspaceFixtureComponent, harness)
            verify(fixture)
            const ws = fixture.workspace
            const app = fixture.mockApp
            app.scrcpyRunning = true
            app.scrcpyDisplays.projectionState = "live"
            ws.overlaysVisible = false
            tryVerify(() => app.lastScrcpyGeometry.visible === true)
            compare(app.lastScrcpyGeometry.overlayActive, false)

            ws.projectionPickerVisible = true
            tryVerify(() => app.lastScrcpyGeometry.overlayActive === true)
            compare(app.lastScrcpyGeometry.visible, true)

            ws.projectionPickerVisible = false
            tryVerify(() => app.lastScrcpyGeometry.overlayActive === false)
            compare(app.lastScrcpyGeometry.visible, true)
        }
        function test_fusionTerminalMenus_data() {
            return [
                { tag: "portrait", orientation: "portrait", layout: "vertical" },
                { tag: "landscape", orientation: "landscape", layout: "horizontal" }
            ]
        }
        function test_fusionTerminalMenus(data) {
            const fixture = createTemporaryObject(fusionWorkspaceFixtureComponent, harness)
            verify(fixture)
            const ws = fixture.workspace
            const app = fixture.mockApp
            fixture.mockSettings.workspaceOrientation = data.orientation
            app.scrcpyRunning = true
            app.scrcpyDisplays.projectionState = "live"
            ws.terminalBackend.terminalTabLayout = data.layout
            ws.terminalBackend.activeTerminalTabId = "shell"
            ws.terminalBackend.terminalTabs = [{ tabId: "shell", title: "Shell", groupId: "", active: true }]
            tryVerify(() => app.lastScrcpyGeometry.visible && !ws.orientationAnimating)

            const view = findChild(ws, "terminalView")
            const menu = findChild(ws, "terminalContextMenu")
            view.contextMenuRequested(8, view.height - 8)
            tryCompare(menu, "opened", true)
            compare(app.lastScrcpyGeometry.overlayActive, true)
            compare(app.lastScrcpyGeometry.visible, true)
            menu.close()
            tryVerify(() => !app.lastScrcpyGeometry.overlayActive)

            const bar = findChild(ws, data.layout === "vertical" ? "verticalTerminalTabs" : "inlineTerminalHorizontalTabs")
            const tab = findChild(bar, "terminalTab_shell")
            const tabMenu = findChild(bar, "terminalTabContextMenu")
            mouseClick(tab, tab.width / 2, tab.height / 2, Qt.RightButton)
            tryCompare(tabMenu, "opened", true)
            compare(app.lastScrcpyGeometry.overlayActive, true)
            // Dismissing one menu must not unblock Android under a second overlay.
            ws.projectionPickerVisible = true
            tabMenu.close()
            tryCompare(tabMenu, "visible", false)
            compare(app.lastScrcpyGeometry.overlayActive, true)
            ws.projectionPickerVisible = false
            tryVerify(() => !app.lastScrcpyGeometry.overlayActive)
            compare(app.lastScrcpyGeometry.visible, true)
        }
        function test_fusionSplitterInteractionAndStyle() {
            const fixture = createTemporaryObject(fusionWorkspaceFixtureComponent, harness)
            verify(fixture)
            waitForRendering(fixture)
            const ws = fixture.workspace
            const castPane = findChild(ws, "fusionCastPane")
            const splitter = findChild(ws, "fusionSplitter")
            const grip = findChild(ws, "fusionSplitterGrip")
            const handle = findChild(ws, "fusionSplitterHandle")
            verify(castPane && splitter && grip && handle)

            // Grip color must follow theme outline (never broken black from invalid NumberAnimation)
            compare(grip.color, Theme.outline)
            compare(handle.cursorShape, Qt.SplitHCursor)

            const initialWidth = castPane.width
            // Single click without drag must NOT trigger dragging or overwrite auto-ratio
            mouseClick(handle, handle.width / 2, handle.height / 2, Qt.LeftButton)
            compare(ws.dragging, false)
            compare(fixture.mockSettings.portraitSaveCalls, 0)
            compare(fixture.mockSettings.workspacePortraitRatio, 0.0)

            // Right click must NOT trigger dragging
            mousePress(handle, handle.width / 2, handle.height / 2, Qt.RightButton)
            mouseMove(handle, handle.width / 2 + 60, handle.height / 2)
            compare(ws.dragging, false)
            mouseRelease(handle, handle.width / 2 + 60, handle.height / 2, Qt.RightButton)
            compare(fixture.mockSettings.portraitSaveCalls, 0)

            // Left-drag smoothly moves by delta without jump and persists ratio on release
            mousePress(handle, handle.width / 2, handle.height / 2, Qt.LeftButton)
            mouseMove(handle, handle.width / 2 + 80, handle.height / 2)
            compare(ws.dragging, true)
            fuzzyCompare(castPane.width, initialWidth + 80, 2)
            mouseRelease(handle, handle.width / 2 + 80, handle.height / 2, Qt.LeftButton)
            compare(ws.dragging, false)
            compare(fixture.mockSettings.portraitSaveCalls, 1)
            verify(fixture.mockSettings.workspacePortraitRatio > 0.0)
            fuzzyCompare(castPane.width, initialWidth + 80, 2)

            // Drag past the left limit and keep the full device selector usable after release.
            mousePress(handle, handle.width / 2, handle.height / 2, Qt.LeftButton)
            mouseMove(ws, 10, ws.height / 2)
            compare(ws.dragging, true)
            compare(castPane.width, 300)
            mouseRelease(ws, 10, ws.height / 2, Qt.LeftButton)
            compare(ws.dragging, false)
            compare(castPane.width, 300)

            // Double-click cleanly resets split ratio to 0.0
            const savesBeforeReset = fixture.mockSettings.portraitSaveCalls
            mouseDoubleClickSequence(handle, handle.width / 2, handle.height / 2, Qt.LeftButton)
            compare(ws.dragging, false)
            compare(fixture.mockSettings.portraitSaveCalls, savesBeforeReset + 1)
            compare(fixture.mockSettings.workspacePortraitRatio, 0.0)
        }
        Component {
            id: commandPaletteWindowFixtureComponent
            Item {
                id: paletteHost
                width: 960
                height: 700
                property alias palette: paletteWindow
                property alias mockCtrl: paletteCtrl
                property int importCalls: 0
                property int createCalls: 0
                property int editCalls: 0
                property int deleteCalls: 0
                property string lastEditToolId: ""
                property string lastDeleteToolId: ""
                property int sendToTerminalCalls: 0
                property var lastSentTool: null
                property var lastSentValues: null
                property string lastSentCommand: ""

                QtObject {
                    id: paletteCtrl
                    property var toolsModel: drawerTools
                    property bool visible: false
                    property bool backgroundMode: false
                    property bool pinned: false
                    property bool suspendAutoDismiss: false
                    property bool mainDialogOpen: false
                    property int canceledReplacements: 0
                    property int confirmedReplacements: 0
                    property string customScriptSearchQuery: ""
                    property string consoleText: ""
                    property string statusText: "就绪"
                    property bool running: false
                    property string toolSortMode: "added_time"
                    property string toolSortModeLabel: "按添加时间"
                    property var openCardIds: []
                    property bool pythonDoctorChecking: false
                    property bool pythonRuntimeBusy: false
                    property int attachCalls: 0
                    property int closeCalls: 0
                    property int pinCalls: 0
                    property int openMainCalls: 0
                    property int syncSelectionCalls: 0
                    property int runCalls: 0
                    property int stopCalls: 0
                    property int exportCalls: 0
                    property var lastRunValues: null
                    property string copiedText: ""
                    signal executionCapacityRequested(string victimTitle, string requestedTitle)
                    readonly property var _toolsMap: ({
                        "custom.modern": {
                            id: "custom.modern",
                            title: "Modern fixture",
                            description: "PowerShell 参数脚本",
                            editable: true,
                            executor: { kind: "powershell", command: "echo ${n}" },
                            parameters: [{ id: "n", label: "数值", kind: "text", default: "10", required: true }]
                        },
                        "custom.second": {
                            id: "custom.second",
                            title: "Second fixture",
                            description: "无参数 Python 脚本",
                            editable: true,
                            executor: { kind: "python", command: "print(1)" },
                            parameters: []
                        }
                    })
                    property var selectedTool: _toolsMap[drawerTools.selectedToolId] || ({})
                    signal opened()
                    signal toolParameterValuesChanged(string toolId)
                    signal stateChanged()
                    signal toastRequested(string message, bool error)
                    function attachWindow(window) { ++attachCalls }
                    function isCustomScript(id) { return !!_toolsMap[id] }
                    function runningFor(id) { return running && id === "custom.modern" }
                    function setToolSearchQuery(q) { customScriptSearchQuery = q }
                    function selectTool(id) {
                        drawerTools.select(id)
                        selectedTool = _toolsMap[id] || ({})
                    }
                    function selectedParameterValues() { return ({ n: "42" }) }
                    function renderToolCommand(id, values) {
                        return id === "custom.modern" ? ("echo " + (values.n || "")) : "print(1)"
                    }
                    function updateParameterValue() {}
                    function resetParameterValue() { return true }
                    function resetParameterValues() { return true }
                    function moveTool() { return true }
                    function moveToolRelative() { return true }
                    function setToolSortMode() { return true }
                    function checkSelectedPythonDependencies() { return true }
                    function exportSelectedScriptToClipboard() { ++exportCalls; return true }
                    function copyTextToClipboard(text) { copiedText = text; return true }
                    function clearConsole() { consoleText = "" }
                    function localPathFromUrl(url) { return url }
                    function chooseParameterFile(path) { return "" }
                    function chooseParameterDirectory(path) { return "" }
                    function setParameterDefault() { return true }
                    function saveParameterDefaults() { return true }
                    function runSelected(values) { ++runCalls; lastRunValues = values; return true }
                    function stopExecution() { ++stopCalls }
                    function closePalette(restoreFocus) { ++closeCalls; visible = false; stateChanged() }
                    function prepareManagement() {
                        if (mainDialogOpen || backgroundMode || !visible)
                            return false
                        closePalette(false)
                        return true
                    }
                    function cancelExecutionReplacement() { ++canceledReplacements }
                    function confirmExecutionReplacement() { ++confirmedReplacements }
                    function togglePinned() { ++pinCalls; pinned = !pinned }
                    function openMainWindow() { ++openMainCalls; closePalette(false) }
                    function syncSelectionToMainApp() { ++syncSelectionCalls }
                }

                CommandPaletteWindow {
                    id: paletteWindow
                    controller: paletteCtrl
                    onImportRequested: paletteHost.importCalls++
                    onCreateRequested: paletteHost.createCalls++
                    onEditRequested: function(toolId) {
                        ++paletteHost.editCalls
                        paletteHost.lastEditToolId = toolId
                    }
                    onDeleteRequested: function(toolId) {
                        ++paletteHost.deleteCalls
                        paletteHost.lastDeleteToolId = toolId
                    }
                    onSendToTerminalRequested: function(tool, values, renderedCommand) {
                        ++paletteHost.sendToTerminalCalls
                        paletteHost.lastSentTool = tool
                        paletteHost.lastSentValues = values
                        paletteHost.lastSentCommand = renderedCommand
                    }
                }
            }
        }
        function openCommandPaletteWindow() {
            const fixture = createTemporaryObject(commandPaletteWindowFixtureComponent, harness)
            verify(fixture)
            fixture.mockCtrl.visible = true
            fixture.palette.show()
            fixture.palette.requestActivate()
            fixture.mockCtrl.opened()
            const search = findChild(fixture.palette.contentItem, "scriptListSearch")
            tryVerify(() => search.activeFocus, 2000)
            return fixture
        }

        function test_commandPaletteHeaderModes() {
            const fixture = openCommandPaletteWindow()
            const palette = fixture.palette
            const ctrl = fixture.mockCtrl

            // Foreground mode: full management toolbar, no "open main window".
            compare(ctrl.backgroundMode, false)
            const importButton = findChild(palette.contentItem, "paletteImportScriptButton")
            const createButton = findChild(palette.contentItem, "paletteCreateScriptButton")
            const shareButton = findChild(palette.contentItem, "paletteShareScriptButton")
            const editButton = findChild(palette.contentItem, "paletteEditScriptButton")
            const deleteButton = findChild(palette.contentItem, "paletteDeleteScriptButton")
            const mainButton = findChild(palette.contentItem, "paletteOpenMainWindowButton")
            const pinButton = findChild(palette.contentItem, "palettePinButton")
            const closeButton = findChild(palette.contentItem, "closeCommandPaletteButton")
            const runButton = findChild(palette.contentItem, "paletteRunScriptButton")
            verify(importButton && importButton.visible)
            verify(createButton && createButton.visible)
            verify(shareButton && shareButton.visible)
            verify(editButton && editButton.visible)
            verify(deleteButton && deleteButton.visible)
            verify(mainButton && !mainButton.visible)
            verify(pinButton && pinButton.visible)
            verify(closeButton && closeButton.visible)
            verify(runButton && runButton.visible)

            // Audit #1: Share acts on the palette's own selection directly —
            // no sync into the main app, no signal round-trip, no closing.
            click(shareButton)
            compare(ctrl.exportCalls, 1)
            compare(fixture.editCalls + fixture.deleteCalls, 0)
            compare(ctrl.syncSelectionCalls, 0)
            compare(ctrl.closeCalls, 0)

            // Audit #1 & #4: Edit/Delete carry the selected toolId, hide this
            // always-on-top palette before the main-window dialog opens, and
            // never sync the palette selection into the main app.
            click(editButton)
            compare(fixture.editCalls, 1)
            compare(fixture.lastEditToolId, "custom.modern")
            compare(ctrl.closeCalls, 1)
            compare(ctrl.syncSelectionCalls, 0)
            ctrl.visible = true
            click(deleteButton)
            compare(fixture.deleteCalls, 1)
            compare(fixture.lastDeleteToolId, "custom.modern")
            compare(ctrl.closeCalls, 2)
            compare(ctrl.syncSelectionCalls, 0)

            // Audit #4: Import/Create also hide the palette first.
            ctrl.visible = true
            click(importButton)
            ctrl.visible = true
            click(createButton)
            compare(fixture.importCalls, 1)
            compare(fixture.createCalls, 1)
            compare(ctrl.closeCalls, 4)

            // Background mode: only "open main window", pin and close remain.
            ctrl.backgroundMode = true
            verify(!importButton.visible)
            verify(!createButton.visible)
            verify(!shareButton.visible)
            verify(!editButton.visible)
            verify(!deleteButton.visible)
            verify(mainButton.visible)
            verify(pinButton.visible)
            verify(closeButton.visible)

            click(mainButton)
            compare(ctrl.openMainCalls, 1)
            compare(ctrl.closeCalls, 5)

            // Pin and close always work in both modes.
            click(pinButton)
            compare(ctrl.pinCalls, 1)
            const closeFooter = findChild(palette.contentItem, "paletteCloseButton")
            verify(closeFooter && closeFooter.visible)
            click(closeButton)
            compare(ctrl.closeCalls, 6)
        }

        function test_commandPaletteTerminalEligibility() {
            const fixture = openCommandPaletteWindow()
            const palette = fixture.palette
            const ctrl = fixture.mockCtrl
            const send = findChild(palette.contentItem, "paletteSendToTerminalButton")
            verify(palette.hasSelectedTool)
            compare(palette.selectedTool.executor.kind, "powershell")
            verify(palette.canRunSelectedInTerminal)
            // Unified eligibility: the send button is visible in BOTH foreground
            // and background modes whenever the terminal plugin is installed and
            // the selection is a single-line shell command.
            tryVerify(() => send.visible)
            verify(send.enabled)

            ctrl.backgroundMode = true
            tryVerify(() => send.visible)
            ctrl.backgroundMode = false
            tryVerify(() => send.visible)

            // Hidden when the terminal plugin is missing...
            palette.terminalPluginInstalled = false
            compare(palette.canRunSelectedInTerminal, false)
            tryVerify(() => !send.visible)
            // ...or the selection is a python script...
            palette.terminalPluginInstalled = true
            ctrl.selectTool("custom.second")
            compare(palette.selectedTool.executor.kind, "python")
            compare(palette.canRunSelectedInTerminal, false)
            tryVerify(() => !send.visible)
            // ...or a multi-line command.
            ctrl.selectTool("custom.modern")
            ctrl.selectedTool = Object.assign({}, ctrl.selectedTool, {
                executor: { kind: "powershell", command: "echo a\necho b" }
            })
            compare(palette.canRunSelectedInTerminal, false)
            tryVerify(() => !send.visible)
            ctrl.selectTool("custom.modern")
            tryVerify(() => send.visible)

            for (const kind of ["powershell", "process", "batch", "bash", "internal", "url", "unknown"]) {
                const tool = {executor: {kind}}
                compare(palette.canRunInTerminal(tool, "echo ok"), ["powershell", "process", "batch"].includes(kind))
                for (const command of ["  ", "echo a\necho b", "echo a\r", "\necho b"])
                    compare(palette.canRunInTerminal(tool, command), false)
            }

            // The palette footer owns the run action: the duplicate header run
            // button stays hidden inside the palette window...
            const panel = findChild(palette.contentItem, "paletteDetailPanel")
            verify(panel)
            compare(panel.showHeaderRunButton, false)
            const headerRun = findChild(panel, "customHeaderRunButton")
            verify(headerRun)
            tryVerify(() => !headerRun.visible)
            // ...while CustomScriptsPage keeps it visible.
            backend.selectTool("custom.modern")
            const page = createTemporaryObject(customScriptsPageComponent, harness)
            const pageHeaderRun = findChild(page, "customHeaderRunButton")
            verify(pageHeaderRun)
            tryVerify(() => pageHeaderRun.visible)

            // The pin button keeps a compact two-character label.
            const pinButton = findChild(palette.contentItem, "palettePinButton")
            verify(pinButton)
            compare(pinButton.text, "置顶")
            ctrl.togglePinned()
            compare(pinButton.text, "置顶")
        }

        function test_commandPaletteSendToTerminalRequiresDeviceAndConfirms() {
            const fixture = openCommandPaletteWindow()
            const palette = fixture.palette
            const ctrl = fixture.mockCtrl
            palette.androidBackend = backend
            ctrl.selectedTool = Object.assign({}, ctrl.selectedTool, {
                uses_android_device: true, requires_android_device: true,
                presentation: {confirm_before_run: true}
            })
            const send = findChild(palette.contentItem, "paletteSendToTerminalButton")
            // Eligibility no longer depends on the main window's active page:
            // the button shows in the plain foreground palette as well.
            tryVerify(() => send.visible)

            send.clicked()
            compare(fixture.sendToTerminalCalls, 0)
            compare(ctrl.runCalls, 0)
            compare(send.text, "发送到终端")
            backend.selectedSerial = ""
            palette.sendSelectedToTerminal()
            compare(fixture.sendToTerminalCalls, 0)
            backend.selectedSerial = "fixture-1"
            palette.sendSelectedToTerminal()
            compare(fixture.sendToTerminalCalls, 0)
            const dialog = findChild(palette, "paletteConfirmRunDialog")
            tryVerify(() => dialog && dialog.visible)
            click(byText(dialog.contentItem, "继续运行"))
            tryCompare(dialog, "visible", false)
            compare(fixture.sendToTerminalCalls, 1)
            compare(fixture.lastSentCommand, "echo 42")
            compare(fixture.lastSentValues.n, "42")
        }

        function test_commandPaletteRunDoesNotCloseWindow() {
            const fixture = openCommandPaletteWindow()
            const palette = fixture.palette
            const ctrl = fixture.mockCtrl
            const panel = findChild(palette.contentItem, "paletteDetailPanel")
            verify(panel)
            const consolePanel = findChild(panel, "customConsolePanel")
            const consoleText = findChild(panel, "customConsoleText")
            verify(consolePanel && consoleText)
            const run = findChild(palette.contentItem, "paletteRunScriptButton")
            verify(run && run.enabled)
            compare(run.text, "运行")

            // Console output renders and the split panel expands on run.
            ctrl.consoleText = "第一步\n"
            tryVerify(() => consoleText.text.indexOf("第一步") >= 0)
            click(run)
            compare(ctrl.runCalls, 1)
            compare(ctrl.lastRunValues.n, "42")
            tryCompare(panel, "consoleExpanded", true)
            tryCompare(panel, "consoleReveal", 1)
            verify(palette.visible)
            compare(ctrl.closeCalls, 0)

            // Live output keeps streaming without recreating the document.
            ctrl.consoleText = "第一步\n第二步\n"
            tryVerify(() => consoleText.text.indexOf("第二步") >= 0)
            verify(palette.visible)
            compare(ctrl.closeCalls, 0)

            // Clear, copy and maximize operate on the palette console.
            click(findChild(panel, "customConsoleClearButton"))
            tryVerify(() => consoleText.text.length === 0)
            ctrl.consoleText = "输出内容"
            tryVerify(() => consoleText.text.length > 0)
            click(findChild(panel, "customConsoleCopyButton"))
            compare(ctrl.copiedText, "输出内容")
            click(findChild(panel, "customConsoleMaximizeButton"))
            tryCompare(panel, "consoleMaximizeProgress", 1)
            compare(findChild(panel, "customParameterPanel").opacity, 0)
            click(findChild(panel, "customConsoleMaximizeButton"))
            tryCompare(panel, "consoleMaximizeProgress", 0)
            verify(palette.visible)
            compare(ctrl.closeCalls, 0)

            // A running script turns the primary action into Stop.
            ctrl.running = true
            tryCompare(run, "text", "停止运行")
            click(run)
            compare(ctrl.stopCalls, 1)
            compare(ctrl.runCalls, 1)
            verify(palette.visible)
            compare(ctrl.closeCalls, 0)
        }

        function test_commandPaletteSortMenuAndDismissGuards() {
            const fixture = openCommandPaletteWindow()
            const palette = fixture.palette
            const ctrl = fixture.mockCtrl
            const list = findChild(palette.contentItem, "paletteScriptList")

            // An open sort menu suspends palette auto-dismiss.
            compare(ctrl.suspendAutoDismiss, false)
            click(findChild(list, "scriptListSort"))
            tryCompare(list, "menuOpen", true)
            compare(ctrl.suspendAutoDismiss, true)

            // Closing the menu releases the dismissal guard.
            list.closeMenus()
            tryCompare(list, "menuOpen", false)
            tryVerify(() => !ctrl.suspendAutoDismiss)

            // A secondary dialog in the main window suspends auto-dismiss AND
            // hides the always-on-top foreground palette (Fix #4).
            palette.secondaryDialogOpen = true
            compare(ctrl.suspendAutoDismiss, true)
            tryCompare(ctrl, "closeCalls", 1)
            palette.secondaryDialogOpen = false
            compare(ctrl.suspendAutoDismiss, false)

            // The footer close button dismisses the palette through the controller.
            click(findChild(palette.contentItem, "paletteCloseButton"))
            tryCompare(ctrl, "closeCalls", 2)
        }

        function test_commandPaletteHidesBehindMainModals() {
            const fixture = openCommandPaletteWindow()
            const palette = fixture.palette
            const ctrl = fixture.mockCtrl
            verify(palette.visible)
            verify(ctrl.visible)

            // Audit #4: a modal opening in the main window hides the
            // always-on-top foreground palette so it can never cover it.
            palette.secondaryDialogOpen = true
            tryCompare(ctrl, "closeCalls", 1)
            verify(!ctrl.visible)
            verify(ctrl.mainDialogOpen)
            ctrl.visible = true
            click(findChild(palette.contentItem, "paletteCreateScriptButton"))
            click(findChild(palette.contentItem, "paletteEditScriptButton"))
            compare(fixture.createCalls + fixture.editCalls, 0)

            // Background mode palettes never close on secondary dialogs.
            ctrl.visible = true
            ctrl.backgroundMode = true
            palette.secondaryDialogOpen = false
            palette.secondaryDialogOpen = true
            tryVerify(() => ctrl.closeCalls === 1 && ctrl.visible)
        }

        function test_commandPaletteHostsExecutionCapacityDialog() {
            const fixture = openCommandPaletteWindow()
            const palette = fixture.palette
            const ctrl = fixture.mockCtrl
            const dialog = findChild(palette, "paletteExecutionCapacityDialog")
            verify(dialog)
            verify(!dialog.visible)

            // Audit #5: while the palette is the visible foreground surface it
            // hosts the execution-capacity confirmation in its own window.
            ctrl.executionCapacityRequested("Victim fixture", "Requested fixture")
            tryCompare(dialog, "visible", true)
            compare(dialog.victimTitle, "Victim fixture")
            compare(dialog.requestedTitle, "Requested fixture")

            // The capacity dialog holds palette auto-dismiss while open.
            compare(ctrl.suspendAutoDismiss, true)
            dialog.close()
            tryVerify(() => !ctrl.suspendAutoDismiss)
            compare(ctrl.canceledReplacements, 1)
            ctrl.executionCapacityRequested("Victim", "Second")
            tryCompare(dialog, "opened", true)
            click(byText(dialog.contentItem, "停止并运行"))
            tryCompare(dialog, "visible", false)
            compare(ctrl.confirmedReplacements, 1)
            compare(ctrl.canceledReplacements, 1)
            ctrl.executionCapacityRequested("Victim", "Third")
            tryCompare(dialog, "opened", true)
            palette.hide()
            compare(ctrl.canceledReplacements, 2)
            tryCompare(dialog, "visible", false)
            compare(ctrl.confirmedReplacements, 1)
        }

        function test_commandPaletteSearchSubmitFiltersHeldAndModifiedEnter() {
            const fixture = openCommandPaletteWindow()
            const search = findChild(fixture.palette.contentItem, "scriptListSearch")
            const ctrl = fixture.mockCtrl
            keyClick(Qt.Key_Return)
            compare(ctrl.runCalls, 1)
            const held = {modifiers: Qt.NoModifier, isAutoRepeat: true, accepted: false}
            search.submitSearch(held)
            verify(held.accepted)
            keyClick(Qt.Key_Return, Qt.ShiftModifier)
            keyClick(Qt.Key_Enter, Qt.ControlModifier)
            compare(ctrl.runCalls, 1)
            keyClick(Qt.Key_Enter, Qt.KeypadModifier)
            compare(ctrl.runCalls, 2)
        }

        function test_commandPaletteConfirmRunAutoCancelsOnSelectionChange() {
            const fixture = openCommandPaletteWindow()
            const palette = fixture.palette
            const ctrl = fixture.mockCtrl
            ctrl.selectedTool = Object.assign({}, ctrl.selectedTool, {
                presentation: {confirm_before_run: true}
            })
            const dialog = findChild(palette, "paletteConfirmRunDialog")
            verify(dialog)
            const run = findChild(palette.contentItem, "paletteRunScriptButton")
            verify(run && run.enabled)

            click(run)
            tryCompare(dialog, "visible", true)
            // Audit #2: the confirmation freezes the tool it was opened for.
            compare(dialog.targetToolId, "custom.modern")
            compare(dialog.targetToolTitle, "Modern fixture")

            // An external selection change (tray recent tool, filter clearing)
            // auto-cancels the stale confirmation without running anything.
            ctrl.selectTool("custom.second")
            tryCompare(dialog, "visible", false)
            compare(ctrl.runCalls, 0)
            compare(fixture.sendToTerminalCalls, 0)
        }

        function test_commandEditorPinsTargetToolId() {
            const ctrl = createTemporaryObject(pinnedEditorControllerComponent, harness)
            verify(ctrl)
            const window = createTemporaryObject(commandEditorLayoutWindow, harness)
            verify(window)
            const dialog = createTemporaryObject(commandEditorComponent, window.contentItem, {
                controller: ctrl
            })
            verify(dialog)

            // Audit #1: the editor pins the toolId it was opened for.
            ctrl.selectTool("a")
            dialog.openForEdit("a")
            tryCompare(dialog, "opened", true)
            const titleField = findChild(dialog.contentItem, "commandEditorTitleField")
            verify(titleField)
            compare(dialog.editingToolId, "a")
            compare(titleField.text, "Tool A")
            compare(dialog.commandArea.text, "echo a")

            // The main selection moves while the editor is open.
            ctrl.selectTool("b")
            compare(dialog.editingToolId, "a")
            compare(titleField.text, "Tool A")

            titleField.text = "Renamed A"
            verify(dialog.hasUnsavedChanges)
            dialog.openForEdit("b")
            dialog.openForCreate("echo replacement", "batch")
            compare(dialog.editingToolId, "a")
            compare(titleField.text, "Renamed A")
            compare(dialog.commandArea.text, "echo a")
            verify(dialog.hasUnsavedChanges)
            click(byText(dialog.contentItem, "保存"))
            tryCompare(dialog, "visible", false)
            compare(ctrl.saveToolCalls, 1)
            compare(ctrl.savedToolId, "a")
            compare(ctrl.savedArguments.title, "Renamed A")
            compare(ctrl.saveSelectedCalls, 0)

            // Opening without a toolId falls back to the current selection.
            dialog.openForEdit()
            tryCompare(dialog, "opened", true)
            compare(dialog.editingToolId, "b")
            compare(titleField.text, "Tool B")
        }

        function test_settingsHotkeyRecorderOverridesShortcuts() {
            settingsBackend.globalHotkeyEnabled = true
            settingsBackend.globalHotkey = "Ctrl+Alt+K"
            settingsBackend.globalHotkeyConflict = false
            settingsBackend.globalHotkeyRegistered = true
            settingsBackend.globalHotkeyStatus = "已生效"
            settingsBackend.configurationStatus = ""
            const fixture = createTemporaryObject(settingsHotkeyComponent, harness)
            verify(fixture)
            waitForRendering(fixture)
            const recorder = findChild(fixture, "globalHotkeyRecorder")
            verify(recorder)

            // While NOT recording, Ctrl+K reaches the window shortcut.
            harness.Window.window.requestActivate()
            tryCompare(harness.Window.window, "active", true)
            fixture.forceActiveFocus()
            keyClick(Qt.Key_K, Qt.ControlModifier)
            tryCompare(fixture, "ctrlKActivations", 1)

            // Audit #8: while recording, the recorder claims every chord —
            // the window shortcut must not activate and the chord is captured.
            recorder.startRecording()
            verify(recorder.recording)
            keyClick(Qt.Key_K, Qt.ControlModifier)
            compare(fixture.ctrlKActivations, 1)
            tryVerify(() => !recorder.recording)
            compare(settingsBackend.globalHotkey, "Ctrl+K")
        }

        function test_scriptCollectionVisibleCountReactsToModel() {
            const view = createTemporaryObject(scriptCollectionComponent, harness, {
                controller: backend, listModel: collectionTools
            })
            verify(view)
            waitForRendering(view)
            // Audit #9: visibleCount follows the model count notification.
            compare(view.visibleCount, 1)
            collectionTools.remove(0)
            tryCompare(view, "visibleCount", 0)
            // The empty-state text renders once the collection is empty.
            verify(view.emptyText.length > 0)
            collectionTools.append({
                toolId: "collection.next", title: "Next fixture", iconName: "terminal",
                executorKind: "batch", selected: false, running: false
            })
            tryCompare(view, "visibleCount", 1)
        }

        function test_navigationRailMergeTransitionAnimation() {
            const rail = createTemporaryObject(shortcutRailComponent, harness, {
                navMerged: true,
                activePage: "workspace"
            })
            verify(rail)
            waitForRendering(rail)

            const workspaceBtn = findChild(rail, "workspaceNavButton")
            const terminalBtn = findChild(rail, "terminalNavButton")
            const customBtn = findChild(rail, "customNavButton")
            const recordingBtn = findChild(rail, "preset.android.recordingNavButton")
            const scrcpyBtn = findChild(rail, "preset.android.scrcpyNavButton")
            const videoBtn = findChild(rail, "preset.video_previewNavButton")
            const settingsBtn = findChild(rail, "settingsNavButton")
            const indicator = findChild(rail, "primaryNavigationIndicator")
            verify(workspaceBtn && terminalBtn && customBtn && recordingBtn && scrcpyBtn && videoBtn && settingsBtn && indicator)

            // Merged initial state
            compare(rail.mergeProgress, 1)
            compare(rail.mergeAnimating, false)
            compare(workspaceBtn.visible, true)
            compare(workspaceBtn.height, Theme.navigationItemHeight)
            compare(terminalBtn.visible, false)
            compare(terminalBtn.collapseReveal, 0)
            compare(customBtn.visible, false)
            compare(scrcpyBtn.visible, false)
            compare(recordingBtn.y, Theme.navigationItemHeight)
            compare(indicator.currentItem, workspaceBtn)
            const expectedIndicatorHeight = Theme.navigationItemHeight - 2 * Theme.navigationItemInset
            compare(indicator.height, expectedIndicatorHeight)
            const mergedSettingsY = settingsBtn.y

            // Unmerge: smoothly animates from 1 -> 0 while keeping indicator full height and preset delegates alive
            rail.navMerged = false
            rail.activePage = "terminal"
            compare(indicator.currentItem, terminalBtn)
            compare(indicator.height, expectedIndicatorHeight)
            tryVerify(() => rail.mergeAnimating && settingsBtn.y > mergedSettingsY
                && settingsBtn.y < mergedSettingsY + 2 * Theme.navigationItemHeight, 1000)
            compare(indicator.height, expectedIndicatorHeight)
            tryCompare(rail, "mergeProgress", 0, 1500)
            compare(rail.mergeAnimating, false)
            compare(workspaceBtn.visible, false)
            compare(workspaceBtn.collapseReveal, 0)
            compare(terminalBtn.visible, true)
            compare(terminalBtn.height, Theme.navigationItemHeight)
            compare(customBtn.visible, true)
            compare(customBtn.height, Theme.navigationItemHeight)
            compare(scrcpyBtn.visible, true)
            compare(scrcpyBtn.height, Theme.navigationItemHeight)
            compare(settingsBtn.y, mergedSettingsY + 2 * Theme.navigationItemHeight)

            // Re-merge: smoothly animates back to 1 without recreating preset buttons
            rail.navMerged = true
            rail.activePage = "workspace"
            tryVerify(() => rail.mergeAnimating && rail.mergeProgress > 0 && rail.mergeProgress < 1, 1000)
            tryCompare(rail, "mergeProgress", 1, 1500)
            compare(findChild(rail, "preset.android.recordingNavButton"), recordingBtn)
            compare(findChild(rail, "preset.video_previewNavButton"), videoBtn)
            compare(settingsBtn.y, mergedSettingsY)

            // Reduced motion: snaps immediately without animation
            const previousMotionPreferences = Theme.motionPreferences
            try {
                Theme.motionPreferences = testMotionPreferences
                testMotionPreferences.reducedMotion = true
                rail.navMerged = false
                compare(rail.mergeProgress, 0)
                compare(rail.mergeAnimating, false)
                rail.navMerged = true
                compare(rail.mergeProgress, 1)
                compare(rail.mergeAnimating, false)
            } finally {
                testMotionPreferences.reducedMotion = false
                Theme.motionPreferences = previousMotionPreferences
            }
        }
    }
}
