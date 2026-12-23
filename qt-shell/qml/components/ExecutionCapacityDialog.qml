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
    // Hosts that open the dialog themselves (palette window, main window when
    // the palette is visible) disable the signal-driven auto-open and call
    // openForCapacity explicitly instead.
    property bool autoOpen: true
    property string victimTitle: ""
    property string requestedTitle: ""
    property bool pending: false

    compactLayout: true
    width: Math.min(Theme.compactDialogWidth, parent ? parent.width - 24 : Theme.compactDialogWidth)
    height: Math.min(body.implicitHeight + topPadding + bottomPadding,
                     parent ? parent.height - 24 : 480)
    anchors.centerIn: Overlay.overlay
    modal: true
    closePolicy: Popup.NoAutoClose
    function openForCapacity(victim, requested) {
        victimTitle = victim
        requestedTitle = requested
        pending = true
        open()
    }
    // A window hide, Alt+F4 or a programmatic close must also release the
    // backend's single pending replacement, before the exit animation ends.
    onAboutToHide: {
        if (pending) {
            pending = false
            controller.cancelExecutionReplacement()
        }
    }
    Connections {
        target: root.controller
        function onExecutionCapacityRequested(victimTitle, requestedTitle) {
            if (!root.autoOpen)
                return
            root.openForCapacity(victimTitle, requestedTitle)
        }
    }

    contentItem: ColumnLayout {
        id: body
        spacing: Theme.space12

        DialogHeading {
            Layout.fillWidth: true
            title: "运行名额已用完"
            description: "停止一个正在运行的任务后可继续"
            iconName: "swap_horiz"
        }
        DialogMessage {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 32
            text: "是否停止最先运行的“" + root.victimTitle
                  + "”，并开始“" + root.requestedTitle + "”？"
        }
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: _visualPalette.outlineVariant }
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space8
            Item { Layout.fillWidth: true }
            DialogActionButton {
                implicitHeight: Theme.controlHeight
                text: "取消"
                iconName: "close"
                tonal: true
                onClicked: root.close()
            }
            DialogActionButton {
                objectName: "confirmReplacementButton"
                implicitHeight: Theme.controlHeight
                text: "停止并运行"
                primaryAction: true
                iconName: "play_arrow"
                onClicked: {
                    if (!root.pending || root.closing)
                        return
                    root.pending = false
                    root.close()
                    root.controller.confirmExecutionReplacement()
                }
            }
        }
    }
}
