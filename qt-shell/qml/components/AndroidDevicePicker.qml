import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

// Shared choices for the regular popup and the Decade card's inline section.
ColumnLayout {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root
    required property var controller
    required property var deviceState
    property bool explicitTarget: false
    property bool showHoverTips: false
    property real maximumListHeight: 208
    property bool showProcesses: false
    readonly property string selectedSerial: deviceState.serial || ""
    readonly property bool processListActive: showProcesses && deviceState.available
        && controller && controller.processSerial === selectedSerial
    onSelectedSerialChanged: showProcesses = false
    signal deviceSelected()
    spacing: Theme.space4
    RowLayout {
        Layout.fillWidth: true
        Layout.leftMargin: Theme.space4
        spacing: Theme.space8
        Text {
            Layout.fillWidth: true
            text: "Android 设备"
            color: _visualPalette.textPrimary
            font.pixelSize: Theme.fontSupporting
            font.weight: Font.DemiBold
        }
        PrimaryButton {
            objectName: "devicePopupRefresh"
            text: "刷新设备"
            iconName: "refresh"
            compact: true
            showHoverTips: root.showHoverTips
            Layout.preferredWidth: 28
            Layout.preferredHeight: 28
            glyphSize: 18
            radius: Theme.radiusTiny
            color: hovered ? _visualPalette.surfaceContainerHigh : "transparent"
            foregroundColor: _visualPalette.textSecondary
            border.width: 0
            enabled: root.controller && !root.controller.androidDeviceRefreshing
            iconSpinning: root.controller && root.controller.androidDeviceRefreshing
            Accessible.role: Accessible.Button
            Accessible.name: text
            Accessible.onPressAction: if (enabled) clicked()
            onClicked: root.controller.refreshAndroidDevices()
        }
    }
    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: 1
        color: _visualPalette.outlineVariant
    }
    Text {
        Layout.fillWidth: true
        visible: root.explicitTarget
        text: "脚本已指定目标，界面选择仅作用于未指定目标的调用。"
        color: _visualPalette.textSecondary
        font.pixelSize: Theme.fontSmall
        wrapMode: Text.WordWrap
    }
    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: 64
        visible: deviceList.count === 0
        radius: Theme.radiusSmall
        color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainer
        GlassSurface { anchors.fill: parent; cornerRadius: parent.radius; tintColor: _visualPalette.surfaceContainer; z: -0.5 }
        RowLayout {
            anchors.fill: parent
            anchors.margins: Theme.space12
            spacing: Theme.space12
            MaterialIcon {
                icon: "smartphone"
                iconSize: 24
                color: _visualPalette.textSecondary
            }
            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: Theme.space4
                Text {
                    Layout.fillWidth: true
                    text: root.controller && root.controller.androidDeviceRefreshing
                        ? "正在查找设备…" : "未连接设备"
                    color: _visualPalette.textPrimary
                    font.pixelSize: Theme.fontSupporting
                    elide: Text.ElideRight
                }
                Text {
                    Layout.fillWidth: true
                    text: "检查连接与 USB 调试授权"
                    color: _visualPalette.textSecondary
                    font.pixelSize: Theme.fontSmall
                    wrapMode: Text.WordWrap
                }
            }
        }
    }
    ListView {
        id: deviceList
        objectName: "androidDeviceChoicesList"
        Layout.fillWidth: true
        Layout.preferredHeight: Math.min(count * 52, root.maximumListHeight)
        clip: true
        model: root.controller ? root.controller.androidDevices : []
        ScrollBar.vertical: ScrollBar { }
        delegate: Rectangle {
            id: deviceRow
            required property var modelData
            objectName: "deviceRow_" + modelData.serial
            width: deviceList.width
            height: 52
            radius: Theme.radiusSmall
            color: modelData.serial === root.deviceState.serial
                ? _visualPalette.primaryContainer
                : rowMouse.containsMouse ? _visualPalette.surfaceContainerHigh : "transparent"
            RowLayout {
                anchors.fill: parent
                anchors.margins: Theme.space8
                spacing: Theme.space8
                MaterialIcon {
                    icon: "smartphone"
                    iconSize: 18
                    color: deviceRow.modelData.serial === root.deviceState.serial
                        ? _visualPalette.primary : _visualPalette.textSecondary
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 2
                    Text {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: deviceRow.modelData.model
                            ? deviceRow.modelData.model.replace(/_/g, " ")
                            : deviceRow.modelData.serial
                        elide: Text.ElideRight
                        color: deviceRow.modelData.serial === root.deviceState.serial
                            ? _visualPalette.primary : _visualPalette.textPrimary
                        font.pixelSize: Theme.fontSupporting
                    }
                    Text {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        visible: !!deviceRow.modelData.model
                        text: deviceRow.modelData.serial
                        elide: Text.ElideMiddle
                        color: _visualPalette.textSecondary
                        font.pixelSize: Theme.fontSmall
                    }
                }
                MaterialIcon {
                    visible: modelData.serial === root.deviceState.serial
                    icon: "check"; iconSize: 18; color: _visualPalette.primary
                }
            }
            MouseArea {
                id: rowMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    root.controller.selectAndroidDevice(modelData.serial)
                    root.deviceSelected()
                }
            }
        }
    }
    RowLayout {
        Layout.fillWidth: true
        visible: !!root.controller && !!root.deviceState.available
            && typeof root.controller.refreshProcesses === "function"
        PrimaryButton {
            Layout.fillWidth: true
            text: root.showProcesses ? "刷新进程" : "查看设备进程"
            iconName: "refresh"
            showHoverTips: false
            tonal: true
            enabled: !root.processListActive || !root.controller.processRefreshing
            onClicked: {
                root.showProcesses = true
                root.controller.refreshProcesses(root.selectedSerial)
            }
        }
        PrimaryButton {
            visible: root.showProcesses
            text: "收起"
            iconName: "expand_less"
            compact: true
            showHoverTips: false
            tonal: true
            onClicked: root.showProcesses = false
        }
    }
    Text {
        Layout.fillWidth: true
        visible: root.processListActive && (root.controller.processRefreshing
            || root.controller.processError.length > 0 || root.controller.processes.length === 0)
        text: !visible ? "" : root.controller.processRefreshing ? "正在读取进程…"
            : root.controller.processError || "没有进程记录"
        color: _visualPalette.textSecondary
        font.pixelSize: Theme.fontSmall
        wrapMode: Text.WordWrap
    }
    ListView {
        id: processList
        Layout.fillWidth: true
        Layout.preferredHeight: visible ? Math.min(count * 36, 144) : 0
        visible: root.processListActive && count > 0
        clip: true
        model: root.processListActive ? root.controller.processes : []
        ScrollBar.vertical: ScrollBar {}
        delegate: Text {
            required property var modelData
            width: processList.width
            height: 36
            verticalAlignment: Text.AlignVCenter
            text: modelData.label
            elide: Text.ElideRight
            color: _visualPalette.textPrimary
            font.pixelSize: Theme.fontSmall
        }
    }

}
