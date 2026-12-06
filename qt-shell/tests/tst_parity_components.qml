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
            property string externalEditStatus: "已在外部编辑器打开，保存后自动同步"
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
                externalEditActive = true
                externalEditStateChanged()
                return true
            }
            function stopExternalEdit() {
                ++stopCalls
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
        id: commandEditorComponent
        CommandEditorDialog {}
    }
    Component {
        id: detailPanelComponent
        CustomToolDetailPanel { width: 800; height: 620 }
    }
    Component {
        id: guideComponent
        GuideTemplatePreview { width: 600 }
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
        property string floatingLauncherStyle: "default"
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
            click(byText(field.item, "设为默认值"))
            compare(backend.savedDefaults.message, "saved from form")
            compare(field.parameterValues.message, "saved from form")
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
            click(toggle)
            tryVerify(() => result.visible)
            compare(result.text, "echo old")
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
            verify(dialog.width > normalWidth)
            verify(!title.visible)
            click(findChild(dialog.contentItem, "commandEditorExpandButton"))
            verify(!dialog.expandedEditor)
            verify(title.visible)
            click(findChild(dialog.contentItem, "commandEditorExpandButton"))
            verify(dialog.expandedEditor)
            waitForRendering(dialog.contentItem)
            click(findChild(dialog.contentItem, "commandEditorExternalEditButton"))
            verify(mock.externalEditActive)
            compare(mock.openedContent, script.text)
            verify(findChild(dialog.contentItem, "commandEditorExternalBanner").visible)
            mock.externalContentUpdated("echo ${Name:old}")
            compare(script.text, "echo ${Name:old}")
            compare(dialog.templatePreviewResult, "echo old")
            click(findChild(dialog.contentItem, "commandEditorStopExternalButton"))
            verify(!mock.externalEditActive)
            click(findChild(dialog.contentItem, "commandEditorExternalEditButton"))
            verify(mock.externalEditActive)
            script.forceActiveFocus()
            keyClick(Qt.Key_Escape)
            const confirm = findChild(dialog, "commandEditorDiscardConfirm")
            tryVerify(() => confirm.opened)
            click(findChild(confirm.contentItem, "commandEditorKeepEditingButton"))
            tryCompare(confirm, "opened", false)
            verify(dialog.opened)
            dialog.requestClose()
            tryVerify(() => confirm.opened)
            click(findChild(confirm.contentItem, "commandEditorConfirmDiscardButton"))
            tryCompare(dialog, "opened", false)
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
            click(byText(field.item, "设为默认值"))
            compare(backend.savedDefaults.value, data.value)
            compare(saved.count, 1)
            compare(Array.from(saved.signalArguments[0]), ["value", true])
            field.parameter = Object.assign({}, parameter, {default: data.value})
            tryVerify(() => !field.dirty)
            backend.saveDefaultsOk = false
            click(byText(field.item, "设为默认值"))
            compare(Array.from(saved.signalArguments[1]), ["value", false])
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
            click(reset)
            tryCompare(findChild(panel, "customParameterInput_body").item, "text", "saved")
            tryVerify(() => !reset.visible)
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
            panel.consoleExpanded = true
            tryCompare(panel, "consoleReveal", 1)
            tryCompare(panel, "consoleMaximizeProgress", 0)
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
            click(byText(input.item, "设为默认值"))
            compare(Array.from(toast.signalArguments[1]), ["已设为默认值", false])
            const refreshedInput = findChild(panel, "customParameterInput_name")
            tryVerify(() => refreshedInput.item && !refreshedInput.dirty)
            backend.saveDefaultsOk = false
            click(byText(refreshedInput.item, "设为默认值"))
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
            compare(weekly.border.width, 1)
            verify(weekly.iconName.length > 0)
            compare(weekly.implicitHeight, 32)
            verify(!daily.chosen)
            compare(daily.border.width, 0)
            const y = daily.mapToItem(scroll.contentItem, 0, 0).y
            scroll.contentY = Math.max(0, Math.min(y - scroll.height / 2,
                scroll.contentHeight - scroll.height))
            waitForRendering(page)
            click(daily)
            compare(updateBackend.updateCheckFrequency, "daily")
            compare(daily.border.width, 1)
            compare(weekly.border.width, 0)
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
            for (const choice of [mario, winxp]) {
                click(choice)
                expectedStyles.push(choice === mario ? "mario" : "winxp")
                compare(settingsBackend.savedThemeStyles, expectedStyles)
                compare(choice.color, Theme.primaryContainer)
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
                    compare(button.border.color, Theme.outline)
                    compare(button.foregroundColor, Theme.textSecondary)
                }
                compare(light.color, Theme.surfaceContainerHigh)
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
            click(custom)
            compare(settingsBackend.savedThemeStyles, ["glass", "material3", "mario", "winxp", "custom"])
            const styleRow = findChild(page, "themeChoiceRow")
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
            tryCompare(dialog, "opened", false)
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
        function test_videoWorkspaceShortcuts() {
            const workspace = createTemporaryObject(videoWorkspaceComponent, harness, {controller: backend})
            verify(workspace)
            waitForRendering(workspace)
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
            mousePress(first, 18, first.height / 2)
            mouseMove(first, 18, destinationY, 20, Qt.LeftButton)
            mouseRelease(first, 18, destinationY)
            compare(backend.reorderVideoCalls, 1)
            compare(backend.lastReorderFrom, 0)
            compare(backend.lastReorderTo, 2)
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
            tryCompare(dialog, "opened", false)
            manager.plugins = [{
                id: "python", name: "Python", version: "3.14", installed: true,
                recorded: true, managed: true, supportsCustom: true, busy: false,
                status: "已安装", latest: "", canUpdate: false, progress: 0
            }]
            verify(findChild(panel, "checkPluginUpdate_python").visible)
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
            tryCompare(dialog, "opened", false)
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
            tryCompare(dialog, "opened", false)
            dialog.open()
            tryCompare(dialog, "opened", true)
            keyClick(Qt.Key_Escape)
            tryCompare(dialog, "opened", false)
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
            mouseClick(selector, 100, 12)
            tryCompare(selector, "popupVisible", true)
            const popup = findChild(selector, "toolDevicePopup")
            tryCompare(popup, "width", 210)
            compare(popup.x, Math.max(8, Math.min(selector.mapToItem(popup.parent, 0, 0).x, popup.parent.width - 218)))
            selector.width = 250
            tryCompare(popup, "width", 250)
            mouseClick(selector, 100, 12)
            tryCompare(selector, "popupVisible", false)
            mouseClick(selector, 100, 12)
            tryCompare(selector, "popupVisible", true)
            selector.closeDeviceMenu()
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
    }
}
