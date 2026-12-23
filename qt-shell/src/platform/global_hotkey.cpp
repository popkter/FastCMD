#include "global_hotkey.h"

#include <QGuiApplication>
#include <QStringList>

#ifdef Q_OS_WIN
#include <windows.h>
#endif

namespace {
// Two IDs allow a candidate to be reserved while the old chord stays live.
constexpr int kHotkeyId = 0x4643;
constexpr int kAlternateHotkeyId = 0x4644;

// Win32 modifier flag constants (identical on the ABI level on every Windows
// version; spelled out so the parser also compiles off Windows).
constexpr unsigned int kModAlt = 0x0001;
constexpr unsigned int kModControl = 0x0002;
constexpr unsigned int kModShift = 0x0004;
constexpr unsigned int kModWin = 0x0008;
constexpr unsigned int kModNoRepeat = 0x4000;

struct NamedKey {
    const char *name;
    unsigned int vk;
};
// Virtual-key codes for the primary keys accepted by normalize_global_hotkey.
const NamedKey kNamedKeys[] = {
    {"Space", 0x20}, {"Tab", 0x09}, {"Enter", 0x0D},
    {"Backquote", 0xC0}, {"Minus", 0xBD}, {"Equal", 0xBB},
    {"BracketLeft", 0xDB}, {"BracketRight", 0xDD}, {"Backslash", 0xDC},
    {"Semicolon", 0xBA}, {"Quote", 0xDE}, {"Comma", 0xBC},
    {"Period", 0xBE}, {"Slash", 0xBF},
    {"Insert", 0x2D}, {"Delete", 0x2E}, {"Home", 0x24}, {"End", 0x23},
    {"PageUp", 0x21}, {"PageDown", 0x22},
    {"Up", 0x26}, {"Down", 0x28}, {"Left", 0x25}, {"Right", 0x27},
};

bool keyTokenToVk(const QString &token, unsigned int *vk) {
    if (token.size() == 1) {
        const ushort code = token.at(0).toUpper().unicode();
        if ((code >= 'A' && code <= 'Z') || (code >= '0' && code <= '9')) {
            *vk = code;
            return true;
        }
    }
    for (const auto &named : kNamedKeys) {
        if (token.compare(QLatin1String(named.name), Qt::CaseInsensitive) == 0) {
            *vk = named.vk;
            return true;
        }
    }
    if (token.size() >= 2 && token.at(0).toUpper() == QLatin1Char('F')) {
        bool ok = false;
        const int number = token.mid(1).toInt(&ok);
        if (ok && number >= 1 && number <= 24) {
            *vk = 0x70 + static_cast<unsigned int>(number - 1); // VK_F1 (0x70) .. VK_F24
            return true;
        }
    }
    return false;
}

// Offscreen tests must never touch the developer's live desktop: a running
// FastCmd instance may already own the very hotkey under test.
bool simulatedPlatform() {
    return !qGuiApp || QGuiApplication::platformName() == QStringLiteral("offscreen");
}
} // namespace

GlobalHotkeyManager::GlobalHotkeyManager(QObject *parent)
    : QObject(parent), QAbstractNativeEventFilter() {}

GlobalHotkeyManager::~GlobalHotkeyManager() { shutdown(); }

bool GlobalHotkeyManager::parseHotkey(const QString &hotkey, unsigned int *modifiers, unsigned int *vk) {
    if (modifiers) *modifiers = 0;
    if (vk) *vk = 0;
    if (hotkey.trimmed().isEmpty()) return false;
    unsigned int parsedModifiers = 0;
    unsigned int parsedVk = 0;
    bool hasPrimary = false;
    const auto tokens = hotkey.split(QLatin1Char('+'));
    for (auto token : tokens) {
        token = token.trimmed();
        if (token.isEmpty()) return false;
        const auto lower = token.toLower();
        if (lower == QStringLiteral("ctrl") || lower == QStringLiteral("control")) {
            parsedModifiers |= kModControl;
            continue;
        }
        if (lower == QStringLiteral("alt")) {
            parsedModifiers |= kModAlt;
            continue;
        }
        if (lower == QStringLiteral("shift")) {
            parsedModifiers |= kModShift;
            continue;
        }
        if (lower == QStringLiteral("win") || lower == QStringLiteral("meta") ||
            lower == QStringLiteral("super")) {
            parsedModifiers |= kModWin;
            continue;
        }
        if (hasPrimary) return false; // more than one primary key
        if (!keyTokenToVk(token, &parsedVk)) return false;
        hasPrimary = true;
    }
    if (!hasPrimary) return false; // modifier-only chord
    if (modifiers) *modifiers = parsedModifiers;
    if (vk) *vk = parsedVk;
    return true;
}

