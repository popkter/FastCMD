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
    property var selectionController: controller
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
    activeFocusOnTab: true
    property int keyboardIndex: -1
    readonly property var devices: controller ? controller.androidDevices : []
    readonly property bool processActions: !!controller && !!deviceState.available
        && typeof controller.refreshProcesses === "function"
    readonly property int availableCount: deviceState.availableCount !== undefined
        ? deviceState.availableCount : devices.filter(isAvailable).length
    onDevicesChanged: keyboardIndex = -1
    function isAvailable(entry) {
        return entry.available !== undefined ? !!entry.available : (!entry.state || entry.state === "device")
    }
    function moveSelection(step) {
        if (deviceState.pluginMissing || !devices.length) return
        let index = keyboardIndex < 0 ? (step > 0 ? -1 : 0) : keyboardIndex
        for (let i = 0; i < devices.length; ++i) {
            index = (index + step + devices.length) % devices.length
            if (isAvailable(devices[index])) {
                keyboardIndex = index
                deviceList.positionViewAtIndex(index, ListView.Contain)
                return
            }
        }
    }
    function choose(index) {
        if (!deviceState.pluginMissing && index >= 0 && index < devices.length && isAvailable(devices[index])) {
            selectionController.selectAndroidDevice(devices[index].serial)
            deviceSelected()
        }
    }
    Keys.onUpPressed: moveSelection(-1)
    Keys.onDownPressed: moveSelection(1)
    Keys.onReturnPressed: choose(keyboardIndex)
    Keys.onEnterPressed: choose(keyboardIndex)
    Keys.onPressed: event => {
        if (event.key === Qt.Key_F5 && controller) {
            controller.refreshAndroidDevices()
            event.accepted = true
        }
    }
    spacing: Theme.space4
    RowLayout {
        Layout.fillWidth: true
        Layout.preferredHeight: 28
        Layout.leftMargin: 2
        spacing: Theme.space4
        Text {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            verticalAlignment: Text.AlignVCenter
            text: "Android 设备"
            color: _visualPalette.textPrimary
            font.pixelSize: Theme.fontSupporting
            font.weight: Font.DemiBold
        }
        Text {
            Layout.alignment: Qt.AlignVCenter
            visible: text.length > 0
            text: root.controller && root.controller.androidDeviceRefreshing ? "扫描中…" : root.availableCount > 0 ? root.availableCount + " 台" : ""
            color: _visualPalette.textSecondary
            font.pixelSize: Theme.fontSmall
        }
        PrimaryButton {
            objectName: "devicePopupRefresh"
            text: "刷新设备"
            iconName: "refresh"
            compact: true
            showHoverTips: root.showHoverTips
            Layout.preferredWidth: 26
            Layout.preferredHeight: 26
            Layout.minimumHeight: 26
            Layout.maximumHeight: 26
            Layout.alignment: Qt.AlignVCenter
            glyphSize: 16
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
        Layout.topMargin: 2
        Layout.bottomMargin: 4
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
    ColumnLayout {
        Layout.fillWidth: true
        Layout.margins: 6
        Layout.topMargin: 10
        Layout.bottomMargin: 10
        visible: !!root.deviceState.pluginMissing || deviceList.count === 0
        spacing: 6
        Rectangle {
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredWidth: 32
            Layout.preferredHeight: 32
            radius: 16
            color: _visualPalette.surfaceContainerHigh
            MaterialIcon {
                anchors.centerIn: parent
                icon: root.deviceState.pluginMissing ? "error_outline" : "smartphone"
                iconSize: 18
                color: root.deviceState.pluginMissing ? _visualPalette.consoleWarning : _visualPalette.textSecondary
            }
        }
        Text {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            objectName: "devicePickerEmptyTitle"
            text: root.deviceState.pluginMissing ? "未安装 Android 插件"
                : root.controller && root.controller.androidDeviceRefreshing ? "正在查找设备…" : "未连接设备"
            color: _visualPalette.textPrimary
            font.pixelSize: Theme.fontSupporting
        }
        Text {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            text: root.deviceState.pluginMissing ? "安装后可使用 ADB 设备功能" : "检查 USB 连接与调试授权"
            color: _visualPalette.textSecondary
            font.pixelSize: Theme.fontSmall
        }
        PrimaryButton {
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredHeight: 26
            Layout.minimumHeight: 26
            Layout.maximumHeight: 26
            text: root.deviceState.pluginMissing ? "前往安装" : "重新扫描"
            iconName: ""
            showHoverTips: false
            tonal: true
            border.width: 0
            labelFontSize: Theme.fontCaption
            enabled: !!root.controller && (root.deviceState.pluginMissing || !root.controller.androidDeviceRefreshing)
            onClicked: {
                if (root.deviceState.pluginMissing) {
                    root.controller.managePlugins()
                    root.deviceSelected()
                } else root.controller.refreshAndroidDevices()
            }
        }
    }
    ListView {
        id: deviceList
        objectName: "androidDeviceChoicesList"
        Layout.fillWidth: true
        visible: !root.deviceState.pluginMissing && count > 0
        Layout.preferredHeight: visible ? Math.min(contentHeight, root.maximumListHeight) : 0
        spacing: 4
        clip: true
        model: root.devices
        ScrollBar.vertical: ScrollBar {}
        delegate: Rectangle {
            id: deviceRow
            required property var modelData
            required property int index
            readonly property bool isAvailable: root.isAvailable(modelData)
            readonly property bool selected: isAvailable && modelData.serial === root.selectedSerial
            readonly property bool highlighted: isAvailable && (rowMouse.containsMouse || root.keyboardIndex === index)
            readonly property string deviceName: modelData.model ? modelData.model.replace(/_/g, " ") : (modelData.name || modelData.serial)
            objectName: "deviceRow_" + modelData.serial
            width: deviceList.width
            height: isAvailable ? 46 : Math.max(50, rowBody.implicitHeight + 12)
            radius: Theme.radiusSmall
            color: _visualPalette.glassMode ? "transparent" : selected ? _visualPalette.popupSelected
                : highlighted ? _visualPalette.popupHover : "transparent"
            GlassListHighlight {
                anchors.fill: parent
                cornerRadius: parent.radius
                selected: deviceRow.selected
                hovered: deviceRow.highlighted
                pressed: deviceRow.isAvailable && rowMouse.pressed
            }
            RowLayout {
                id: rowBody
                anchors.fill: parent
                anchors.margins: 6
                spacing: 6
                MaterialIcon {
                    icon: deviceRow.isAvailable ? "smartphone" : "error_outline"
                    iconSize: 16
                    color: !deviceRow.isAvailable ? _visualPalette.consoleWarning : deviceRow.selected ? _visualPalette.primary : _visualPalette.success
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 2
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 4
                        Text {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: deviceRow.deviceName
                            elide: deviceRow.isAvailable ? Text.ElideRight : Text.ElideMiddle
                            color: deviceRow.selected ? _visualPalette.primary : _visualPalette.textPrimary
                            font.pixelSize: Theme.fontSupporting
                            font.weight: deviceRow.selected ? Font.DemiBold : Font.Normal
                        }
                        Rectangle {
                            visible: !deviceRow.isAvailable
                            implicitWidth: statusLabel.implicitWidth + 8
                            implicitHeight: statusLabel.implicitHeight + 4
                            radius: height / 2
                            color: Qt.alpha(_visualPalette.consoleWarning, 0.15)
                            Text {
                                id: statusLabel
                                anchors.centerIn: parent
                                text: deviceRow.modelData.statusText || "不可用"
                                color: _visualPalette.consoleWarning
                                font.pixelSize: Theme.fontMicro
                            }
                        }
                    }
                    Text {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        visible: !deviceRow.isAvailable || deviceRow.deviceName !== deviceRow.modelData.serial
                        text: deviceRow.isAvailable ? deviceRow.modelData.serial : (deviceRow.modelData.statusHint || "当前状态不可用")
                        elide: deviceRow.isAvailable ? Text.ElideMiddle : Text.ElideRight
                        color: _visualPalette.textSecondary
                        font.pixelSize: Theme.fontSmall
                    }
                }
                MaterialIcon {
                    visible: deviceRow.selected
                    icon: "check"; iconSize: 16; color: _visualPalette.primary
                }
            }
            MouseArea {
                id: rowMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: deviceRow.isAvailable ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: root.choose(deviceRow.index)
            }
        }
    }
    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: 1
        Layout.topMargin: 4
        Layout.bottomMargin: 2
        visible: root.processActions
        color: _visualPalette.outlineVariant
    }
    RowLayout {
        Layout.fillWidth: true
        visible: root.processActions
        PrimaryButton {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredHeight: 28
            text: root.showProcesses ? "刷新进程" : "查看设备进程"
            iconName: "refresh"
            glyphSize: 16
            labelFontSize: Theme.fontCaption
            showHoverTips: false
            tonal: true
            border.width: 0
            enabled: !root.processListActive || !root.controller.processRefreshing
            onClicked: {
                root.showProcesses = true
                root.controller.refreshProcesses(root.selectedSerial)
            }
        }
        PrimaryButton {
            visible: root.showProcesses
            Layout.preferredWidth: 44
            Layout.preferredHeight: 28
            text: "收起"
            iconName: ""
            labelFontSize: Theme.fontCaption
            showHoverTips: false
            tonal: true
            border.width: 0
            onClicked: root.showProcesses = false
        }
    }
    Rectangle {
        Layout.fillWidth: true
        visible: root.processListActive
        implicitHeight: processContent.implicitHeight + 12
        radius: Theme.radiusSmall
        color: _visualPalette.glassMode ? "transparent" : _visualPalette.surfaceContainer
        ColumnLayout {
            id: processContent
            anchors.fill: parent
            anchors.margins: 6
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
                Layout.preferredHeight: visible ? Math.min(count * 28, 132) : 0
                visible: root.processListActive && count > 0
                clip: true
                model: root.processListActive ? root.controller.processes : []
                ScrollBar.vertical: ScrollBar {}
                delegate: Rectangle {
                    required property var modelData
                    width: processList.width
                    height: 28
                    radius: Theme.radiusTiny
                    color: processHover.hovered ? _visualPalette.popupHover : "transparent"
                    HoverHandler { id: processHover }
                    Text {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        verticalAlignment: Text.AlignVCenter
                        text: modelData.label
                        elide: Text.ElideRight
                        color: _visualPalette.textPrimary
                        font.pixelSize: Theme.fontSmall
                    }
                }
            }
        }
    }
}
