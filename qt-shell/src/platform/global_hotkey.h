#pragma once

#include <QAbstractNativeEventFilter>
#include <QObject>
#include <QString>
#include <functional>

// Owns the Win32 global hotkey binding for the command palette. The binding is
// described by the canonical chord string produced by
// `fastcmd_domain::normalize_global_hotkey` (for example "Ctrl+Alt+K").
// Registration failures surface through the `conflict` and `statusText`
// properties; WM_HOTKEY messages arriving through the native event filter
// emit `triggered()`.
class GlobalHotkeyManager final : public QObject, public QAbstractNativeEventFilter {
    Q_OBJECT
    Q_PROPERTY(bool enabled READ enabled NOTIFY stateChanged)
    Q_PROPERTY(QString hotkey READ hotkey NOTIFY stateChanged)
    Q_PROPERTY(bool registered READ registered NOTIFY stateChanged)
    Q_PROPERTY(bool conflict READ conflict NOTIFY stateChanged)
    Q_PROPERTY(QString statusText READ statusText NOTIFY stateChanged)
public:
    explicit GlobalHotkeyManager(QObject *parent = nullptr);
    ~GlobalHotkeyManager() override;

    bool enabled() const { return m_enabled; }
    QString hotkey() const { return m_hotkey; }
    bool registered() const { return m_registered; }
    bool conflict() const { return m_conflict; }
    QString statusText() const { return m_statusText; }
    QString lastError() const { return m_lastError; }

    // When activating a new chord, reserve it before running the synchronous
    // save. A failed save releases only the reservation.
    bool applyBinding(bool enabled, const QString &hotkey,
                      const std::function<bool()> &persist = {});
    void shutdown();

    // Temporarily suspends the OS registration (without dropping the logical
    // binding) while Settings records a new chord: Windows would otherwise
    // swallow the registered hotkey as WM_HOTKEY before the key recorder
    // sees the raw key press.
    void setSuspended(bool suspended);

    // Test hook: makes the simulated offscreen platform fail the next
    // registration attempts with ERROR_HOTKEY_ALREADY_REGISTERED.
    void setSimulatedConflictForTesting(bool conflict) { m_simulateConflict = conflict; }

    // Parses a canonical hotkey string ("Ctrl+Alt+K") into Win32 modifier
    // flags (without MOD_NOREPEAT) and a virtual-key code. Accepts the same
    // token spellings as the Rust normalizer, case-insensitively.
    static bool parseHotkey(const QString &hotkey, unsigned int *modifiers, unsigned int *vk);

    // Converts a Qt key press (from a QML key recorder) into the canonical
    // hotkey string. Returns an empty string when no modifier is held or the
    // key is a modifier, unknown, or Escape.
    static QString formatKeyEvent(int qtKey, Qt::KeyboardModifiers modifiers);

    bool nativeEventFilter(const QByteArray &eventType, void *message, qintptr *result) override;

signals:
    void stateChanged();
    void triggered();

private:
    bool unregisterCurrent();

    QString m_hotkey;
    QString m_statusText = QStringLiteral("已关闭");
    QString m_lastError;
    int m_activeId = 0;
    bool m_enabled = false;
    bool m_registered = false;
    bool m_conflict = false;
    bool m_stopped = false;
    bool m_suspended = false;
    bool m_simulateConflict = false;
};
