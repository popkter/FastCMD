#include "ui_motion_preferences.h"

#ifdef Q_OS_WIN
#include <windows.h>
#endif

UiMotionPreferences::UiMotionPreferences() {
    refresh();
}

bool UiMotionPreferences::nativeEventFilter(const QByteArray &eventType, void *message, qintptr *) {
#ifdef Q_OS_WIN
    if (eventType == "windows_generic_MSG") {
        const auto type = static_cast<const MSG *>(message)->message;
        if (type == WM_SETTINGCHANGE || type == WM_THEMECHANGED || type == WM_ACTIVATEAPP)
            refresh();
    }
#else
    Q_UNUSED(eventType);
    Q_UNUSED(message);
#endif
    return false;
}

void UiMotionPreferences::refresh() {
#ifdef Q_OS_WIN
    BOOL animationsEnabled = TRUE;
    if (SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &animationsEnabled, 0)
            && reducedMotion_ != (animationsEnabled == FALSE)) {
        reducedMotion_ = (animationsEnabled == FALSE);
        emit reducedMotionChanged();
    }

    HIGHCONTRASTW highContrast{};
    highContrast.cbSize = sizeof(highContrast);
    const bool contrastTheme = SystemParametersInfoW(SPI_GETHIGHCONTRAST, highContrast.cbSize,
                                                     &highContrast, 0)
        && (highContrast.dwFlags & HCF_HIGHCONTRASTON);
    DWORD transparency = 1;
    DWORD valueSize = sizeof(transparency);
    const bool transparencyDisabled = RegGetValueW(HKEY_CURRENT_USER,
        L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
        L"EnableTransparency", RRF_RT_REG_DWORD, nullptr, &transparency, &valueSize) == ERROR_SUCCESS
        && transparency == 0;
    const bool reduceTransparency = contrastTheme || transparencyDisabled;
    if (reducedTransparency_ != reduceTransparency) {
        reducedTransparency_ = reduceTransparency;
        emit reducedTransparencyChanged();
    }
#endif
}
