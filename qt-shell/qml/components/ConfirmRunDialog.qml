import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

AppDialog {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root
    animatePresentation: true
    required property var controller
    required property var parentWindow
    property var pendingValues: ({})
    property var confirmCallback: null
    // Frozen snapshot of the tool the confirmation was requested for. The
    // title stays stable and the run call keeps addressing this tool even if
    // the selection moves elsewhere while the dialog is open.
    property string targetToolId: ""
    property string targetToolTitle: ""
    property double targetRevision: 0
    signal targetInvalidated()
    compactLayout: true
    width: Math.min(Theme.compactDialogWidth, parentWindow.width - 24)
    height: Math.min(body.implicitHeight + topPadding + bottomPadding, parentWindow.height - 24)
    closePolicy: Popup.CloseOnEscape
    function targetIsCurrent() {
        if (!targetRevision)
            return true
        const tool = typeof controller.toolData === "function"
            ? controller.toolData(targetToolId) : controller.selectedTool
        return !!tool && tool.id === targetToolId && tool.revision === targetRevision
    }
    function cancelIfStale() {
        if (visible && !closing && !targetIsCurrent()) {
            targetInvalidated()
            close()
        }
    }
    Connections {
        target: root.controller
        ignoreUnknownSignals: true
        function onSelectedToolDataChanged() { root.cancelIfStale() }
        function onSelectedToolChanged() { root.cancelIfStale() }
        function onToolsChanged() { root.cancelIfStale() }
    }
    function openForRun(values, callback, toolId, toolTitle, revision) {
        if (visible)
            return false
        targetToolId = (toolId && String(toolId).length > 0) ? String(toolId)
            : (controller && controller.selectedTool && controller.selectedTool.id
               ? String(controller.selectedTool.id) : "")
        targetToolTitle = ((toolTitle && String(toolTitle).length > 0) ? String(toolTitle)
            : (controller && controller.selectedTool && controller.selectedTool.title
               ? String(controller.selectedTool.title) : "")) || "当前脚本"
        targetRevision = revision ?? (controller.selectedTool?.revision || 0)
        if (!targetIsCurrent()) {
            targetInvalidated()
            return false
        }
        pendingValues = Object.assign({}, values)
        confirmCallback = callback || null
        open()
        return true
    }
    onClosed: {
        confirmCallback = null
        targetToolId = ""
        targetToolTitle = ""
        targetRevision = 0
        pendingValues = ({})
    }
    contentItem: ColumnLayout {
        id: body
        spacing: Theme.space12
        DialogHeading {
            Layout.fillWidth: true
            title: "运行“" + (root.targetToolTitle || "当前脚本") + "”？"
            description: "运行前请确认目标设备与输入参数。"
            iconName: "play_arrow"
        }
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: _visualPalette.outlineVariant }
        RowLayout {
            Layout.fillWidth: true; spacing: Theme.space8
            Item { Layout.fillWidth: true }
            DialogActionButton { text: "取消"; onClicked: root.close() }
            DialogActionButton {
                objectName: "confirmRunContinueButton"
                implicitHeight: Theme.controlHeight; radius: Theme.radiusSmall
                text: "继续运行"; iconName: ""
                primaryAction: true
                onClicked: {
                    if (!root.visible || root.closing)
                        return
                    if (!root.targetIsCurrent()) {
                        root.cancelIfStale()
                        return
                    }
                    const callback = root.confirmCallback
                    const toolId = root.targetToolId
                    const revision = root.targetRevision
                    const values = root.pendingValues
                    const backend = root.controller
                    root.close()
                    if (typeof callback === "function")
                        callback()
                    else if (toolId.length > 0
                             && typeof backend.runTool === "function")
                        backend.runTool(toolId, values, revision)
                    else
                        backend.runSelected(values, revision)
                }
            }
        }
    }
}
