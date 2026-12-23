import QtQuick
import QtQuick.Controls
import QtQuick.Window
import "../theme"

// Standard custom-script card window, used exclusively by the "card" floating
// launcher style. One window per tool, driven by a ToolSessionController.
Window {
    id: root
    readonly property var _visualPalette: Theme.paletteFor(this)
    readonly property bool glassBackgroundReady: desktopBackground.ready
    readonly property bool glassEnabled: _visualPalette.glassMode
    readonly property bool systemBackdropTinted: desktopBackground.drawBackground
    property var backdropBackend: typeof systemBackdropController !== "undefined"
        ? systemBackdropController : null
    readonly property bool nativeCardFrame: !!backdropBackend
        && backdropBackend.cardFramesSupported === true
    function prepareNativeCardFrame() {
        if (backdropBackend && backdropBackend.prepareCardWindow)
            backdropBackend.prepareCardWindow(root)
    }
    Component.onCompleted: prepareNativeCardFrame()
    onNativeCardFrameChanged: Qt.callLater(prepareNativeCardFrame)
    DesktopBackground {
        id: desktopBackground; hostWindow: root
        enabledForWindow: root.nativeCardFrame
        anchors.fill: parent; z: -10
    }
    objectName: "recentToolWindow"
    transientParent: null
    title: root.selectedTool.title || "运行脚本"

    property string toolId: ""
    property var toolController: appController
    readonly property var selectedTool: toolController.selectedTool
    property bool ownsController: false
    property bool presented: false
    property bool closing: false
    property bool pinned: false
    signal cardPresented(string presentedToolId)
    signal cardActivated(string activatedToolId)
    signal dismissed(string dismissedToolId)
    readonly property bool customScriptMode: root.selectedTool.section === "custom"
        && root.selectedTool.workspace === "command"

    onClosing: {
        if (closing) return
        closing = true
        // Hide immediately; Main releases the window after the dismissal signal.
        visible = false
        dismissed(toolId)
    }
    onFrameSwapped: {
        if (!presented && visible && toolId.length > 0) {
            presented = true
            // Never mutate the source ListView/model from a frame callback.
            Qt.callLater(notifyPresented)
        }
    }
    function notifyPresented() {
        if (visible && !closing) cardPresented(toolId)
    }
    onActiveChanged: if (active) {
        if (toolId.length > 0 && !closing) cardActivated(toolId)
    }
    Component.onDestruction: {
        if (ownsController && toolController)
            toolController.dispose()
    }
    property var parameterValues: ({})
    property var deviceController

    width: 368
    height: Math.min(476, Screen.height - 80)
    visible: false
    flags: Qt.Window | (nativeCardFrame ? Qt.CustomizeWindowHint
        : Qt.FramelessWindowHint) | Qt.NoDropShadowWindowHint
        | (pinned ? Qt.WindowStaysOnTopHint : 0)
    color: "transparent"

    function syncParameterValues() {
        const values = {}
        for (const param of toolController.selectedTool.parameters || [])
            values[param.id] = param.default
        parameterValues = typeof toolController.parameterValues === "function"
            ? Object.assign(values, toolController.parameterValues()) : values
    }
    Connections {
        target: root.toolController
        ignoreUnknownSignals: true
        function onParameterValuesChanged() { root.syncParameterValues() }
    }

    function showWithTool(tid) {
        closing = false
        presented = false
        toolId = tid
        if (ownsController && toolController)
            toolController.dispose()
        var session = appController.createToolSession(tid)
        if (!session)
            return false
        toolController = session
        ownsController = true
        session.attachWindow(root)
        syncParameterValues()
        formLoader.active = true
        session.placeWindow("standard")
        visible = true
        requestActivate()
        return true
    }

    function activateCard() {
        if (closing) return
        if (visibility === Window.Minimized)
            showNormal()
        raise()
        requestActivate()
    }

    function dismissCard() {
        if (closing) return
        if (visible) {
            close()
        } else {
            dismissed(toolId)
        }
    }

    function runCustomScript() {
        if (root.toolController.running)
            root.toolController.stopExecution()
        else if (root.selectedTool.presentation && root.selectedTool.presentation.confirm_before_run) {
            if (runConfirmationLoader.active) return
            runConfirmationLoader.active = true
            Qt.callLater(openRunConfirmation, Object.assign({}, parameterValues),
                         selectedTool.id, selectedTool.title, selectedTool.revision)
        }
        else
            root.toolController.runSelected(root.parameterValues)
    }

    function openRunConfirmation(values, id, title, revision) {
        if (!visible || closing || !runConfirmationLoader.item
                || !runConfirmationLoader.item.openForRun(values, null, id, title, revision))
            runConfirmationLoader.active = false
    }

    Shortcut {
        sequence: "Esc"
        context: Qt.WindowShortcut
        autoRepeat: false
        enabled: root.visible && !root.closing
        onActivated: {
            if (runConfirmationLoader.active && runConfirmationLoader.item
                    && runConfirmationLoader.item.visible) {
                runConfirmationLoader.item.close()
            } else if (formLoader.item && formLoader.item.hasOpenPopup) {
                formLoader.item.closeOpenPopups()
            } else {
                root.dismissCard()
            }
        }
    }

    // ── Main content ───────────────────────────────────────
    Loader {
        id: formLoader
        objectName: "recentToolFormLoader"
        anchors.fill: parent
        active: false
        sourceComponent: RecentToolContent { dialog: root }
    }
    Loader {
        id: runConfirmationLoader
        objectName: "recentToolConfirmRunLoader"
        active: false
        sourceComponent: ConfirmRunDialog {
            controller: root.toolController
            parentWindow: root
            onClosed: runConfirmationLoader.active = false
        }
    }
}
