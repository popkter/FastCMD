import QtQuick
import QtQuick.Controls
import "../theme"

ScrollBar {
    id: bar
    readonly property var colors: Theme.paletteFor(bar)

    contentItem: Rectangle {
        implicitWidth: bar.interactive ? 6 : 2
        implicitHeight: implicitWidth
        radius: Math.min(width, height) / 2
        color: bar.colors.glassMode ? "transparent"
            : Qt.styleHints.accessibility.contrastPreference === Qt.HighContrast ? bar.palette.text
            : bar.pressed ? bar.palette.dark : bar.palette.mid
        opacity: 0

        GlassSurface {
            anchors.fill: parent
            cornerRadius: parent.radius
            tintColor: bar.pressed ? bar.colors.primary : bar.colors.textSecondary
            variant: "tinted"
            opacityFloor: 0.9
            overlay: true
            pressed: bar.pressed
        }

        states: State {
            name: "active"
            when: bar.policy === ScrollBar.AlwaysOn || (bar.active && bar.size < 1)
            PropertyChanges { bar.contentItem.opacity: bar.colors.glassMode ? 0.85 : 0.75 }
        }
        transitions: Transition {
            from: "active"
            enabled: !Theme.reducedMotion
            SequentialAnimation {
                PauseAnimation { duration: 450 }
                NumberAnimation { target: bar.contentItem; property: "opacity"; to: 0; duration: 200 }
            }
        }
    }
}
