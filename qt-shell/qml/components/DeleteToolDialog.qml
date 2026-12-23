import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

AppDialog {
    id: root
    animatePresentation: true
    required property var controller
    required property var parentWindow
    // Pinned delete target captured when the dialog is requested. Freezing it
    // here keeps the confirmation, title and delete call addressed to the exact
    // tool even if the main selection moves while the dialog is open.
    property string targetToolId: ""
    property string targetToolTitle: ""
    compactLayout: true
    width: Math.min(Theme.compactDialogWidth, parentWindow.width - 24)
    height: Math.min(body.implicitHeight + topPadding + bottomPadding, parentWindow.height - 24)
    closePolicy: Popup.CloseOnEscape
    function openForTool(toolId) {
        targetToolId = (toolId && String(toolId).length > 0) ? String(toolId)
            : (controller && controller.selectedTool && controller.selectedTool.id
               ? String(controller.selectedTool.id) : "")
        const tool = (targetToolId.length > 0
                      && typeof controller.toolData === "function")
            ? controller.toolData(targetToolId)
            : (controller ? controller.selectedTool : null)
        targetToolTitle = (tool && tool.title) ? String(tool.title) : "当前脚本"
        open()
    }
    onAboutToShow: {
        // Plain open() still resolves the current main selection.
        if (targetToolId.length === 0) {
            targetToolId = (controller && controller.selectedTool && controller.selectedTool.id
                ? String(controller.selectedTool.id) : "")
            targetToolTitle = (controller && controller.selectedTool && controller.selectedTool.title)
                ? String(controller.selectedTool.title) : "当前脚本"
        }
    }
    onClosed: {
        targetToolId = ""
        targetToolTitle = ""
    }
    contentItem: ColumnLayout {
        id: body
        spacing: Theme.space12
        DialogHeading {
            Layout.fillWidth: true
            title: "删除脚本？"
            iconName: "delete_outline"
            destructive: true
            description: "“" + (root.targetToolTitle || "当前脚本") + "”将从本地删除，删除前会自动备份。"
        }
        RowLayout {
            Layout.fillWidth: true; spacing: Theme.space8
            Item { Layout.fillWidth: true }
            DialogActionButton {
                text: "取消"
                onClicked: root.close()
            }
            DialogActionButton {
                text: "删除"
                destructive: true
                onClicked: {
                    if (root.closing)
                        return
                    const deleted = root.targetToolId.length > 0
                        && typeof root.controller.deleteTool === "function"
                        ? root.controller.deleteTool(root.targetToolId)
                        : root.controller.deleteSelected()
                    if (deleted)
                        root.close()
                }
            }
        }
    }
}
