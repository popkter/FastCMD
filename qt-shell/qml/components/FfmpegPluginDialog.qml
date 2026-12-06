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
    property bool cancelRequested: false
    width: Math.min(Theme.dialogWidth, Overlay.overlay.width - 24)
    height: Math.min(Math.max(321, body.implicitHeight + 48), Overlay.overlay.height - 24)
    closePolicy: controller && controller.mediaInstalling ? Popup.NoAutoClose : Popup.CloseOnEscape

    function cancel() {
        if (!controller || !controller.mediaInstalling) { close(); return }
        if (!cancelRequested && controller.cancelMediaInstall())
            cancelRequested = true
    }
    onAboutToShow: cancelRequested = false
    onClosed: cancelRequested = false
    Connections {
        target: root.controller
        function onMediaInstallFinished(success, message) {
            if (root.cancelRequested) { root.cancelRequested = false; root.close() }
        }
    }
    contentItem: ColumnLayout {
        id: body
        spacing: Theme.space16
        DialogHeading {
            objectName: "ffmpegPluginHeading"
            Layout.fillWidth: true
            title: root.controller && root.controller.mediaAvailable ? "FFmpeg 视频插件"
                : root.controller && root.controller.mediaRepairable ? "修复 FFmpeg 视频插件" : "安装 FFmpeg 视频插件"
            description: "安装后可播放本地视频并使用逐帧预览"
            iconName: "video_library"
        }
        Rectangle {
            Layout.fillWidth: true; Layout.preferredHeight: Theme.controlHeightLarge
            radius: Theme.radiusSmall; color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainer
            GlassSurface { anchors.fill: parent; cornerRadius: parent.radius; tintColor: _visualPalette.surfaceContainer; z: -0.5 }
            border.color: _visualPalette.outlineVariant
            Text {
                objectName: "ffmpegPluginVersion"
                anchors.left: parent.left; anchors.leftMargin: Theme.space16; anchors.verticalCenter: parent.verticalCenter
                text: root.controller ? root.controller.mediaPluginVersion : ""
                color: _visualPalette.textPrimary; font.pixelSize: Theme.fontBody
            }
        }
        DialogMessage {
            objectName: "ffmpegPluginStatus"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 32
            text: root.controller && root.controller.mediaInstallStatus && root.controller.mediaInstallStatus !== "未安装"
                ? root.controller.mediaInstallStatus : "将下载应用专用的官方 FFmpeg 运行环境"
            foregroundColor: text.indexOf("失败") >= 0 ? _visualPalette.errorColor : _visualPalette.textSecondary
        }
        AppProgressBar {
            objectName: "ffmpegPluginProgress"
            Layout.fillWidth: true; Layout.preferredHeight: 6
            visible: root.controller && root.controller.mediaInstalling
            from: 0; to: 100; value: root.controller ? root.controller.mediaInstallProgress : 0
            indeterminate: root.controller && root.controller.mediaInstallProgress === 0
        }
        Text {
            objectName: "ffmpegPluginDirectory"
            Layout.fillWidth: true
            text: root.controller ? root.controller.mediaPluginDirectory : ""
            color: _visualPalette.textSecondary; font.pixelSize: Theme.fontCaption
            elide: Text.ElideMiddle
        }
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: _visualPalette.outlineVariant }
        RowLayout {
            Layout.fillWidth: true; spacing: Theme.space8
            Item { Layout.fillWidth: true }
            DialogActionButton {
                objectName: "ffmpegPluginCancelButton"
                implicitHeight: Theme.controlHeight; radius: Theme.radiusSmall
                text: root.controller && root.controller.mediaInstalling ? "取消安装" : "关闭"; iconName: ""; tonal: true
                enabled: !root.cancelRequested; onClicked: root.cancel()
            }
            DialogActionButton {
                objectName: "ffmpegPluginInstallButton"
                implicitHeight: Theme.controlHeight; radius: Theme.radiusSmall
                text: root.controller && root.controller.mediaInstalling ? "安装中…"
                    : root.controller && root.controller.mediaAvailable ? "已安装"
                    : root.controller && root.controller.mediaRepairable ? "修复使用" : "安装使用"
                iconName: ""
                primaryAction: true
                enabled: root.controller && !root.controller.mediaInstalling && !root.controller.mediaAvailable
                onClicked: root.controller.installMediaRuntime()
            }
        }
    }
}
