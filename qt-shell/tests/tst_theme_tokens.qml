import QtQuick
import QtQuick.Controls
import QtTest
import "../qml/theme"
import "../qml/components" as Components
import "../qml/components/glass/LiquidGlass/material.js" as Material

Item {
    id: harness
    width: 240; height: 160

    TestCase {
        name: "ThemeTokens"
        when: windowShown

        function cleanup() {
            ThemeConfig.resetToDefault(false)
            LauncherStyle.style = "default"
        }

        function loadPresetText(id, directory = "../qml/theme/configs/") {
            const xhr = new XMLHttpRequest()
            xhr.open("GET", Qt.resolvedUrl(directory + id + ".json"), false)
            xhr.send()
            verify(xhr.status === 200 || xhr.status === 0, id)
            verify(xhr.responseText.length > 0, id)
            return xhr.responseText
        }

        function loadPreset(id, directory = "../qml/theme/configs/") {
            return JSON.parse(loadPresetText(id, directory))
        }

        function test_presetNamesAndConfigCopies() {
            const expected = {material3: "Material", mario: "热烈", winxp: "经典", glass: "Glass"}
            compare(ThemeConfig.defaultConfig.name, expected.material3)
            for (const id of Object.keys(expected)) {
                const text = loadPresetText(id)
                compare(text, loadPresetText(id, "../../resources/themes/"), id)
                compare(JSON.parse(text).name, expected[id], id)
            }
        }

        function test_liquidGlassTokens() {
            const text = loadPresetText("glass")
            compare(text, loadPresetText("glass", "../../resources/themes/"))
            const config = JSON.parse(text)
            const material = config.material
            for (const prefix of ["control", "tinted", "clear", "well", "surface", "prominent",
                                  "hoverTip", "hoverTipTinted", "hoverTipFallback"]) {
                for (const mode of ["Light", "Dark"]) {
                    const key = prefix + mode + "Opacity"
                    verify(typeof material[key] === "number" && material[key] > 0 && material[key] < 1, key)
                }
            }
            for (const key of ["specularLight", "specularDark", "hiChroma"])
                verify(typeof material[key] === "number" && material[key] >= 0 && material[key] <= 1, key)
            compare(material.cornerPower, 4)
            compare(material.popupBlurRadius, 36)
            compare(material.pageTooltipOpacity, 0.88)
            compare(material.tooltipOpacity, 0.97)
            compare(material.hoverTipLightOpacity, 0.54)
            compare(material.hoverTipDarkOpacity, 0.60)
            compare(material.hoverTipTintedLightOpacity, 0.68)
            compare(material.hoverTipTintedDarkOpacity, 0.72)
            compare(material.hoverTipFallbackLightOpacity, 0.84)
            compare(material.hoverTipFallbackDarkOpacity, 0.88)
            compare(material.hoverTipBlurRadius, 16)
            compare(material.dialogBlurRadius, 48)
            compare(material.pagePopupOpacity, 0.62)
            compare(material.darkPagePopupOpacity, 0.72)
            compare(material.lightDialogPopupOpacity, 0.72)
            compare(material.darkDialogPopupOpacity, 0.78)
        }

        function test_liquidGlassUniforms() {
            const defaults = Material.uniforms({}, 100, 40, 1)
            compare(defaults.uCornerPower[0], 2)
            compare(defaults.uSpecular[0], 0.25)
            compare(defaults.uHeldLens[0], 0)
            compare(defaults.uRefractDepth, [14])
            compare(defaults.uAberration, [0.07])
            for (const variant of ["prominent", "regular", "clear", "tinted"]) {
                const optical = Material.uniforms({ variant, blurRadius: -1 }, 100, 40, 1)
                const frosted = Material.uniforms({ variant, blurRadius: 24 }, 100, 40, 1)
                verify(optical.uRefractDepth[0] > defaults.uRefractDepth[0], variant)
                verify(optical.uAberration[0] > defaults.uAberration[0], variant)
                compare(frosted.uRefractDepth, defaults.uRefractDepth, variant)
                compare(frosted.uAberration, defaults.uAberration, variant)
            }
            const lens = Material.uniforms({
                variant: "clear", cornerPower: 4, hiChroma: 0.45, fresnel: 0.3,
                specular: 0.6, innerShadow: 0.12, outerContour: [0.2, 0.4],
                heldLens: 1, heldMagnification: 0.15, heldGlow: 1.3
            }, 100, 40, 1)
            compare(lens.uCornerPower, [4])
            compare(lens.uHiChroma, [0.45])
            compare(lens.uFresnel, [0.3])
            compare(lens.uSpecular, [0.6])
            compare(lens.uInnerShadow, [0.12])
            compare(lens.uOuterContour, [0.2, 0.4])
            compare(lens.uProfile, [2])
            compare(lens.uHeldLens, [1])
            compare(lens.uHeldMagnification, [0.15])
            compare(lens.uHeldGlow, [1.3])
        }

        Item {
            id: glassHost
            parent: harness
            width: 240; height: 160
            Rectangle {
                id: glassBackdrop
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0; color: "#75b5ef" }
                    GradientStop { position: 1; color: "#e7dab9" }
                }
            }
        }

        Component {
            id: glassComponent
            Components.GlassSurface { width: 80; height: 32 }
        }

        Component {
            id: hoverTipComponent
            Item {
                x: 16; y: 16; width: 80; height: 32
                Components.HoverTips {
                    objectName: "tooltip"
                    text: "Full label"
                }
            }
        }

        function test_hoverTipVisualStyle() {
            const host = createTemporaryObject(hoverTipComponent, harness)
            verify(host)
            const tip = findChild(host, "tooltip")
            verify(tip)
            tip.hovered = true
            tryCompare(tip, "opened", true, 3000)
            const bubble = findChild(tip.hostLayer, "hoverTipReveal")
            const label = findChild(bubble, "hoverTipLabel")
            const glass = findChild(bubble, "hoverTipGlassSurface")
            verify(bubble && label && glass)
            for (const style of ["material3", "glass", "mario", "winxp"]) {
                for (const dark of [false, true]) {
                    verify(ThemeConfig.applyTheme(style, dark, loadPreset(style)))
                    compare(bubble.color, Theme.glassMode ? Qt.rgba(0, 0, 0, 0) : Theme.navigationHover)
                    compare(bubble.radius, Theme.radiusSmall)
                    compare(bubble.border.width, 0)
                    compare(bubble.clip, false)
                    compare(label.clip, true)
                    compare(label.color, Theme.textPrimary)
                    compare(label.font.pixelSize, Theme.fontCaption)
                    compare(label.font.weight, Font.Medium)
                    compare(tip.resolvedDirection, "right")
                    compare(label.x, tip.controlBounds.width)
                    compare(bubble.width - label.x - label.width, Theme.space12)
                    compare(bubble.height, tip.controlBounds.height)
                    compare(bubble.y, tip.controlBounds.y)
                    compare(label.height, tip.controlBounds.height)
                    compare(glass.visible, Theme.glassMode)
                    if (Theme.glassMode) {
                        const expectedOpacity = dark ? Theme.glassMaterial.hoverTipFallbackDarkOpacity
                            : Theme.glassMaterial.hoverTipFallbackLightOpacity
                        compare(glass.variant, "prominent")
                        compare(glass.cornerPower, 2)
                        compare(glass.specularIntensity, dark ? 0.45 : 0.48)
                        compare(glass.tintColor, Theme.popupSurface)
                        compare(glass.backgroundSource, null)
                        compare(glass.blurRadius, -1)
                        compare(glass.opacityFloor, expectedOpacity)
                        compare(glass.effectiveTintOpacity, expectedOpacity)
                        verify(glass.effectiveTintOpacity >= 0.84 && glass.effectiveTintOpacity < 0.95)
                        compare(glass.elevated, true)
                    }
                }
            }
            tip.dismiss()
            compare(bubble.visible, false)
            compare(glass.visible, false)
        }

        Component {
            id: tooltipWindowComponent
            ApplicationWindow {
                width: 480; height: 320
                visible: true
                property Item popupBackgroundSource: pageBackdrop
                property alias page: pageBackdrop
                property alias dialog: dialogPopup

                Rectangle {
                    id: pageBackdrop
                    anchors.fill: parent
                    color: Theme.surface
                    Text { x: 100; y: 20; text: "Page text behind the tooltip" }
                }
                Popup {
                    id: dialogPopup
                    x: 120; y: 120; width: 300; height: 160
                    parent: Overlay.overlay
                    modal: true
                    dim: true
                }
            }
        }

        function openHoverTip(tip) {
            const foreground = findChild(tip, "hoverTipControlContent")
            verify(foreground)
            tip.hovered = true
            tryCompare(tip, "opened", true, 3000)
            const bubble = foreground.parent
            compare(bubble.objectName, "hoverTipReveal")
            compare(bubble.parent, tip.hostLayer)
            verify(bubble.visible)
            return bubble
        }

        function test_hoverTipOpticalBackdrop() {
            failOnWarning(/.*/)
            for (const dark of [false, true]) {
                verify(ThemeConfig.applyTheme("glass", dark, loadPreset("glass")))
                const window = createTemporaryObject(tooltipWindowComponent, harness)
                verify(window)
                const host = createTemporaryObject(hoverTipComponent, window.page)
                verify(host)
                const tip = findChild(host, "tooltip")
                const bubble = openHoverTip(tip)
                const glass = findChild(bubble, "hoverTipGlassSurface")
                verify(glass)
                const expectedOpacity = dark ? Theme.glassMaterial.hoverTipDarkOpacity
                    : Theme.glassMaterial.hoverTipLightOpacity
                const fallbackOpacity = dark ? Theme.glassMaterial.hoverTipFallbackDarkOpacity
                    : Theme.glassMaterial.hoverTipFallbackLightOpacity
                compare(glass.cornerPower, 2)
                compare(glass.safeBackgroundSource, window.page)
                compare(glass.blurRadius, Theme.glassMaterial.hoverTipBlurRadius)
                compare(glass.blurRadius, 16)
                compare(glass.opacityFloor, expectedOpacity)
                compare(glass.effectiveTintOpacity, expectedOpacity)
                verify(glass.effectiveTintOpacity >= 0.54 && glass.effectiveTintOpacity < 0.75)
                compare(glass.backgroundBaseColor, dark ? Theme.surface
                        : Theme.glassMaterial.lightPageBackdropColor.toLowerCase())
                wait(40) // Exercise the Gaussian pre-blur on GPU runners.

                // A source containing the overlay would recursively sample the tooltip.
                window.popupBackgroundSource = tip.hostLayer.parent
                compare(glass.backgroundSource, null)
                compare(glass.blurRadius, -1)
                compare(glass.opacityFloor, fallbackOpacity)
                compare(glass.effectiveTintOpacity, fallbackOpacity)
                window.popupBackgroundSource = window.page
                tip.dismiss()

                window.dialog.open()
                tryCompare(window.dialog, "opened", true)
                const dialogHost = createTemporaryObject(hoverTipComponent, window.dialog.contentItem)
                verify(dialogHost)
                const dialogTip = findChild(dialogHost, "tooltip")
                const dialogBubble = openHoverTip(dialogTip)
                const dialogGlass = findChild(dialogBubble, "hoverTipGlassSurface")
                verify(dialogGlass)
                compare(dialogTip.pageBackgroundSource, window.page)
                compare(dialogGlass.cornerPower, 2)
                compare(dialogGlass.backgroundSource, null)
                compare(dialogGlass.blurRadius, -1)
                compare(dialogGlass.opacityFloor, fallbackOpacity)
                compare(dialogGlass.effectiveTintOpacity, fallbackOpacity)
                verify(dialogGlass.effectiveTintOpacity >= 0.84 && dialogGlass.effectiveTintOpacity < 0.95)
                dialogTip.dismiss()
                window.dialog.close()
                window.close()
            }
        }

        function test_hoverTipCustomTint() {
            for (const dark of [false, true]) {
                verify(ThemeConfig.applyTheme("glass", dark, loadPreset("glass")))
                const window = createTemporaryObject(tooltipWindowComponent, harness)
                verify(window)
                for (const optical of [false, true]) {
                    const host = createTemporaryObject(hoverTipComponent,
                        optical ? window.page : window.contentItem)
                    verify(host)
                    const tip = findChild(host, "tooltip")
                    compare(tip.hasCustomPillColor, false)
                    tip.pillColor = Theme.captionCloseHover
                    const bubble = openHoverTip(tip)
                    const glass = findChild(bubble, "hoverTipGlassSurface")
                    verify(glass)
                    const expectedOpacity = optical
                        ? (dark ? Theme.glassMaterial.hoverTipTintedDarkOpacity
                            : Theme.glassMaterial.hoverTipTintedLightOpacity)
                        : (dark ? Theme.glassMaterial.hoverTipFallbackDarkOpacity
                            : Theme.glassMaterial.hoverTipFallbackLightOpacity)
                    compare(tip.hasOpticalBackdrop, optical)
                    compare(tip.hasCustomPillColor, true)
                    compare(glass.cornerPower, 2)
                    compare(glass.safeBackgroundSource, optical ? window.page : null)
                    compare(glass.blurRadius, optical ? 16 : -1)
                    compare(glass.tintColor, Theme.captionCloseHover)
                    compare(glass.opacityFloor, expectedOpacity)
                    compare(glass.effectiveTintOpacity, expectedOpacity)
                    verify(glass.effectiveTintOpacity >= (optical ? 0.68 : 0.84)
                        && glass.effectiveTintOpacity < (optical ? 0.75 : 0.95))
                    // A translucent custom color must not weaken the readable surface.
                    tip.pillColor = Qt.alpha(Theme.captionCloseHover, 0.2)
                    compare(tip.hasCustomPillColor, true)
                    compare(glass.tintColor, tip.pillColor)
                    compare(glass.opacityFloor, expectedOpacity)
                    compare(glass.effectiveTintOpacity, expectedOpacity)
                    tip.dismiss()
                    host.visible = false
                }
                window.close()
            }
        }

        Component {
            id: navItemComponent
            Components.NavItem {
                x: 16; y: 16
                width: Theme.navigationItemHeight; height: Theme.navigationItemHeight
                compact: true
                label: "终端"
                shortcutText: "Alt+T"
                shortcutBadgeText: "T"
                iconName: "terminal"
            }
        }

        function test_compactNavItemHoverTip() {
            failOnWarning(/.*/)
            for (const dark of [false, true]) {
                verify(ThemeConfig.applyTheme("glass", dark, loadPreset("glass")))
                const window = createTemporaryObject(tooltipWindowComponent, harness)
                verify(window)
                for (const selected of [false, true]) {
                    const nav = createTemporaryObject(navItemComponent, window.page, { selected })
                    verify(nav)
                    const tip = findChild(nav, "navItemHoverTip")
                    const background = findChild(nav, "navItemBackground")
                    verify(tip && background)
                    const foreground = findChild(tip, "hoverTipControlContent")
                    const surface = findChild(tip, "hoverTipSurface")
                    verify(foreground && surface)
                    const restingWidth = nav.width - 2 * Theme.navigationItemInset
                    compare(tip.x, Theme.navigationItemInset)
                    compare(tip.y, Theme.navigationItemInset)
                    compare(tip.width, restingWidth)
                    compare(background.width, restingWidth)
                    compare(tip.text, "终端 (Alt+T)")
                    compare(tip.pillColor, selected
                            ? Qt.darker(Theme.navigationSelected, dark ? 1 : 1.4) : Qt.rgba(0, 0, 0, 0))
                    compare(tip.textColor, selected ? Theme.navigationActiveIcon : Theme.textPrimary)
                    let clicks = 0
                    nav.clicked.connect(() => ++clicks)
                    mouseMove(nav, nav.width / 2, nav.height / 2)
                    tryCompare(tip, "opened", true, 3000)
                    compare(nav.labelExpanded, true)
                    const bubble = foreground.parent
                    compare(bubble.objectName, "hoverTipReveal")
                    compare(bubble.parent, tip.hostLayer)
                    verify(bubble.visible)
                    verify(bubble.width > restingWidth)
                    compare(background.width, restingWidth)
                    compare(surface.visible, false)
                    const glass = findChild(bubble, "hoverTipGlassSurface")
                    verify(glass && glass.visible)
                    const expectedOpacity = selected
                        ? (dark ? Theme.glassMaterial.hoverTipTintedDarkOpacity
                            : Theme.glassMaterial.hoverTipTintedLightOpacity)
                        : (dark ? Theme.glassMaterial.hoverTipDarkOpacity
                            : Theme.glassMaterial.hoverTipLightOpacity)
                    compare(glass.variant, "prominent")
                    compare(glass.cornerPower, 2)
                    compare(glass.tintColor, selected ? tip.pillColor : Theme.popupSurface)
                    compare(glass.safeBackgroundSource, window.page)
                    compare(glass.blurRadius, Theme.glassMaterial.hoverTipBlurRadius)
                    compare(glass.blurRadius, 16)
                    compare(glass.opacityFloor, expectedOpacity)
                    compare(glass.effectiveTintOpacity, expectedOpacity)
                    verify(glass.effectiveTintOpacity >= 0.54 && glass.effectiveTintOpacity < 0.75)
                    compare(glass.elevated, true)
                    // The full navigation cell remains clickable, including its inset.
                    mouseClick(nav, selected ? 1 : nav.width / 2, nav.height / 2)
                    compare(clicks, 1)
                    compare(tip.reveal, 0)
                    compare(nav.labelExpanded, false)
                    compare(bubble.visible, false)
                    compare(foreground.parent, tip)
                    compare(surface.visible, true)
                    nav.visible = false
                }
                window.close()
            }
        }

        function test_navItemShortcutBadge() {
            failOnWarning(/.*/)
            for (const dark of [false, true]) {
                verify(ThemeConfig.applyTheme("glass", dark, loadPreset("glass")))
                const window = createTemporaryObject(tooltipWindowComponent, harness)
                verify(window)
                mouseMove(window.contentItem, window.width - 10, window.height - 10)
                for (const selected of [false, true]) {
                    const nav = createTemporaryObject(navItemComponent, window.page, { selected })
                    verify(nav)
                    const tip = findChild(nav, "navItemHoverTip")
                    const badge = findChild(nav, "navItemShortcutBadge")
                    verify(tip && badge)
                    const label = badge.children[0]
                    verify(label && label.text !== undefined)
                    compare(nav.shortcutBadgeShown, false)
                    compare(badge.visible, false)
                    compare(nav.labelExpanded, false)
                    nav.showShortcutBadge = true
                    tryCompare(nav, "shortcutBadgeShown", true)
                    tryCompare(badge, "visible", true)
                    compare(badge.width, 20)
                    compare(badge.height, 20)
                    compare(badge.radius, Theme.radiusTiny)
                    compare(label.text, "T")
                    compare(label.font.weight, Font.Bold)
                    // The in-place keycap never expands the hover tip overlay.
                    compare(tip.opened, false)
                    compare(tip.inOverlay, false)
                    compare(nav.labelExpanded, false)
                    const mapped = badge.mapToItem(nav, 0, 0, badge.width, badge.height)
                    verify(mapped.x >= 0 && mapped.y >= 0
                        && mapped.x + mapped.width <= nav.width
                        && mapped.y + mapped.height <= nav.height)
                    compare(badge.color, selected ? Theme.surface : Theme.primaryContainer)
                    compare(label.color, selected ? Theme.textPrimary : Theme.primaryText)
                    compare(badge.border.width, Theme.borderWidthThin)
                    compare(badge.border.color, selected ? Theme.navigationActiveIcon : Theme.primary)
                    nav.showShortcutBadge = false
                    tryCompare(badge, "visible", false)
                    compare(nav.labelExpanded, false)
                    nav.visible = false
                }
                window.close()
            }
        }

        Component {
            id: primaryButtonComponent
            Components.PrimaryButton {
                x: 16; y: 16; width: 32; height: 32
                compact: true
                text: "Run script"
            }
        }

        function test_primaryButtonHoverTipForeground() {
            for (const dark of [false, true]) {
                verify(ThemeConfig.applyTheme("glass", dark, loadPreset("glass")))
                const button = createTemporaryObject(primaryButtonComponent, harness)
                verify(button)
                const tip = findChild(button, "primaryButtonHoverTip")
                const foreground = findChild(tip, "hoverTipControlContent")
                verify(tip && foreground)
                const row = foreground.children[0]
                const icon = row.children[0]
                const label = row.children[2]
                const cases = [
                    {tonal: false, expected: Theme.textPrimary},
                    {tonal: true, danger: true, expected: Theme.textPrimary},
                    {tonal: true, success: true, expected: Theme.textPrimary},
                    {tonal: true, color: dark ? "#101010" : Theme.consoleText, expected: Theme.textPrimary},
                    {tonal: true, expected: Theme.primaryText},
                    {tonal: true, color: dark ? "#ffffff" : "#101010", expected: dark ? "#ffffff" : "#101010"}
                ]
                for (const test of cases) {
                    button.tonal = test.tonal
                    button.dangerStyle = !!test.danger
                    button.successStyle = !!test.success
                    button.foregroundColor = test.color || "transparent"
                    compare(icon.color, button.contentColor)
                    compare(label.color, button.contentColor)
                    openHoverTip(tip)
                    compare(icon.color, test.expected)
                    compare(label.color, test.expected)
                    tip.dismiss()
                    compare(icon.color, button.contentColor)
                    compare(label.color, button.contentColor)
                    tip.hovered = false
                }
                button.visible = false
            }
        }

        function test_liquidGlassSurface() {
            failOnWarning(/.*/)
            const config = loadPreset("glass")
            for (const dark of [false, true]) {
                verify(ThemeConfig.applyTheme("glass", dark, config))
                const glass = createTemporaryObject(glassComponent, glassHost)
                verify(glass)
                compare(glass.cornerPower, -1)
                glass.tintColor = "white"
                glass.systemBackdropActive = true
                for (const variant of ["regular", "clear", "tinted", "well", "surface", "prominent"]) {
                    glass.variant = variant
                    const prefix = variant === "regular" ? "control" : variant
                    compare(glass.effectiveTintOpacity, config.material[prefix + (dark ? "Dark" : "Light") + "Opacity"])
                }
                glass.minimumTintOpacity = 0.8
                compare(glass.effectiveTintOpacity, 0.8)
                glass.opacityFloor = 0.9
                compare(glass.effectiveTintOpacity, 0.9)
                glass.backgroundSource = glassBackdrop
                compare(glass.safeBackgroundSource, glassBackdrop)
                glass.cornerPower = 2
                compare(glass.cornerPower, 2)
                glass.blurRadius = 24
                wait(40)
                glass.backgroundSource = glassHost
                compare(glass.backgroundSource, glassHost)
                compare(glass.safeBackgroundSource, null)
                glass.minimumTintOpacity = 0
                glass.opacityFloor = 0
                glass.variant = "clear"
                glass.systemBackdropActive = false
                compare(glass.effectiveTintOpacity, dark ? 0.84 : 0.82)
                glass.opacityFloor = 0.91
                compare(glass.effectiveTintOpacity, 0.91)
                glass.opacityFloor = 0
                glass.overlay = true
                compare(glass.effectiveTintOpacity, dark ? 0.20 : 0.16)
                glass.overlay = false
                glass.backgroundSource = glassBackdrop
                compare(glass.effectiveTintOpacity, dark ? 0.20 : 0.16)
            }
        }

        Component {
            id: popupComponent
            Components.AppPopupSurface { width: 80; height: 48 }
        }

        function test_opticalPopupBackdrop() {
            failOnWarning(/.*/)
            const config = loadPreset("glass")
            for (const dark of [false, true]) {
                verify(ThemeConfig.applyTheme("glass", dark, config))
                const popup = createTemporaryObject(popupComponent, glassHost, { backgroundSource: glassBackdrop })
                verify(popup)
                verify(popup.hasOpticalBackdrop)
                verify(!popup.usesPageBackground)
                const lens = findChild(popup, "popupGlassLens")
                verify(lens)
                compare(lens.safeBackgroundSource, glassBackdrop)
                compare(lens.tintColor, popup.fillColor)
                verify(!lens.elevated)
                for (const dialog of [false, true]) {
                    popup.dialogSurface = dialog
                    const opacity = dialog ? (dark ? 0.78 : 0.72) : (dark ? 0.72 : 0.62)
                    compare(lens.opacityFloor, opacity)
                    compare(lens.effectiveTintOpacity, opacity)
                    compare(lens.blurRadius, dialog ? 48 : 36)
                    wait(40) // Exercise the Gaussian pre-blur on GPU runners.
                }
                popup.tooltipSurface = true
                compare(lens.opacityFloor, 0.88)
                compare(lens.effectiveTintOpacity, 0.88)
                popup.tooltipSurface = false
                const frostedConfig = loadPreset("glass")
                frostedConfig.material.popupBlurRadius = 12
                frostedConfig.material.dialogBlurRadius = 24
                verify(ThemeConfig.applyTheme("glass", dark, frostedConfig))
                compare(lens.blurRadius, 24)
                popup.dialogSurface = false
                compare(lens.blurRadius, 12)
                const fallbackConfig = loadPreset("glass")
                fallbackConfig.material.popupBlurRadius = 0
                delete fallbackConfig.material.dialogBlurRadius
                verify(ThemeConfig.applyTheme("glass", dark, fallbackConfig))
                compare(lens.blurRadius, 36)
                popup.dialogSurface = true
                compare(lens.blurRadius, 48)
                const clampedConfig = loadPreset("glass")
                clampedConfig.material.dialogBlurRadius = -1
                verify(ThemeConfig.applyTheme("glass", dark, clampedConfig))
                compare(lens.blurRadius, 1)
                verify(ThemeConfig.applyTheme("glass", dark, config))
                compare(lens.blurRadius, 48)
                popup.backgroundSource = glassHost
                compare(lens.safeBackgroundSource, null)
                popup.backgroundSource = null
                verify(!popup.hasOpticalBackdrop)
                compare(lens.opacityFloor, 0.97)
                compare(lens.blurRadius, -1)
                popup.visible = false
            }
        }

        Component {
            id: switchComponent
            Components.AppSwitch { width: 52; height: 28; padding: 0 }
        }
        Component {
            id: toggleComponent
            Components.ToggleControl { width: 52; height: 28 }
        }
        Component {
            id: sliderComponent
            Components.AppSlider { width: 200; height: 44; value: 0.5 }
        }

        function test_liquidGlassLensInteractions() {
            failOnWarning(/.*/)
            for (const id of ["glass", "material3", "mario", "winxp"]) {
                verify(ThemeConfig.applyTheme(id, false, loadPreset(id)))
                const isGlass = id === "glass"
                const sw = createTemporaryObject(switchComponent, glassHost, { y: 0 })
                const toggle = createTemporaryObject(toggleComponent, glassHost, { y: 40 })
                const slider = createTemporaryObject(sliderComponent, glassHost, { y: 80 })
                verify(sw && toggle && slider)
                toggle.toggled.connect(value => toggle.checked = value)

                const switchThumb = findChild(sw, "switchThumb")
                const toggleThumb = findChild(toggle, "toggleThumb")
                verify(switchThumb && toggleThumb)
                for (const control of [sw, toggle]) {
                    const thumb = control === sw ? switchThumb : toggleThumb
                    const thumbGlass = findChild(thumb, "switchThumbGlass")
                    verify(thumbGlass)
                    let resized = false
                    thumb.widthChanged.connect(() => resized = true)
                    thumb.heightChanged.connect(() => resized = true)
                    compare(thumb.x, 3)
                    for (const checked of [true, false]) {
                        const clickX = checked ? 12 : 40
                        mousePress(control, clickX, 14)
                        if (isGlass) {
                            verify(thumbGlass.lensActive)
                            verify(thumbGlass.effectiveTintOpacity >= 0.90)
                        }
                        mouseRelease(control, clickX, 14)
                        compare(control.checked, checked)
                        tryCompare(thumb, "x", checked ? 27 : 3)
                    }
                    verify(!resized)
                }
                compare(slider.handle.width, isGlass ? 26 : 20)
                compare(slider.handle.height, isGlass ? 18 : 20)
                const handleCenter = slider.handle.x + slider.handle.width / 2
                mousePress(slider, handleCenter, slider.height / 2)
                verify(slider.pressed)
                tryCompare(slider.handle, "width", isGlass ? 32 : 20)
                tryCompare(slider.handle, "height", isGlass ? 22 : 20)
                mouseRelease(slider, handleCenter, slider.height / 2)
                tryCompare(slider.handle, "width", isGlass ? 26 : 20)
                sw.visible = false
                toggle.visible = false
                slider.visible = false
            }
        }

        function test_defaultTokens() {
            verify(ThemeConfig.applyTheme("material3", false, ThemeConfig.defaultConfig))
            compare(Theme.primary, "#1677ff")
            compare(Theme.surface, "#f8fafc")
            compare(Theme.consoleDivider, "#e0e4ea")
            compare(Theme.fontBody, 14)
            compare(Theme.radiusNone, 0)
            compare(Theme.radiusExtraSmall, 4)
            compare(Theme.radiusTiny, Theme.radiusExtraSmall)
            compare(Theme.radiusSmall, 8)
            compare(Theme.radiusMedium, 12)
            compare(Theme.radiusLarge, 16)
            compare(Theme.radiusExtraLarge, 20)
            compare(Theme.radiusXLarge, Theme.radiusExtraLarge)
            compare(Theme.radiusFull, 9999)
            compare(Theme.applicationRadius, 12)
            compare(Theme.radiusConsole, 8)
            compare(Theme.themeId, "material3")
            verify(Theme.supportsDarkMode)
            verify(Theme.supportsGlass)
            verify(!Theme.glassMode)
            compare(ThemeConfig.defaultConfig, loadPreset("material3"))
            // Legacy writes must still update the central store.
            Theme.darkMode = true
            compare(ThemeConfig.darkMode, true)
            compare(Theme.primary, "#4090ff")
            compare(Theme.surface, "#11161e")
            compare(Theme.consoleDivider, "#303b4b")
            compare(Theme.captionForeground, "#ffffff")
            ThemeConfig.darkMode = false
            compare(Theme.darkMode, false)
            compare(Theme.primary, "#1677ff")
        }

        function test_switchPresets() {
            for (const id of ["material3", "mario", "winxp", "glass", "material3"]) {
                const config = loadPreset(id)
                const isDefault = id === "material3" || id === "glass"
                compare(config.supportsDarkMode, isDefault)
                compare(config.supportsGlass, isDefault)
                if (!isDefault)
                    compare(config.darkColors, config.colors)
                for (const dark of [false, true]) {
                    verify(ThemeConfig.applyTheme(id, dark, config))
                    const effectiveDark = isDefault && dark
                    const palette = effectiveDark ? config.darkColors : config.colors
                    compare(Theme.themeId, id)
                    compare(Theme.supportsDarkMode, isDefault)
                    compare(Theme.supportsGlass, isDefault)
                    compare(Theme.darkMode, effectiveDark)
                    compare(ThemeConfig.effectiveDarkMode, effectiveDark)
                    compare(ThemeConfig.activePalette, palette)
                    compare(Theme.primary, palette.primary.toLowerCase())
                    compare(Theme.surface, palette.surface.toLowerCase())
                    compare(Theme.radiusSmall, config.radius.small)
                    compare(Theme.radiusMedium, config.radius.medium)
                    compare(Theme.radiusControl, Theme.radiusSmall)
                    compare(Theme.radiusCard, Theme.radiusMedium)
                    compare(Theme.radiusTiny, config.radius.tiny)
                    compare(Theme.radiusXLarge, config.radius.xlarge)
                    compare(Theme.fontBody, config.font.body)
                    compare(Theme.fontFamily, config.font.family)
                    compare(Theme.glassMode, id === "glass")
                    if (!isDefault) {
                        Theme.darkMode = true
                        compare(Theme.darkMode, false)
                        compare(ThemeConfig.darkMode, dark)
                    }
                }
            }
        }

        function test_atomicGlassSwitch() {
            const material3 = loadPreset("material3")
            const glass = loadPreset("glass")
            verify(ThemeConfig.applyTheme("material3", false, material3))
            // Prime the bindings so the assertions exercise live transitions.
            compare(Theme.themeId, "material3")
            compare(Theme.primary, "#1677ff")
            verify(!Theme.glassMode)
            compare(Theme.glassPalette, material3.colors)
            let changes = 0
            function checkTransition() {
                ++changes
                if (Theme.glassMode) {
                    compare(Theme.themeId, "glass")
                    compare(Theme.glassPalette.desktopTint, glass.colors.desktopTint)
                    compare(Theme.glassMaterial, glass.material)
                } else {
                    compare(Theme.themeId, "material3")
                    compare(Theme.primary, "#1677ff")
                }
            }
            Theme.glassModeChanged.connect(checkTransition)
            try {
                verify(ThemeConfig.applyTheme("glass", false, glass))
                compare(changes, 1)
                verify(ThemeConfig.applyTheme("material3", false, material3))
                compare(changes, 2)
            } finally {
                Theme.glassModeChanged.disconnect(checkTransition)
            }
        }

        function test_presetTokenCoverage() {
            const defaultPreset = loadPreset("material3")
            const colorKeys = Object.keys(defaultPreset.colors)
            const radiusKeys = ["none", "tiny", "small", "medium", "large", "xlarge", "full"]
            const hexColor = /^#[0-9a-f]{6}([0-9a-f]{2})?$/i
            for (const id of ["material3", "glass", "mario", "winxp"]) {
                const config = loadPreset(id)
                if (id === "mario" || id === "winxp") {
                    for (const key of Object.keys(defaultPreset.font)) {
                        if (key === "family")
                            verify(typeof config.font[key] === "string" && config.font[key].length > 0, id)
                        else
                            verify(typeof config.font[key] === "number" && config.font[key] > 0,
                                   id + ": font." + key)
                    }
                }
                compare(config.radius.none, 0, id)
                for (let i = 1; i < radiusKeys.length; ++i) {
                    verify(config.radius[radiusKeys[i]] > config.radius[radiusKeys[i - 1]],
                           id + ": " + radiusKeys[i])
                }
                for (const dark of [false, true]) {
                    verify(ThemeConfig.applyTheme(id, dark, config))
                    const radii = [Theme.radiusNone, Theme.radiusTiny, Theme.radiusSmall,
                                   Theme.radiusMedium, Theme.radiusLarge, Theme.radiusXLarge, Theme.radiusFull]
                    compare(radii[0], 0, id)
                    for (let i = 1; i < radii.length; ++i)
                        verify(radii[i] > radii[i - 1], id + ": " + radiusKeys[i])
                    const palette = dark && config.supportsDarkMode ? config.darkColors : config.colors
                    for (const key of colorKeys) {
                        const context = id + (dark ? " dark: " : " light: ") + key
                        // Glass intentionally inherits some optional tokens from Theme.
                        if (id !== "glass" || palette[key] !== undefined) {
                            verify(hexColor.test(palette[key]), context)
                            compare(Theme[key], palette[key].toLowerCase(), context)
                        }
                        verify(hexColor.test(String(Theme[key])), context)
                    }
                }
            }
        }

        function contrastRatio(first, second) {
            function luminance(color) {
                const channels = [1, 3, 5].map(offset => parseInt(color.slice(offset, offset + 2), 16) / 255)
                const linear = channels.map(value => value <= 0.04045
                                            ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4))
                return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
            }
            const a = luminance(first)
            const b = luminance(second)
            return (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05)
        }

        function test_lightTerminalHistorySelection() {
            const expected = {
                material3: "#D6E8FF",
                glass: "#CFE4FF",
                mario: "#FFDCD6",
                winxp: "#CBE2FC"
            }
            for (const id of Object.keys(expected)) {
                const preset = loadPreset(id)
                const bundled = loadPreset(id, "../../resources/themes/")
                compare(preset.colors.terminalHistorySelection, expected[id], id)
                compare(bundled.colors.terminalHistorySelection, expected[id], id)
                verify(ThemeConfig.applyTheme(id, false, preset))
                compare(Theme.terminalHistorySelection, expected[id].toLowerCase(), id)
                // Glass uses a translucent white terminal surface; compare its RGB.
                const background = "#" + String(Theme.terminalBackground).slice(-6)
                const selection = String(Theme.terminalHistorySelection)
                verify(selection !== background, id + ": selection must differ from background")
                verify(contrastRatio(selection, String(Theme.terminalForeground)) >= 7,
                       id + ": terminal foreground contrast")
                verify(contrastRatio(selection, String(Theme.textPrimary)) >= 7,
                       id + ": primary text contrast")
            }
        }

        function test_refinedPresetContrast() {
            const pairs = [
                ["primaryForeground", "buttonDefault"], ["primaryForeground", "buttonHover"],
                ["primaryForeground", "buttonPressed"], ["primaryText", "primaryContainer"],
                ["primaryText", "primaryContainerHover"], ["secondaryForeground", "secondary"],
                ["secondaryText", "secondaryContainer"], ["secondaryText", "secondaryContainerHover"],
                ["tertiaryForeground", "tertiary"], ["tertiaryText", "tertiaryContainer"],
                ["successForeground", "success"], ["chromeForeground", "chromeBackground"],
                ["captionForeground", "chromeBackground"], ["navigationActiveIcon", "navigationSelected"],
                ["textPrimary", "middlePanel"], ["textSecondary", "middlePanel"],
                ["textPrimary", "inputDefault"], ["textSecondary", "surfaceContainerHigh"],
                ["terminalForeground", "terminalBackground"], ["terminalMuted", "terminalBackground"],
                ["terminalTabText", "terminalTabSelected"], ["runtimeBadgeText", "runtimeBadge"],
                ["consoleText", "consoleBackground"], ["consoleMuted", "consoleBackground"],
                ["videoForeground", "videoSurface"]
            ]
            // The specified signature accent fills have fixed white foregrounds.
            // Keep their individual contrast floors while requiring 4.5:1 elsewhere.
            const accentMinimums = {
                mario: {success: 3.5},
                winxp: {secondary: 4.1, tertiary: 3.4, success: 4.3}
            }
            for (const id of ["mario", "winxp"]) {
                const config = loadPreset(id)
                for (const mode of ["colors", "darkColors"]) {
                    const palette = config[mode]
                    for (const [fg, bg] of pairs)
                        verify(contrastRatio(palette[fg], palette[bg]) >= (accentMinimums[id][bg] || 4.5),
                               id + " " + mode + ": " + fg + " on " + bg)
                }
            }
        }

        function test_refinedPresetSurfaces() {
            const expected = {
                mario: {chrome: "#F5EFE2", surface: "#FAF6EC", outline: "#D9CCB4",
                        primary: "#E52521", text: "#2A1F18", radii: [0, 6, 10, 14, 18, 22, 9999]},
                winxp: {chrome: "#ECE9D8", surface: "#F4F2E8", outline: "#ACA899",
                        primary: "#0054E3", text: "#1A1A1A", radii: [0, 2, 3, 5, 6, 8, 9999]}
            }
            for (const id of ["mario", "winxp"]) {
                const config = loadPreset(id)
                const palette = config.colors
                const tokens = expected[id]
                for (const key of ["chromeBackground", "sidebar", "workspaceBackground"])
                    compare(palette[key], tokens.chrome, id + ": " + key)
                for (const key of ["surfaceContainerLow", "cardDefault", "popupSurface", "inputDefault",
                                   "middlePanel", "terminalToolbar", "terminalBackground"])
                    compare(palette[key], "#FFFFFF", id + ": " + key)
                for (const key of ["outline", "borderColorDefault"])
                    compare(palette[key], tokens.outline, id + ": " + key)
                for (const key of ["textPrimary", "chromeForeground", "captionForeground"])
                    compare(palette[key], tokens.text, id + ": " + key)
                compare(palette.surface, tokens.surface)
                compare(palette.primary, tokens.primary)
                compare(config.darkColors, palette)
                compare(["none", "tiny", "small", "medium", "large", "xlarge", "full"]
                        .map(key => config.radius[key]), tokens.radii)
                compare(config.radius.extraSmall, config.radius.tiny)
                compare(config.radius.extraLarge, config.radius.xlarge)
                for (const group of ["button", "input", "card"]) {
                    const states = config[group + "States"]
                    for (const state of Object.keys(states))
                        compare(states[state], palette[group + state[0].toUpperCase() + state.slice(1)],
                                id + ": " + group + " " + state)
                }
            }
        }

        function test_partialConfigAndFallbacks() {
            // Simulate a partial user palette that omits optional semantic tokens.
            const config = loadPreset("mario")
            for (const key of ["chromeBackground", "navigationSelected", "popupSelected",
                               "consoleBorder", "videoSurface", "videoForeground",
                               "terminalSyntaxCommand", "captionCloseHover"])
                delete config.colors[key]
            config.radius = { tiny: 3, extraLarge: 18, small: -1, medium: "invalid" }
            config.font = { body: 17 }
            verify(ThemeConfig.applyThemeJson("custom", false, JSON.stringify(config)))
            compare(Theme.primary, config.colors.primary.toLowerCase())
            compare(Theme.chromeBackground, Theme.surfaceContainer)
            compare(Theme.navigationSelected, Theme.primary)
            compare(Theme.popupSelected, Theme.primaryContainer)
            compare(Theme.consoleBorder, "#25303d")
            compare(Theme.videoSurface, "#101217")
            compare(Theme.videoForeground, "#ccd3dd")
            compare(Theme.terminalSyntaxCommand, "#075faf")
            compare(Theme.captionCloseHover, "#c42b1c")
            compare(Theme.radiusExtraSmall, 3)
            compare(Theme.radiusXLarge, 18)
            compare(Theme.radiusSmall, 8)
            compare(Theme.radiusMedium, 12)
            compare(Theme.fontBody, 17)
            compare(Theme.fontCaption, 12)

            config.colors.consoleBorder = "#112233"
            config.colors.videoSurface = "#234567"
            config.colors.terminalSyntaxCommand = ""
            config.material = { enabled: true }
            verify(ThemeConfig.applyTheme("custom", false, config))
            compare(Theme.consoleBorder, "#112233")
            compare(Theme.videoSurface, "#234567")
            compare(Theme.terminalSyntaxCommand, "#075faf")
            verify(!Theme.glassMode)
            delete config.supportsGlass
            verify(ThemeConfig.applyThemeJson("custom", false, JSON.stringify(config)))
            verify(!Theme.glassMode)
            config.supportsGlass = true
            verify(ThemeConfig.applyThemeJson("custom", false, JSON.stringify(config)))
            verify(Theme.glassMode)
            verify(!ThemeConfig.applyThemeJson("glass", true, "not JSON"))
            compare(Theme.themeId, "material3")
            compare(Theme.primary, "#4090ff")
            verify(!Theme.glassMode)
            verify(!ThemeConfig.applyTheme("invalid", false, []))
            verify(ThemeConfig.applyTheme("lightOnly", true, { colors: config.colors }))
            compare(Theme.primary, "#4090ff")
        }

        function test_launcherPalette() {
            const keys = [
                "consoleBorder", "videoSurface", "videoForeground",
                "terminalSyntaxCommand", "terminalSyntaxWarning", "terminalSyntaxString",
                "terminalSyntaxSemantic", "terminalSyntaxOperator", "terminalSyntaxError",
                "terminalHistorySelection", "captionForeground", "captionForegroundInactive",
                "captionForegroundDisabled", "captionHover", "captionPressed",
                "captionHoverClassic", "captionPressedClassic", "captionCloseHover",
                "captionClosePressed", "captionCloseHoverClassic", "captionClosePressedClassic",
                "captionCloseForeground", "glassPopupTint", "glassPopupBackdrop", "toggleThumb"
            ]
            for (const style of ["decade", "zio"]) {
                LauncherStyle.style = style
                for (const key of keys) {
                    const color = LauncherPalette[key]
                    verify(color !== undefined, style + ": " + key)
                    verify(/^#[0-9a-f]{6}([0-9a-f]{2})?$/i.test(String(color)), key)
                }
            }
            compare(Theme.terminalGroupPalette.length, 8)
            compare(Theme.terminalGroupColor("blue"), "#276dc4")
            ThemeConfig.darkMode = true
            compare(Theme.terminalGroupColor("blue"), "#8bbcff")
            compare(Theme.terminalGroupColor("unknown"), "#a5b4c8")
        }
    }
}
