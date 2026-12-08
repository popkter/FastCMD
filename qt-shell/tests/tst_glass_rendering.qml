import QtQuick
import QtQuick.Window
import QtTest
import "../qml/theme"
import "../qml/components"

Item {
    id: harness
    width: 200
    height: 140

    QtObject {
        id: preferences
        property bool reducedMotion: false
        property bool reducedTransparency: false
    }

    Component {
        id: sceneComponent
        Item {
            width: 180
            height: 124
            property alias backdrop: backdrop
            property alias lens: lens
            property alias stripe: stripe
            property alias holder: holder

            Rectangle {
                id: backdrop
                anchors.fill: parent
                color: "black"
                Rectangle {
                    id: stripe
                    x: 51
                    width: 40
                    height: parent.height
                    color: "white"
                }
            }

            Item {
                id: holder
                x: 40; y: 22
                GlassSurface {
                    id: lens
                    width: 100; height: 76
                    backgroundSource: backdrop
                    tintColor: "#ff5400"
                    tintStrength: 0
                    cornerPower: 4
                    cornerRadius: 22
                    strokeColor: Qt.rgba(0, 0, 0, 0.001)
                    specularIntensity: 0
                }
            }
        }
    }

    Component {
        id: sharedWindow
        Window {
            width: 180
            height: 124
            readonly property Item glassBackgroundSource: backdrop
            readonly property Item glassBackgroundTexture: texture
            property alias lens: lens

            Rectangle {
                id: backdrop
                anchors.fill: parent
                color: "black"
                Rectangle {
                    x: 51
                    width: 40
                    height: parent.height
                    color: "white"
                }
            }
            ShaderEffectSource {
                id: texture
                sourceItem: backdrop
                visible: false
            }
            GlassSurface {
                id: lens
                x: 40; y: 22
                width: 100; height: 76
                tintStrength: 0
                specularIntensity: 0
            }
        }
    }

    Component {
        id: wallpaperScene
        DesktopBackground {
            hostWindow: Window.window
            drawWallpaper: true
            width: 180
            height: 124
        }
    }

    TestCase {
        name: "GlassRendering"
        when: windowShown
        property var originalPreferences
        property string glassThemeJson

        function initTestCase() {
            const xhr = new XMLHttpRequest()
            xhr.open("GET", Qt.resolvedUrl("../qml/theme/configs/glass.json"), false)
            xhr.send()
            glassThemeJson = xhr.responseText
            originalPreferences = Theme.motionPreferences
            Theme.motionPreferences = preferences
            verify(ThemeConfig.applyThemeJson("glass", false, glassThemeJson))
        }

        function init() {
            failOnWarning(/.*/)
            preferences.reducedTransparency = false
        }

        function cleanupTestCase() {
            Theme.motionPreferences = originalPreferences
            ThemeConfig.resetToDefault(false)
        }

        function pixel(item, x, y) {
            const image = grabImage(item)
            return image.pixel(Math.round(x * image.width / item.width), Math.round(y * image.height / item.height))
        }

        function contrast(lens, foreground, background) {
            const a = lens.luminance(foreground)
            const b = lens.luminance(background)
            return (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05)
        }

        function test_superellipseContour() {
            const scene = createTemporaryObject(sceneComponent, harness)
            verify(scene)
            if (!scene.lens.effectsAvailable)
                skip("Requires the Qt Quick graphics backend")
            scene.lens.backgroundSource = null
            scene.lens.tintStrength = 1
            tryVerify(() => pixel(scene, 45, 27).r > 0.9, 1000, "Superellipse corner")
            scene.lens.cornerPower = 2
            tryVerify(() => pixel(scene, 45, 27).r < 0.2, 1000, "Circular corner")
        }

        function test_refractionTracksMovedControl() {
            const scene = createTemporaryObject(sceneComponent, harness)
            verify(scene)
            if (!scene.lens.effectsAvailable)
                skip("Requires the Qt Quick graphics backend")
            // The stripe starts outside the unrefracted sample. The lens bends
            // it toward the left edge, then follows the parent when it moves.
            verify(pixel(scene, 43, 62).r > 0.8, "Refracted stripe")
            scene.holder.x = 24
            verify(pixel(scene, 27, 62).r < 0.15, "Moved lens")
            verify(pixel(scene, 65, 62).r > 0.85, "Undistorted center")
            scene.holder.x = 40
            scene.lens.blurRadius = 24
            tryVerify(() => {
                const frosted = pixel(scene, 53, 62).r
                return frosted > 0.1 && frosted < 0.92
            }, 1000, "Frosted backdrop")
        }

        function test_refractionUsesSharedWindowTexture() {
            const window = createTemporaryObject(sharedWindow, harness)
            verify(window)
            window.show()
            verify(waitForRendering(window.lens))
            if (!window.lens.effectsAvailable)
                skip("Requires the Qt Quick graphics backend")
            compare(window.lens.sharedBackdrop, window.glassBackgroundTexture)
            verify(pixel(window.contentItem, 43, 62).r > 0.8, "Shared refracted stripe")
        }

        function test_wallpaperFollowsGlassAndSystemPreferences() {
            const scene = createTemporaryObject(wallpaperScene, harness)
            verify(scene)
            const wallpaper = findChild(scene, "glassWallpaper")
            verify(wallpaper)
            compare(scene.glassTexture.live, false)
            tryCompare(wallpaper, "status", Image.Ready)
            verify(wallpaper.source.toString().endsWith("/glass-light.jpg"))
            const light = pixel(harness, 20, 20)
            verify(light.r > 0.65 && light.b > 0.65)
            try {
                verify(ThemeConfig.applyThemeJson("glass", true, glassThemeJson))
                tryCompare(wallpaper, "status", Image.Ready)
                verify(wallpaper.source.toString().endsWith("/glass-dark.jpg"))
                const dark = pixel(harness, 20, 20)
                verify(dark.r < 0.3 && dark.b < 0.4)

                preferences.reducedTransparency = true
                compare(wallpaper.source.toString(), "")
                verify(!wallpaper.visible)
                compare(scene.glassTexture.sourceItem, null)

                preferences.reducedTransparency = false
                ThemeConfig.resetToDefault(false)
                compare(wallpaper.source.toString(), "")
                verify(!wallpaper.visible)
            } finally {
                preferences.reducedTransparency = false
                verify(ThemeConfig.applyThemeJson("glass", false, glassThemeJson))
            }
        }

        function test_adjustmentsReachTheMaterial() {
            const scene = createTemporaryObject(sceneComponent, harness)
            verify(scene)
            scene.lens.cornerPower = -1
            scene.lens.specularIntensity = 0.4
            scene.lens.adjustments = {refraction: 0, tint: 0, frost: 200, highlights: 200, corner_roundness: 200}
            compare(scene.lens.opticalPower, 2)
            compare(scene.lens.specular, 0.8)
            compare(scene.lens.opticalRefraction, 0)
            if (scene.lens.effectsAvailable)
                tryVerify(() => pixel(scene, 43, 62).r < 0.15, 1000, "Refraction disabled")
            scene.lens.blurRadius = 36
            compare(scene.lens.effectiveBlurRadius, 64)

            scene.lens.contentColor = "#d3dbed"
            scene.lens.adjustments = {refraction: 200, tint: 0, frost: 0, highlights: 0, corner_roundness: 0}
            compare(scene.lens.opticalPower, 6)
            compare(scene.lens.opticalRefraction, 24)
            compare(scene.lens.effectiveBlurRadius, 0)
            compare(scene.lens.specular, 0)
            const background = pixel(scene, 78, 60)
            verify(contrast(scene.lens, scene.lens.contentColor, background) >= 4.5)
        }

        function test_readableOverBrightAndDarkContent() {
            const scene = createTemporaryObject(sceneComponent, harness)
            verify(scene)
            scene.lens.contentColor = "#d3dbed"
            const darkened = pixel(scene, 78, 60)
            verify(contrast(scene.lens, scene.lens.contentColor, darkened) >= 4.5)
            scene.lens.contentColor = "#34465c"
            const lightened = pixel(scene, 115, 60)
            verify(contrast(scene.lens, scene.lens.contentColor, lightened) >= 4.5)

            preferences.reducedTransparency = true
            compare(scene.lens.sampleSource, null)
            tryVerify(() => {
                const solid = pixel(scene, 78, 60)
                return solid.a === 1 && contrast(scene.lens, scene.lens.contentColor, solid) >= 4.5
            }, 1000, "Reduced transparency")
        }
    }
}
