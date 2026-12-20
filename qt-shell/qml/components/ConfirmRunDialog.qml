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
    compactLayout: true
    width: Math.min(Theme.compactDialogWidth, parentWindow.width - 24)
    height: Math.min(body.implicitHeight + topPadding + bottomPadding, parentWindow.height - 24)
    closePolicy: Popup.CloseOnEscape
    function openForRun(values, callback) {
        pendingValues = Object.assign({}, values)
        confirmCallback = callback || null
        open()
    }
    onClosed: confirmCallback = null
    contentItem: ColumnLayout {
        id: body
        spacing: Theme.space12
        DialogHeading {
            Layout.fillWidth: true
            title: "运行“" + (root.controller.selectedTool.title || "当前脚本") + "”？"
            description: "运行前请确认目标设备与输入参数。"
            iconName: "play_arrow"
        }
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: _visualPalette.outlineVariant }
        RowLayout {
            Layout.fillWidth: true; spacing: Theme.space8
            Item { Layout.fillWidth: true }
            DialogActionButton { text: "取消"; onClicked: root.close() }
            DialogActionButton {
                implicitHeight: Theme.controlHeight; radius: Theme.radiusSmall
                text: "继续运行"; iconName: ""
                primaryAction: true
                onClicked: {
                    if (root.closing)
                        return
                    const callback = root.confirmCallback
                    root.close()
                    if (typeof callback === "function")
                        callback()
                    else
                        root.controller.runSelected(root.pendingValues)
                }
            }
        }
    }
}