QString GlobalHotkeyManager::formatKeyEvent(int qtKey, Qt::KeyboardModifiers modifiers) {
    const auto key = static_cast<Qt::Key>(qtKey);
    switch (key) {
    case Qt::Key_Control: case Qt::Key_Shift: case Qt::Key_Alt: case Qt::Key_Meta:
    case Qt::Key_unknown: case Qt::Key_Escape:
        return {};
    default:
        break;
    }
    if (modifiers == Qt::NoModifier) return {};
    QString primary;
    if (key >= Qt::Key_A && key <= Qt::Key_Z) {
        primary = QLatin1Char(static_cast<char>('A' + (key - Qt::Key_A)));
    } else if (key >= Qt::Key_0 && key <= Qt::Key_9) {
        primary = QLatin1Char(static_cast<char>('0' + (key - Qt::Key_0)));
    } else if ((key >= Qt::Key_F1 && key <= Qt::Key_F12) ||
               (key >= Qt::Key_F13 && key <= Qt::Key_F24)) {
        const int number = key <= Qt::Key_F12 ? key - Qt::Key_F1 + 1 : key - Qt::Key_F13 + 13;
        primary = QStringLiteral("F") + QString::number(number);
    } else {
        switch (key) {
        case Qt::Key_Space: primary = QStringLiteral("Space"); break;
        case Qt::Key_Tab: primary = QStringLiteral("Tab"); break;
        case Qt::Key_Return: case Qt::Key_Enter: primary = QStringLiteral("Enter"); break;
        case Qt::Key_QuoteLeft: primary = QStringLiteral("Backquote"); break;
        case Qt::Key_Minus: primary = QStringLiteral("Minus"); break;
        case Qt::Key_Equal: primary = QStringLiteral("Equal"); break;
        case Qt::Key_BracketLeft: primary = QStringLiteral("BracketLeft"); break;
        case Qt::Key_BracketRight: primary = QStringLiteral("BracketRight"); break;
        case Qt::Key_Backslash: primary = QStringLiteral("Backslash"); break;
        case Qt::Key_Semicolon: primary = QStringLiteral("Semicolon"); break;
        case Qt::Key_Apostrophe: primary = QStringLiteral("Quote"); break;
        case Qt::Key_Comma: primary = QStringLiteral("Comma"); break;
        case Qt::Key_Period: primary = QStringLiteral("Period"); break;
        case Qt::Key_Slash: primary = QStringLiteral("Slash"); break;
        case Qt::Key_Insert: primary = QStringLiteral("Insert"); break;
        case Qt::Key_Delete: primary = QStringLiteral("Delete"); break;
        case Qt::Key_Home: primary = QStringLiteral("Home"); break;
        case Qt::Key_End: primary = QStringLiteral("End"); break;
        case Qt::Key_PageUp: primary = QStringLiteral("PageUp"); break;
        case Qt::Key_PageDown: primary = QStringLiteral("PageDown"); break;
        case Qt::Key_Up: primary = QStringLiteral("Up"); break;
        case Qt::Key_Down: primary = QStringLiteral("Down"); break;
        case Qt::Key_Left: primary = QStringLiteral("Left"); break;
        case Qt::Key_Right: primary = QStringLiteral("Right"); break;
        default: return {};
        }
    }
    QStringList parts;
    if (modifiers & Qt::ControlModifier) parts << QStringLiteral("Ctrl");
    if (modifiers & Qt::AltModifier) parts << QStringLiteral("Alt");
    if (modifiers & Qt::ShiftModifier) parts << QStringLiteral("Shift");
    if (modifiers & Qt::MetaModifier) parts << QStringLiteral("Win");
    parts << primary;
    return parts.join(QLatin1Char('+'));
}

