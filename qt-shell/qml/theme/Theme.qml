pragma Singleton
import QtQuick

QtObject {
    // Both legacy writes and store-driven changes remain reactive.
    property bool darkMode: ThemeConfig.effectiveDarkMode
    onDarkModeChanged: {
        if (!ThemeConfig.supportsDarkMode) {
            if (darkMode)
                darkMode = false
        } else if (ThemeConfig.effectiveDarkMode !== darkMode) {
            ThemeConfig.darkMode = darkMode
        }
    }
    readonly property Connections modeSync: Connections {
        target: ThemeConfig
        function onEffectiveDarkModeChanged() {
            if (Theme.darkMode !== ThemeConfig.effectiveDarkMode)
                Theme.darkMode = ThemeConfig.effectiveDarkMode
        }
    }
    readonly property string themeId: ThemeConfig.currentTheme
    readonly property bool supportsDarkMode: ThemeConfig.supportsDarkMode
    readonly property bool supportsGlass: ThemeConfig.supportsGlass
    readonly property bool glassMode: ThemeConfig.glassMode
    readonly property var glassPalette: ThemeConfig.activePalette
    readonly property var glassMaterial: ThemeConfig.activeMaterial
    readonly property var glassPreferences: typeof settingsController !== "undefined"
        ? settingsController.glassPreferences : null

    function glassAdjustment(preferences, key) {
        const value = preferences?.[key]
        return typeof value === "number" && isFinite(value) ? Math.max(0, Math.min(200, value)) : 100
    }

    function paletteFor(target) {
        const item = target && target.contentItem !== undefined ? target.contentItem : target
        let host = item ? item.Window.window : null
        while (host) {
            if (host.floatingStylePalette) return host.floatingStylePalette
            host = host.transientParent || null
        }
        return Theme
    }

    readonly property color primary: ThemeConfig.colorToken("primary", ThemeConfig.defaultPalette.primary)
    readonly property color primaryForeground: ThemeConfig.colorToken("primaryForeground", ThemeConfig.defaultPalette.primaryForeground)
    readonly property color primaryHover: ThemeConfig.colorToken("primaryHover", ThemeConfig.defaultPalette.primaryHover)
    readonly property color primaryContainer: ThemeConfig.colorToken("primaryContainer", ThemeConfig.defaultPalette.primaryContainer)
    readonly property color primaryContainerHover: ThemeConfig.colorToken("primaryContainerHover", ThemeConfig.defaultPalette.primaryContainerHover)
    readonly property color primaryText: ThemeConfig.colorToken("primaryText", ThemeConfig.defaultPalette.primaryText)
    readonly property color secondary: ThemeConfig.colorToken("secondary", ThemeConfig.defaultPalette.secondary)
    readonly property color secondaryForeground: ThemeConfig.colorToken("secondaryForeground", ThemeConfig.defaultPalette.secondaryForeground)
    readonly property color secondaryHover: ThemeConfig.colorToken("secondaryHover", ThemeConfig.defaultPalette.secondaryHover)
    readonly property color secondaryContainer: ThemeConfig.colorToken("secondaryContainer", ThemeConfig.defaultPalette.secondaryContainer)
    readonly property color secondaryContainerHover: ThemeConfig.colorToken("secondaryContainerHover", ThemeConfig.defaultPalette.secondaryContainerHover)
    readonly property color secondaryText: ThemeConfig.colorToken("secondaryText", ThemeConfig.defaultPalette.secondaryText)
    readonly property color tertiary: ThemeConfig.colorToken("tertiary", ThemeConfig.defaultPalette.tertiary)
    readonly property color tertiaryForeground: ThemeConfig.colorToken("tertiaryForeground", ThemeConfig.defaultPalette.tertiaryForeground)
    readonly property color tertiaryHover: ThemeConfig.colorToken("tertiaryHover", ThemeConfig.defaultPalette.tertiaryHover)
    readonly property color tertiaryContainer: ThemeConfig.colorToken("tertiaryContainer", ThemeConfig.defaultPalette.tertiaryContainer)
    readonly property color tertiaryContainerHover: ThemeConfig.colorToken("tertiaryContainerHover", ThemeConfig.defaultPalette.tertiaryContainerHover)
    readonly property color tertiaryText: ThemeConfig.colorToken("tertiaryText", ThemeConfig.defaultPalette.tertiaryText)
    readonly property color surface: ThemeConfig.colorToken("surface", ThemeConfig.defaultPalette.surface)
    readonly property color chromeBackground: ThemeConfig.colorToken("chromeBackground", surfaceContainer)
    readonly property color chromeForeground: ThemeConfig.colorToken("chromeForeground", textPrimary)
    readonly property int captionControlWidth: 47
    readonly property int captionGlyphSize: iconMedium
    readonly property int windowControlGlyphSize: 10
    readonly property int captionActionHeight: 28
    readonly property int tooltipDelay: 1000
    readonly property int tooltipMotionDuration: 140
    readonly property color sidebar: ThemeConfig.colorToken("sidebar", chromeBackground)
    readonly property color workspaceBackground: ThemeConfig.colorToken("workspaceBackground", surface)
    readonly property color navigationHover: ThemeConfig.colorToken("navigationHover", surfaceContainerHigh)
    readonly property color navigationBorder: ThemeConfig.colorToken("navigationBorder", outlineVariant)
    readonly property color navigationActiveBorder: ThemeConfig.colorToken("navigationActiveBorder", primary)
    readonly property color navigationIcon: ThemeConfig.colorToken("navigationIcon", textSecondary)
    readonly property color navigationActiveIcon: ThemeConfig.colorToken("navigationActiveIcon", primaryForeground)
    readonly property color listSelected: ThemeConfig.colorToken("listSelected", primaryContainer)
    readonly property color listAlternate: ThemeConfig.colorToken("listAlternate", surfaceContainerLow)
    readonly property color inputBorder: ThemeConfig.colorToken("inputBorder", outline)
    readonly property color terminalToolbar: ThemeConfig.colorToken("terminalToolbar", surfaceContainerLow)
    readonly property color terminalBackground: ThemeConfig.colorToken("terminalBackground", darkMode ? consoleBackground : surfaceContainerLow)
    readonly property color terminalForeground: ThemeConfig.colorToken("terminalForeground", darkMode ? consoleText : textPrimary)
    readonly property color terminalMuted: ThemeConfig.colorToken("terminalMuted", darkMode ? consoleMuted : textSecondary)
    readonly property color terminalSelection: ThemeConfig.colorToken("terminalSelection", Qt.alpha(primary, 0.25))
    readonly property color terminalTabSelected: ThemeConfig.colorToken("terminalTabSelected", listSelected)
    readonly property color terminalTabBorder: ThemeConfig.colorToken("terminalTabBorder", outline)
    readonly property color terminalTabText: ThemeConfig.colorToken("terminalTabText", textPrimary)
    readonly property color terminalTabMuted: ThemeConfig.colorToken("terminalTabMuted", textSecondary)
    readonly property color terminalTabAction: ThemeConfig.colorToken("terminalTabAction", textSecondary)
    readonly property color terminalTabHover: ThemeConfig.colorToken("terminalTabHover", surfaceContainerHigh)
    readonly property color terminalTabDivider: ThemeConfig.colorToken("terminalTabDivider", outlineVariant)
    readonly property color terminalDropHighlight: ThemeConfig.colorToken("terminalDropHighlight", Qt.alpha(primary, 0.2))
    readonly property color navigationSelected: ThemeConfig.colorToken("navigationSelected", primary)
    readonly property color surfaceContainerLow: ThemeConfig.colorToken("surfaceContainerLow", ThemeConfig.defaultPalette.surfaceContainerLow)
    readonly property color surfaceContainer: ThemeConfig.colorToken("surfaceContainer", ThemeConfig.defaultPalette.surfaceContainer)
    readonly property color surfaceContainerHigh: ThemeConfig.colorToken("surfaceContainerHigh", ThemeConfig.defaultPalette.surfaceContainerHigh)
    readonly property color outline: ThemeConfig.colorToken("outline", ThemeConfig.defaultPalette.outline)
    readonly property color outlineVariant: ThemeConfig.colorToken("outlineVariant", ThemeConfig.defaultPalette.outlineVariant)
    readonly property color popupSurface: ThemeConfig.colorToken("popupSurface", surfaceContainerLow)
    readonly property color popupHover: ThemeConfig.colorToken("popupHover", surfaceContainerHigh)
    readonly property color popupSelected: ThemeConfig.colorToken("popupSelected", primaryContainer)
    readonly property color popupShadow: ThemeConfig.colorToken("popupShadow", ThemeConfig.defaultPalette.popupShadow)
    readonly property color dialogShadow: ThemeConfig.colorToken("dialogShadow", ThemeConfig.defaultPalette.dialogShadow)
    readonly property color scrim: ThemeConfig.colorToken("scrim", ThemeConfig.defaultPalette.scrim)
    readonly property color textPrimary: ThemeConfig.colorToken("textPrimary", ThemeConfig.defaultPalette.textPrimary)
    readonly property color textSecondary: ThemeConfig.colorToken("textSecondary", ThemeConfig.defaultPalette.textSecondary)
    readonly property color success: ThemeConfig.colorToken("success", ThemeConfig.defaultPalette.success)
    readonly property color successForeground: ThemeConfig.colorToken("successForeground", ThemeConfig.defaultPalette.successForeground)
    readonly property color successContainer: ThemeConfig.colorToken("successContainer", ThemeConfig.defaultPalette.successContainer)
    readonly property color tealContainer: ThemeConfig.colorToken("tealContainer", ThemeConfig.defaultPalette.tealContainer)
    readonly property color teal: ThemeConfig.colorToken("teal", ThemeConfig.defaultPalette.teal)
    readonly property color errorColor: ThemeConfig.colorToken("errorColor", ThemeConfig.defaultPalette.errorColor)
    readonly property color errorContainer: ThemeConfig.colorToken("errorContainer", ThemeConfig.defaultPalette.errorContainer)
    readonly property color middlePanel: ThemeConfig.colorToken("middlePanel", ThemeConfig.defaultPalette.middlePanel)
    readonly property color consoleBackground: ThemeConfig.colorToken("consoleBackground", ThemeConfig.defaultPalette.consoleBackground)
    readonly property color consoleText: ThemeConfig.colorToken("consoleText", ThemeConfig.defaultPalette.consoleText)
    readonly property color consoleMuted: ThemeConfig.colorToken("consoleMuted", ThemeConfig.defaultPalette.consoleMuted)
    readonly property color consoleHeaderBackground: ThemeConfig.colorToken("consoleHeaderBackground", ThemeConfig.defaultPalette.consoleHeaderBackground)
    readonly property color consoleTag: ThemeConfig.colorToken("consoleTag", ThemeConfig.defaultPalette.consoleTag)
    readonly property color consoleWarning: ThemeConfig.colorToken("consoleWarning", ThemeConfig.defaultPalette.consoleWarning)
    readonly property color consoleError: ThemeConfig.colorToken("consoleError", ThemeConfig.defaultPalette.consoleError)
    readonly property color consoleDivider: ThemeConfig.colorToken("consoleDivider", ThemeConfig.defaultPalette.consoleDivider)

    readonly property color consoleBorder: ThemeConfig.colorToken("consoleBorder", ThemeConfig.defaultPalette.consoleBorder)
    readonly property color videoSurface: ThemeConfig.colorToken("videoSurface", ThemeConfig.defaultPalette.videoSurface)
    readonly property color videoForeground: ThemeConfig.colorToken("videoForeground", ThemeConfig.defaultPalette.videoForeground)
    readonly property color terminalSyntaxCommand: ThemeConfig.colorToken("terminalSyntaxCommand", ThemeConfig.defaultPalette.terminalSyntaxCommand)
    readonly property color terminalSyntaxWarning: ThemeConfig.colorToken("terminalSyntaxWarning", ThemeConfig.defaultPalette.terminalSyntaxWarning)
    readonly property color terminalSyntaxString: ThemeConfig.colorToken("terminalSyntaxString", ThemeConfig.defaultPalette.terminalSyntaxString)
    readonly property color terminalSyntaxSemantic: ThemeConfig.colorToken("terminalSyntaxSemantic", ThemeConfig.defaultPalette.terminalSyntaxSemantic)
    readonly property color terminalSyntaxOperator: ThemeConfig.colorToken("terminalSyntaxOperator", ThemeConfig.defaultPalette.terminalSyntaxOperator)
    readonly property color terminalSyntaxError: ThemeConfig.colorToken("terminalSyntaxError", ThemeConfig.defaultPalette.terminalSyntaxError)
    readonly property color terminalHistorySelection: ThemeConfig.colorToken("terminalHistorySelection", ThemeConfig.defaultPalette.terminalHistorySelection)
    readonly property color captionForeground: ThemeConfig.colorToken("captionForeground", ThemeConfig.defaultPalette.captionForeground)
    readonly property color captionForegroundInactive: ThemeConfig.colorToken("captionForegroundInactive", ThemeConfig.defaultPalette.captionForegroundInactive)
    readonly property color captionForegroundDisabled: ThemeConfig.colorToken("captionForegroundDisabled", ThemeConfig.defaultPalette.captionForegroundDisabled)
    readonly property color captionHover: ThemeConfig.colorToken("captionHover", ThemeConfig.defaultPalette.captionHover)
    readonly property color captionPressed: ThemeConfig.colorToken("captionPressed", ThemeConfig.defaultPalette.captionPressed)
    readonly property color captionHoverClassic: ThemeConfig.colorToken("captionHoverClassic", ThemeConfig.defaultPalette.captionHoverClassic)
    readonly property color captionPressedClassic: ThemeConfig.colorToken("captionPressedClassic", ThemeConfig.defaultPalette.captionPressedClassic)
    readonly property color captionCloseHover: ThemeConfig.colorToken("captionCloseHover", ThemeConfig.defaultPalette.captionCloseHover)
    readonly property color captionClosePressed: ThemeConfig.colorToken("captionClosePressed", ThemeConfig.defaultPalette.captionClosePressed)
    readonly property color captionCloseHoverClassic: ThemeConfig.colorToken("captionCloseHoverClassic", ThemeConfig.defaultPalette.captionCloseHoverClassic)
    readonly property color captionClosePressedClassic: ThemeConfig.colorToken("captionClosePressedClassic", ThemeConfig.defaultPalette.captionClosePressedClassic)
    readonly property color captionCloseForeground: ThemeConfig.colorToken("captionCloseForeground", ThemeConfig.defaultPalette.captionCloseForeground)
    readonly property color glassPopupTint: ThemeConfig.colorToken("glassPopupTint", ThemeConfig.defaultPalette.glassPopupTint)
    readonly property color glassPopupBackdrop: ThemeConfig.colorToken("glassPopupBackdrop", ThemeConfig.defaultPalette.glassPopupBackdrop)
    readonly property color toggleThumb: ThemeConfig.colorToken("toggleThumb", ThemeConfig.defaultPalette.toggleThumb)

    readonly property var terminalGroupPalette: [
        { id: "slate", name: "灰色", light: "#63748b", dark: "#a5b4c8" },
        { id: "blue", name: "蓝色", light: "#276dc4", dark: "#8bbcff" },
        { id: "red", name: "红色", light: "#ba4342", dark: "#ff9c99" },
        { id: "amber", name: "琥珀色", light: "#926100", dark: "#ffd47a" },
        { id: "green", name: "绿色", light: "#347543", dark: "#91d29a" },
        { id: "pink", name: "粉色", light: "#a73f76", dark: "#ffa6d2" },
        { id: "purple", name: "紫色", light: "#7850ad", dark: "#d4b0ff" },
        { id: "teal", name: "青色", light: "#007876", dark: "#71d9d0" }
    ]
    function terminalGroupColor(groupId, isDark = darkMode) {
        const entry = terminalGroupPalette.find(color => color.id === groupId) || terminalGroupPalette[0]
        return isDark ? entry.dark : entry.light
    }

    readonly property string fontFamily: ThemeConfig.fontToken("family", "Segoe UI, Roboto, Helvetica, Arial, sans-serif")
    readonly property int fontDisplay: ThemeConfig.fontToken("display", 40)
    readonly property int fontPageTitle: ThemeConfig.fontToken("pageTitle", 30)
    readonly property int fontTitleLarge: ThemeConfig.fontToken("titleLarge", 22)
    readonly property int fontDialogTitle: ThemeConfig.fontToken("dialogTitle", 24)
    readonly property int fontSectionTitle: ThemeConfig.fontToken("sectionTitle", 19)
    readonly property int fontComponentTitle: ThemeConfig.fontToken("componentTitle", 15)
    readonly property int fontButton: ThemeConfig.fontToken("button", 14)
    readonly property int fontBody: ThemeConfig.fontToken("body", 14)
    readonly property int fontLabel: ThemeConfig.fontToken("label", 13)
    readonly property int fontSupporting: ThemeConfig.fontToken("supporting", 13)
    readonly property int fontCode: ThemeConfig.fontToken("code", 13)
    readonly property int fontCaption: ThemeConfig.fontToken("caption", 12)
    readonly property int fontMicro: ThemeConfig.fontToken("micro", 10)
    readonly property int fontSmall: ThemeConfig.fontToken("small", 11)
    readonly property int fontTitleSmall: ThemeConfig.fontToken("titleSmall", 16)
    readonly property int fontDetailTitle: ThemeConfig.fontToken("detailTitle", 24)
    // Material 3 shape scale (legacy names are aliases, never independent values).
    readonly property int radiusNone: ThemeConfig.radiusToken("none", 0)
    readonly property int radiusExtraSmall: ThemeConfig.radiusToken("extraSmall", 4)
    readonly property int radiusTiny: radiusExtraSmall
    readonly property int radiusSmall: ThemeConfig.radiusToken("small", 8)
    readonly property int radiusMedium: ThemeConfig.radiusToken("medium", 12)
    readonly property int radiusLarge: ThemeConfig.radiusToken("large", 16)
    readonly property int radiusExtraLarge: ThemeConfig.radiusToken("extraLarge", 20)
    readonly property int radiusXLarge: radiusExtraLarge
    readonly property int radiusFull: ThemeConfig.radiusToken("full", 9999)
    readonly property int applicationRadius: radiusMedium
    property int space0: 0
    property int space4: 4
    property int space8: 8
    property int space12: 12
    property int space16: 16
    property int space20: 20
    property int space24: 24
    property int space28: 28
    property int space32: 32
    property int space36: 36
    property int space40: 40
    property int pagePadding: 24
    property int pagePaddingCompact: 14
    property int panelPadding: 16
    property int panelPaddingCompact: 10
    property int sectionSpacing: 16
    property int controlSpacing: 8
    property int terminalContentPadding: 20
    readonly property int primaryNavigationWidth: 246
    readonly property int primaryNavigationCompactWidth: 134
    property int navigationMaximumWidth: 306
    property int borderWidthThin: 1
    property int borderWidthMedium: 2
    property int borderWidthThick: 3
    readonly property color buttonDefault: ThemeConfig.colorToken("buttonDefault", ThemeConfig.defaultPalette.buttonDefault)
    readonly property color buttonHover: ThemeConfig.colorToken("buttonHover", ThemeConfig.defaultPalette.buttonHover)
    readonly property color buttonPressed: ThemeConfig.colorToken("buttonPressed", ThemeConfig.defaultPalette.buttonPressed)
    readonly property color buttonDisabled: ThemeConfig.colorToken("buttonDisabled", ThemeConfig.defaultPalette.buttonDisabled)
    readonly property color inputDefault: ThemeConfig.colorToken("inputDefault", surfaceContainerLow)
    readonly property color inputHover: ThemeConfig.colorToken("inputHover", surfaceContainer)
    readonly property color inputFocused: ThemeConfig.colorToken("inputFocused", primaryContainer)
    readonly property color inputError: ThemeConfig.colorToken("inputError", errorColor)
    readonly property color inputDisabled: ThemeConfig.colorToken("inputDisabled", surfaceContainer)
    readonly property color cardDefault: ThemeConfig.colorToken("cardDefault", surfaceContainerLow)
    readonly property color cardHover: ThemeConfig.colorToken("cardHover", surfaceContainer)
    readonly property color cardSelected: ThemeConfig.colorToken("cardSelected", ThemeConfig.defaultPalette.cardSelected)
    readonly property color cardDisabled: ThemeConfig.colorToken("cardDisabled", surfaceContainerHigh)
    readonly property color borderColorDefault: ThemeConfig.colorToken("borderColorDefault", outline)
    readonly property color borderColorHover: ThemeConfig.colorToken("borderColorHover", primary)
    readonly property color borderColorFocused: ThemeConfig.colorToken("borderColorFocused", primary)
    readonly property color borderColorError: ThemeConfig.colorToken("borderColorError", errorColor)
    readonly property color buttonShadow: ThemeConfig.colorToken("buttonShadow", ThemeConfig.defaultPalette.buttonShadow)
    readonly property color buttonHighlight: ThemeConfig.colorToken("buttonHighlight", ThemeConfig.defaultPalette.buttonHighlight)
    property int unit: 8

    // FastCmd / Page 1: Screen / 自定义, Screen / 终端, Screen / 设置.
    // Dimensions are logical pixels; responsive rules use available content width.
    readonly property int windowMinimumWidth: 960
    readonly property int windowMinimumHeight: 640
    readonly property int windowDefaultWidth: 1100
    readonly property int windowDefaultHeight: 740
    readonly property int navigationRailWidth: 40
    readonly property int navigationItemHeight: 40
    readonly property int navigationIconSize: 20
    readonly property int navigationItemInset: 5
    readonly property int navigationLogoSize: 40
    readonly property int workspaceInset: 16
    readonly property int workspaceGap: 16
    readonly property int scriptPanelGap: 12
    readonly property int settingsHeaderHeight: 80
    readonly property int dialogWidth: 548
    readonly property int compactDialogWidth: 420
    readonly property int fontDialogDescription: ThemeConfig.fontToken("dialogDescription", 18)
    readonly property int fontPageDescription: ThemeConfig.fontToken("pageDescription", 15)
    readonly property color runtimeBadge: ThemeConfig.colorToken("runtimeBadge", primaryContainer)
    readonly property color runtimeBadgeText: ThemeConfig.colorToken("runtimeBadgeText", primaryText)
    readonly property color dangerAction: ThemeConfig.colorToken("dangerAction", errorContainer)
    readonly property int pageHeaderHeight: 66
    readonly property int pageHeaderCompactHeight: 54
    readonly property int workspaceTitleSize: 36
    readonly property int controlHeightSmall: 36
    readonly property int controlHeight: 40
    readonly property int controlHeightLarge: 48
    readonly property int inputHeight: 42
    readonly property int iconSmall: 16
    readonly property int iconMedium: 20
    readonly property int iconLarge: 24
    readonly property int scriptListMinimumWidth: 290
    readonly property int scriptListMaximumWidth: 438
    readonly property real scriptListWidthRatio: 0.356
    readonly property int scriptRowHeight: 40
    readonly property int settingsColumnMinimumWidth: 440
    readonly property int settingsTwoColumnWidth: settingsColumnMinimumWidth * 2 + workspaceGap
    readonly property int terminalTabMinimumWidth: 120
    readonly property int terminalTabMaximumWidth: 180
    readonly property int terminalToolbarHeight: 38
    readonly property int menuWidth: 180
    readonly property int menuItemHeight: 38
    readonly property int radiusControl: radiusSmall
    readonly property int radiusCard: radiusMedium
    readonly property int radiusConsole: radiusSmall
    readonly property int detailPanelPadding: 16
    readonly property int detailActionWidth: 94
    readonly property int detailRunWidth: 108
    readonly property int detailCompactWidth: 440
    readonly property int consoleHeaderHeight: 42
    readonly property int consoleFooterHeight: 28
    readonly property int consoleMaximumHeight: 348
    readonly property int consoleMinimumHeight: 152
    readonly property int detailFormReservedHeight: 380
    readonly property int detailFormMaximumVisibleHeight: 240
    readonly property int motionFast: 120
    readonly property int motionStandard: 180
    readonly property int motionDialog: 250
    readonly property int motionSpinner: 750
    readonly property list<real> motionEaseOut: [0.23, 1, 0.32, 1, 1, 1]
    readonly property list<real> motionEaseInOut: [0.77, 0, 0.175, 1, 1, 1]
    // The desktop supplies the live OS preference source; component tests can
    // supply an equivalent QObject without changing the animation settings.
    property var motionPreferences: typeof uiMotionPreferences !== "undefined" ? uiMotionPreferences : null
    readonly property bool reducedMotion: !!motionPreferences && motionPreferences.reducedMotion
    readonly property bool reducedTransparency: !!motionPreferences && motionPreferences.reducedTransparency === true
    readonly property real scriptCardScale: 5 / 7
    readonly property real floatingIdleOpacity: 0.55
}
