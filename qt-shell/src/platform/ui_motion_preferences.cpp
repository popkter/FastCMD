#include "ui_motion_preferences.h"

#ifdef Q_OS_WIN
#include <windows.h>
#endif

UiMotionPreferences::UiMotionPreferences() {
    refresh();
}

bool UiMotionPreferences::nativeEventFilter(const QByteArray &eventType, void *message, qintptr *) {
#ifdef Q_OS_WIN
    if (eventType == "windows_generic_MSG" && static_cast<const MSG *>(message)->message == WM_SETTINGCHANGE)
        refresh();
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
#endif
}
