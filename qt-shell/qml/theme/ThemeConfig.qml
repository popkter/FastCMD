pragma Singleton
import QtQuick

// Reactive configuration store. The embedded defaults mirror material3.json.
QtObject {
    property var _snapshot: ({ themeId: "material3", darkMode: false, data: defaultConfig })
    readonly property string currentTheme: _snapshot.themeId
    readonly property var themeData: _snapshot.data
    // Keep legacy assignments writable without using them as a second source
    // of truth for the derived theme tokens.
    property bool darkMode: _snapshot.darkMode
    onDarkModeChanged: {
        if (_snapshot.darkMode !== darkMode)
            _snapshot = { themeId: _snapshot.themeId, darkMode: darkMode, data: _snapshot.data }
    }

    readonly property var defaultConfig: ({
        "name": "Material 3",
        "description": "Default PopTools v2 Material 3 blue theme",
        "supportsDarkMode": true,
        "supportsGlass": true,
        "colors": {
            "primary": "#1677FF",
            "primaryForeground": "#FFFFFF",
            "primaryHover": "#0868EA",
            "primaryContainer": "#E8F2FF",
            "primaryContainerHover": "#D8E9FF",
            "primaryText": "#0E6FEA",
            "secondary": "#536174",
            "secondaryForeground": "#FFFFFF",
            "secondaryHover": "#405064",
            "secondaryContainer": "#F1F4F8",
            "secondaryContainerHover": "#E7EBF1",
            "secondaryText": "#334155",
            "tertiary": "#8556D8",
            "tertiaryForeground": "#FFFFFF",
            "tertiaryHover": "#7145BE",
            "tertiaryContainer": "#F1E9FF",
            "tertiaryContainerHover": "#E7DAFF",
            "tertiaryText": "#6F42C1",
            "surface": "#F8FAFC",
            "chromeBackground": "#F7F8FA",
            "chromeForeground": "#27282E",
            "sidebar": "#F7F8FA",
            "workspaceBackground": "#FBFCFE",
            "navigationHover": "#E9EAEC",
            "navigationBorder": "#E0E5EB",
            "navigationActiveBorder": "#88BFFF",
            "navigationIcon": "#6C707E",
            "navigationActiveIcon": "#FFFFFF",
            "listSelected": "#E5F0FF",
            "listAlternate": "#FAFBFC",
            "inputBorder": "#A8CFFF",
            "terminalToolbar": "#FFFFFF",
            "terminalBackground": "#FFFFFF",
            "terminalForeground": "#0B0F17",
            "terminalMuted": "#7B8496",
            "terminalSelection": "#401677FF",
            "terminalTabSelected": "#E5F0FF",
            "terminalTabBorder": "#E1E5EA",
            "terminalTabText": "#404750",
            "terminalTabMuted": "#6B737D",
            "terminalTabAction": "#7A838D",
            "terminalTabHover": "#E8ECF1",
            "terminalTabDivider": "#D8DDE3",
            "terminalDropHighlight": "#331B78F2",
            "navigationSelected": "#3574F0",
            "surfaceContainerLow": "#FFFFFF",
            "surfaceContainer": "#F5F7FA",
            "surfaceContainerHigh": "#EDF1F5",
            "outline": "#D9DEE7",
            "outlineVariant": "#E0E4EA",
            "popupSurface": "#FFFFFF",
            "popupHover": "#F4F6F9",
            "popupSelected": "#E8F2FF",
            "popupShadow": "#290F172A",
            "dialogShadow": "#380F172A",
            "scrim": "#470F172A",
            "textPrimary": "#0B0F17",
            "textSecondary": "#7B8496",
            "success": "#29AF6F",
            "successForeground": "#FFFFFF",
            "successContainer": "#E8F8EF",
            "tealContainer": "#E8F8F7",
            "teal": "#159B95",
            "errorColor": "#E5484D",
            "errorContainer": "#FFF0F0",
            "middlePanel": "#FFFFFF",
            "consoleBackground": "#10151D",
            "consoleText": "#E5E7EB",
            "consoleMuted": "#728298",
            "consoleHeaderBackground": "#202731",
            "consoleTag": "#66AFFF",
            "consoleWarning": "#FFCE66",
            "consoleError": "#FF8585",
            "consoleDivider": "#E0E4EA",
            "buttonDefault": "#1677FF",
            "buttonHover": "#0868EA",
            "buttonPressed": "#005AC7",
            "buttonDisabled": "#EDF1F5",
            "inputDefault": "#FFFFFF",
            "inputHover": "#F5F7FA",
            "inputFocused": "#E8F2FF",
            "inputError": "#E5484D",
            "inputDisabled": "#F5F7FA",
            "cardDefault": "#FFFFFF",
            "cardHover": "#F5F7FA",
            "cardSelected": "#E8F2FF",
            "cardDisabled": "#EDF1F5",
            "borderColorDefault": "#D9DEE7",
            "borderColorHover": "#1677FF",
            "borderColorFocused": "#1677FF",
            "borderColorError": "#E5484D",
            "buttonShadow": "#0868EA",
            "buttonHighlight": "#00000000",
            "runtimeBadge": "#EFF4FC",
            "runtimeBadgeText": "#4D75A9",
            "dangerAction": "#33FF0000",
            "consoleBorder": "#25303D",
            "videoSurface": "#101217",
            "videoForeground": "#CCD3DD",
            "terminalSyntaxCommand": "#075FAF",
            "terminalSyntaxWarning": "#8A5900",
            "terminalSyntaxString": "#16723B",
            "terminalSyntaxSemantic": "#7145A5",
            "terminalSyntaxOperator": "#087773",
            "terminalSyntaxError": "#BA2828",
            "terminalHistorySelection": "#D6E8FF",
            "captionForeground": "#000000",
            "captionForegroundInactive": "#60000000",
            "captionForegroundDisabled": "#33000000",
            "captionHover": "#0A000000",
            "captionPressed": "#06000000",
            "captionHoverClassic": "#1A000000",
            "captionPressedClassic": "#33000000",
            "captionCloseHover": "#C42B1C",
            "captionClosePressed": "#E5C32B1B",
            "captionCloseHoverClassic": "#E81123",
            "captionClosePressedClassic": "#99E71022",
            "captionCloseForeground": "#FFFFFF",
            "glassPopupTint": "#A6B3C5",
            "glassPopupBackdrop": "#B6C2D2",
            "toggleThumb": "#FFFFFF"
        },
        "darkColors": {
            "primary": "#4090FF",
            "primaryForeground": "#FFFFFF",
            "primaryHover": "#66A5FF",
            "primaryContainer": "#16365F",
            "primaryContainerHover": "#1E477B",
            "primaryText": "#79B2FF",
            "secondary": "#AAB6C8",
            "secondaryForeground": "#FFFFFF",
            "secondaryHover": "#C3CDDB",
            "secondaryContainer": "#2A3442",
            "secondaryContainerHover": "#344152",
            "secondaryText": "#D7DEE8",
            "tertiary": "#C29BFF",
            "tertiaryForeground": "#FFFFFF",
            "tertiaryHover": "#D1B4FF",
            "tertiaryContainer": "#3B2858",
            "tertiaryContainerHover": "#4A326E",
            "tertiaryText": "#E3D2FF",
            "surface": "#11161E",
            "chromeBackground": "#2B2D30",
            "chromeForeground": "#DFE1E5",
            "sidebar": "#2B2D30",
            "workspaceBackground": "#11161E",
            "navigationHover": "#393B40",
            "navigationBorder": "#303B4B",
            "navigationActiveBorder": "#4090FF",
            "navigationIcon": "#CED0D6",
            "navigationActiveIcon": "#FFFFFF",
            "listSelected": "#16365F",
            "listAlternate": "#00000000",
            "inputBorder": "#435064",
            "terminalToolbar": "#11161E",
            "terminalBackground": "#171C24",
            "terminalForeground": "#E5E7EB",
            "terminalMuted": "#728298",
            "terminalSelection": "#6066C880",
            "terminalTabSelected": "#43546A",
            "terminalTabBorder": "#647D9B",
            "terminalTabText": "#F3F6FA",
            "terminalTabMuted": "#93A0B3",
            "terminalTabAction": "#C3CDDA",
            "terminalTabHover": "#39424F",
            "terminalTabDivider": "#303B4B",
            "terminalDropHighlight": "#331B78F2",
            "navigationSelected": "#3574F0",
            "surfaceContainerLow": "#171E28",
            "surfaceContainer": "#1D2530",
            "surfaceContainerHigh": "#26313F",
            "outline": "#435064",
            "outlineVariant": "#303B4B",
            "popupSurface": "#1B232E",
            "popupHover": "#26313F",
            "popupSelected": "#173A66",
            "popupShadow": "#99000000",
            "dialogShadow": "#B3000000",
            "scrim": "#8F070B12",
            "textPrimary": "#F3F6FA",
            "textSecondary": "#93A0B3",
            "success": "#5FD49A",
            "successForeground": "#071D13",
            "successContainer": "#123D2A",
            "tealContainer": "#123A3B",
            "teal": "#63D7D2",
            "errorColor": "#FF8D87",
            "errorContainer": "#4C2225",
            "middlePanel": "#171E28",
            "consoleBackground": "#10151D",
            "consoleText": "#E5E7EB",
            "consoleMuted": "#728298",
            "consoleHeaderBackground": "#202731",
            "consoleTag": "#66AFFF",
            "consoleWarning": "#FFCE66",
            "consoleError": "#FF8585",
            "consoleDivider": "#303B4B",
            "buttonDefault": "#4090FF",
            "buttonHover": "#66A5FF",
            "buttonPressed": "#2578E8",
            "buttonDisabled": "#26313F",
            "inputDefault": "#171E28",
            "inputHover": "#1D2530",
            "inputFocused": "#16365F",
            "inputError": "#FF8D87",
            "inputDisabled": "#1D2530",
            "cardDefault": "#171E28",
            "cardHover": "#1D2530",
            "cardSelected": "#16365F",
            "cardDisabled": "#26313F",
            "borderColorDefault": "#435064",
            "borderColorHover": "#4090FF",
            "borderColorFocused": "#4090FF",
            "borderColorError": "#FF8D87",
            "buttonShadow": "#66A5FF",
            "buttonHighlight": "#00000000",
            "runtimeBadge": "#16365F",
            "runtimeBadgeText": "#79B2FF",
            "dangerAction": "#4C2225",
            "consoleBorder": "#2A3442",
            "videoSurface": "#101217",
            "videoForeground": "#CCD3DD",
            "terminalSyntaxCommand": "#8CC8FF",
            "terminalSyntaxWarning": "#FFD166",
            "terminalSyntaxString": "#9BE3B1",
            "terminalSyntaxSemantic": "#D7B5FF",
            "terminalSyntaxOperator": "#80DED9",
            "terminalSyntaxError": "#FF9B93",
            "terminalHistorySelection": "#30445E",
            "captionForeground": "#FFFFFF",
            "captionForegroundInactive": "#60FFFFFF",
            "captionForegroundDisabled": "#33FFFFFF",
            "captionHover": "#0FFFFFFF",
            "captionPressed": "#0BFEFEFE",
            "captionHoverClassic": "#1AFEFEFE",
            "captionPressedClassic": "#33FFFFFF",
            "captionCloseHover": "#C42B1C",
            "captionClosePressed": "#E5C32B1B",
            "captionCloseHoverClassic": "#E81123",
            "captionClosePressedClassic": "#99E71022",
            "captionCloseForeground": "#FFFFFF",
            "glassPopupTint": "#A6B3C5",
            "glassPopupBackdrop": "#B6C2D2",
            "toggleThumb": "#FFFFFF"
        },
        "radius": {
            "none": 0,
            "extraSmall": 4,
            "tiny": 4,
            "small": 8,
            "medium": 12,
            "large": 16,
            "extraLarge": 20,
            "xlarge": 20,
            "full": 9999
        },
        "font": {
            "family": "Segoe UI, Roboto, Helvetica, Arial, sans-serif",
            "display": 40,
            "pageTitle": 30,
            "titleLarge": 22,
            "dialogTitle": 24,
            "sectionTitle": 19,
            "componentTitle": 15,
            "button": 14,
            "body": 14,
            "label": 13,
            "supporting": 13,
            "code": 13,
            "caption": 12,
            "micro": 10,
            "small": 11,
            "titleSmall": 16,
            "detailTitle": 24,
            "dialogDescription": 18,
            "pageDescription": 15
        },
        "material": {},
        "buttonStates": {
            "default": "#1677FF",
            "hover": "#0868EA",
            "pressed": "#005AC7",
            "disabled": "#EDF1F5"
        },
        "inputStates": {
            "default": "#FFFFFF",
            "hover": "#F5F7FA",
            "focused": "#E8F2FF",
            "error": "#E5484D",
            "disabled": "#F5F7FA"
        },
        "cardStates": {
            "default": "#FFFFFF",
            "hover": "#F5F7FA",
            "selected": "#E8F2FF",
            "disabled": "#EDF1F5"
        }
    })
    readonly property bool supportsDarkMode: _snapshot.data.supportsDarkMode !== false
    readonly property bool supportsGlass: allowsGlass(_snapshot)
    readonly property bool effectiveDarkMode: usesDarkPalette(_snapshot)
    readonly property var defaultPalette: usesDarkPalette(_snapshot) ? defaultConfig.darkColors : defaultConfig.colors
    readonly property var activePalette: {
        const dark = usesDarkPalette(_snapshot)
        const palette = dark ? _snapshot.data.darkColors : _snapshot.data.colors
        return isObject(palette) ? palette : (dark ? defaultConfig.darkColors : defaultConfig.colors)
    }
    readonly property var activeRadius: isObject(_snapshot.data.radius) ? _snapshot.data.radius : defaultConfig.radius
    readonly property var activeFont: isObject(_snapshot.data.font) ? _snapshot.data.font : defaultConfig.font
    readonly property var activeMaterial: isObject(_snapshot.data.material) ? _snapshot.data.material : ({})
    readonly property bool glassMode: allowsGlass(_snapshot) &&
        (_snapshot.themeId === "glass" || (isObject(_snapshot.data.material) && Boolean(_snapshot.data.material.enabled)))

    function allowsGlass(snapshot) {
        return typeof snapshot.data.supportsGlass === "boolean" ? snapshot.data.supportsGlass
            : (snapshot.themeId === "material3" || snapshot.themeId === "glass")
    }

    function usesDarkPalette(snapshot) {
        return snapshot.data.supportsDarkMode !== false && snapshot.darkMode
    }

    function isObject(value) {
        return value !== null && typeof value === "object" && !Array.isArray(value)
    }

    function colorToken(name, fallback) {
        const value = activePalette[name]
        return typeof value === "string" && /^#[0-9a-fA-F]{6}([0-9a-fA-F]{2})?$/.test(value)
            ? value : fallback
    }

    function radiusToken(name, fallback) {
        const aliases = { extraSmall: "tiny", tiny: "extraSmall",
                          extraLarge: "xlarge", xlarge: "extraLarge" }
        let value = activeRadius[name]
        if (!(typeof value === "number" && isFinite(value) && value >= 0))
            value = activeRadius[aliases[name]]
        return typeof value === "number" && isFinite(value) && value >= 0 ? value : fallback
    }

    function fontToken(name, fallback) {
        const value = activeFont[name]
        if (name === "family")
            return typeof value === "string" && value.length > 0 ? value : fallback
        return typeof value === "number" && isFinite(value) && value > 0 ? value : fallback
    }

    function applyTheme(themeId, isDark, configObj) {
        // The catalog validates complete presets; permit partial configurations
        // here so missing optional sections/tokens can inherit sensible defaults.
        const valid = isObject(configObj) &&
            (isObject(configObj.colors) || isObject(configObj.darkColors))
        const nextDark = Boolean(isDark)
        _snapshot = {
            themeId: valid && themeId ? themeId : "material3",
            darkMode: nextDark,
            data: valid ? configObj : defaultConfig
        }
        if (darkMode !== nextDark)
            darkMode = nextDark
        return valid
    }

    function applyThemeJson(themeId, isDark, rawJson) {
        let config = null
        try {
            config = JSON.parse(rawJson)
        } catch (error) {
            // Empty or malformed input must not leave the previous theme active.
        }
        return applyTheme(themeId, isDark, config)
    }

    function resetToDefault(isDark) {
        applyTheme("material3", isDark, defaultConfig)
    }
}
