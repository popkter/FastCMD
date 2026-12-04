import QtQuick
import QtQuick.Controls
import QtTest
import "../qml/components"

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
        property int guideCalls: 0
        property string pythonEnvironmentDirectory: "test-python"
        property bool pythonDependencyInstalling: false
        property bool pythonRuntimeBusy: false
        property string installedPackages: ""
        property int cancelCalls: 0
        property bool loaded: true
        property bool busy: false
        property bool playing: false
        property real rate: 1
        property real volume: 1
        property int resolution: 0
        property var resolutionOptions: [{label: "Original", value: 0}, {label: "240p", value: 240}]
        property var playlist: []
        property bool listVisible: false
        property string fileName: "fixture.mp4"
        property bool previewOptimizing: false
        property bool previewReady: true
        property int lastStep: 0
        property int openCalls: 0
        property var androidDevices: [{serial: "fixture-1", model: "Test_Device"}, {serial: "fixture-2", model: "Other_Device"}]
        property bool androidDeviceRefreshing: false
        property string selectedSerial: ""
        property string processSerial: ""
        property bool processRefreshing: false
        property string processError: ""
        property var processes: [{label: "fixture · PID 123"}]
        property int refreshCalls: 0

        function saveParameterDefaults(values) { savedDefaults = values; return true }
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
        function step(direction) { lastStep = direction }
        function togglePlayback() { playing = !playing }
        function setRate(value) { rate = value }
        function setResolution(value) { resolution = value }
        function toggleList() { listVisible = !listVisible }
        function toggleMute() { volume = volume > 0 ? 0 : 1 }
        function refreshAndroidDevices() { ++refreshCalls }
        function selectAndroidDevice(serial) { selectedSerial = serial }
        function refreshProcesses(serial) { processSerial = serial }
    }

    Component {
        id: parameterComponent
        ParameterField { width: 400; height: 44 }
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
        id: toolbarComponent
        VideoToolbar { width: 850; height: 48 }
    }
    Component {
        id: pickerComponent
        AndroidDevicePicker { width: 400 }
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
            backend.guideCalls = 0
            backend.installedPackages = ""
            backend.cancelCalls = 0
            backend.pythonDependencyInstalling = false
            backend.pythonRuntimeBusy = false
            backend.playing = false
            backend.lastStep = 0
            backend.rate = 1
            backend.resolution = 0
            backend.selectedSerial = ""
            backend.processSerial = ""
            backend.refreshCalls = 0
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
        function test_androidDevicePicker() {
            const picker = createTemporaryObject(pickerComponent, harness, {
                controller: backend, deviceState: {serial: "fixture-1", available: true}
            })
            verify(picker)
            waitForRendering(picker)
            click(findChild(picker, "devicePopupRefresh"))
            compare(backend.refreshCalls, 1)
            const list = findChild(picker, "androidDeviceChoicesList")
            tryCompare(list, "count", 2)
            const second = list.itemAtIndex(1)
            verify(second)
            mouseClick(second, second.width / 2, second.height / 2)
            compare(backend.selectedSerial, "fixture-2")
            click(byText(picker, "查看设备进程"))
            compare(backend.processSerial, "fixture-1")
            verify(picker.processListActive)
            click(byText(picker, "收起"))
            verify(!picker.showProcesses)
        }
    }
}
