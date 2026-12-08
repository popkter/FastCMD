pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

AppDialog {
    id: dialog
    objectName: "glassSettingsDialog"
    required property var controller
    property var draft: ({})
    property bool saveFailed: false
    readonly property var sliders: [
        {key: "tint", label: "染色浓度"},
        {key: "refraction", label: "折射强度"},
        {key: "frost", label: "弹层磨砂"},
        {key: "highlights", label: "边缘高光"},
        {key: "corner_roundness", label: "轮廓圆润度"}
    ]

    focus: true
    compactLayout: true
    width: Math.min(480, parent ? parent.width - Theme.space24 : 480)
    height: Math.min(body.implicitHeight + topPadding + bottomPadding,
        parent ? parent.height - Theme.space24 : 560)
    closePolicy: Popup.CloseOnEscape

    onAboutToShow: {
        draft = Object.assign({}, controller.glassPreferences)
        saveFailed = false
    }

    contentItem: ColumnLayout {
        id: body
        spacing: Theme.space12

        DialogHeading {
            Layout.fillWidth: true
            title: "液态玻璃参数"
            iconName: "tune"
            description: Theme.reducedTransparency ? "系统已减弱透明效果，预览使用实色。"
                : !preview.effectsAvailable ? "当前为软件渲染，预览使用简化材质。" : ""
        }

        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: dialog.parent && dialog.parent.height < 520 ? 72 : 88
            Rectangle {
                id: previewBackdrop
                anchors.fill: parent
                radius: Theme.radiusMedium
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0; color: Theme.primaryContainer }
                    GradientStop { position: 0.32; color: Theme.primary }
                    GradientStop { position: 0.51; color: Theme.surface }
                    GradientStop { position: 0.64; color: Theme.tertiary }
                    GradientStop { position: 1; color: Theme.tertiaryContainer }
                }
            }
            GlassSurface {
                id: preview
                objectName: "glassSettingsPreview"
                anchors.centerIn: parent
                width: parent.width * 0.68
                height: 56
                anchors.verticalCenterOffset: -2
                cornerRadius: 18
                variant: "prominent"
                backgroundSource: previewBackdrop
                tintColor: Theme.popupSurface
                blurRadius: 16
                contentColor: previewLabel.color
                adjustments: dialog.draft

                Text {
                    id: previewLabel
                    anchors.centerIn: parent
                    text: "材质预览"
                    color: Theme.textPrimary
                    font.pixelSize: Theme.fontBody
                    font.weight: Font.DemiBold
                }
            }
        }

        DesktopScrollView {
            id: scroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredHeight: controls.implicitHeight
            Layout.minimumHeight: Math.min(72, controls.implicitHeight)
            contentWidth: availableWidth
            contentHeight: controls.implicitHeight
            clip: true

            ColumnLayout {
                id: controls
                width: scroll.availableWidth
                spacing: Theme.space4

                Repeater {
                    model: dialog.sliders
                    delegate: RowLayout {
                        id: row
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: Theme.space12

                        Text {
                            Layout.preferredWidth: Theme.fontBody * 7
                            text: row.modelData.label
                            color: Theme.textPrimary
                            font.pixelSize: Theme.fontBody
                        }
                        AppSlider {
                            id: slider
                            objectName: "glassAdjustment_" + row.modelData.key
                            Layout.fillWidth: true
                            from: 0
                            to: 200
                            stepSize: 5
                            snapMode: Slider.SnapAlways
                            value: Theme.glassAdjustment(dialog.draft, row.modelData.key)
                            Accessible.name: row.modelData.label
                            onMoved: dialog.draft = Object.assign({}, dialog.draft, {
                                [row.modelData.key]: Math.round(value)
                            })
                        }
                        Text {
                            Layout.preferredWidth: Theme.fontBody * 3.3
                            horizontalAlignment: Text.AlignRight
                            text: Math.round(slider.value) + "%"
                            color: Theme.textSecondary
                            font.pixelSize: Theme.fontSupporting
                        }
                    }
                }
            }
        }

        Text {
            Layout.fillWidth: true
            visible: dialog.saveFailed
            text: "无法保存液态玻璃参数，请重试。"
            color: Theme.errorColor
            font.pixelSize: Theme.fontSupporting
            wrapMode: Text.Wrap
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.space8
            DialogActionButton {
                objectName: "resetGlassPreferences"
                text: "恢复默认"
                onClicked: dialog.draft = ({})
            }
            Item { Layout.fillWidth: true }
            DialogActionButton {
                objectName: "cancelGlassPreferences"
                text: "取消"
                onClicked: dialog.close()
            }
            DialogActionButton {
                objectName: "applyGlassPreferences"
                text: "应用"
                primaryAction: true
                onClicked: {
                    if (dialog.closing)
                        return
                    dialog.saveFailed = !dialog.controller.saveGlassPreferences(dialog.draft)
                    if (!dialog.saveFailed)
                        dialog.close()
                }
            }
        }
    }
}