bool GlobalHotkeyManager::applyBinding(bool enabled, const QString &hotkey,
                                       const std::function<bool()> &persist) {
    if (m_stopped) return false;
    m_lastError.clear();
    const QString trimmed = hotkey.trimmed();
    if (!enabled || trimmed.isEmpty()) {
        if (persist && !persist()) return false;
        unregisterCurrent();
        m_enabled = false;
        m_hotkey = trimmed;
        m_registered = false;
        m_conflict = false;
        m_statusText = QStringLiteral("已关闭");
        emit stateChanged();
        return true;
    }
    // Parse BEFORE touching the existing registration: an invalid chord must
    // never evict the currently working hotkey.
    unsigned int modifiers = 0, vk = 0;
    if (!parseHotkey(trimmed, &modifiers, &vk)) {
        m_lastError = QStringLiteral("快捷键无效");
        if (!m_registered) {
            m_statusText = m_lastError;
            emit stateChanged();
        }
        return false;
    }
    const bool alreadyActive = m_registered && m_hotkey == trimmed;
    if (alreadyActive && !persist) return true;
    // Keep the old registration until both the candidate and its config are
    // ready. Releasing and re-registering it on rollback would race other apps.
    const int candidateId = m_activeId == kHotkeyId ? kAlternateHotkeyId : kHotkeyId;
    if (!alreadyActive) {
        bool registered = !m_simulateConflict;
        bool conflict = m_simulateConflict;
#ifdef Q_OS_WIN
        if (!simulatedPlatform()) {
            registered = RegisterHotKey(nullptr, candidateId, modifiers | kModNoRepeat, vk);
            conflict = !registered && GetLastError() == ERROR_HOTKEY_ALREADY_REGISTERED;
        }
#endif
        if (!registered) {
            m_lastError = conflict ? QStringLiteral("已被其他程序占用，请更换快捷键")
                                   : QStringLiteral("快捷键注册失败");
            // On startup the binding already exists in the configuration.
            // A rejected settings edit, however, leaves the old state intact.
            if (!persist && !m_registered) {
                m_enabled = true;
                m_hotkey = trimmed;
                m_conflict = conflict;
                m_statusText = m_lastError;
                emit stateChanged();
            }
            return false;
        }
    }
    if (persist && !persist()) {
#ifdef Q_OS_WIN
        if (!alreadyActive && !simulatedPlatform())
            UnregisterHotKey(nullptr, candidateId);
#endif
        return false;
    }
    if (!alreadyActive) {
        unregisterCurrent();
        m_activeId = candidateId;
    }
    m_enabled = true;
    m_hotkey = trimmed;
    m_registered = true;
    m_conflict = false;
    m_suspended = false;
    m_statusText = QStringLiteral("已生效");
    emit stateChanged();
    return true;
}

void GlobalHotkeyManager::setSuspended(bool suspended) {
    if (m_suspended == suspended || m_stopped) return;
    if (suspended) {
        // Temporarily release the OS registration WITHOUT clearing the
        // logical binding: key recording in Settings must observe the raw
        // key press instead of Windows swallowing it as WM_HOTKEY.
        m_suspended = true;
        if (m_registered) unregisterCurrent();
        return;
    }
    m_suspended = false;
    if (m_enabled && !m_hotkey.isEmpty()) applyBinding(m_enabled, m_hotkey);
}

bool GlobalHotkeyManager::unregisterCurrent() {
#ifdef Q_OS_WIN
    if (!m_registered) return true;
    m_registered = false;
    if (simulatedPlatform()) return true;
    return UnregisterHotKey(nullptr, m_activeId);
#else
    m_registered = false;
    return true;
#endif
}

void GlobalHotkeyManager::shutdown() {
    if (m_stopped) return;
    unregisterCurrent();
    m_stopped = true;
    m_enabled = false;
    m_registered = false;
    m_conflict = false;
    m_statusText = QStringLiteral("已关闭");
    emit stateChanged();
}

bool GlobalHotkeyManager::nativeEventFilter(const QByteArray &eventType, void *message, qintptr *result) {
    Q_UNUSED(result);
#ifdef Q_OS_WIN
    if (eventType == QByteArrayLiteral("windows_generic_MSG") ||
        eventType == QByteArrayLiteral("windows_dispatcher_MSG")) {
        const auto *msg = static_cast<const MSG *>(message);
        if (m_registered && !m_suspended && msg->message == WM_HOTKEY
                && static_cast<int>(msg->wParam) == m_activeId) {
            emit triggered();
            return true;
        }
    }
#else
    Q_UNUSED(eventType);
    Q_UNUSED(message);
#endif
    return false;
}
