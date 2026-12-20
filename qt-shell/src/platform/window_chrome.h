#pragma once

#include <QAbstractNativeEventFilter>
#include <QColor>
#include <QObject>
#include <QPointer>
#include <QTimer>
#include <QWindow>

class WindowChromeController : public QObject, public QAbstractNativeEventFilter {
    Q_OBJECT
    Q_PROPERTY(bool altHeld READ altHeld NOTIFY altHeldChanged)
    Q_PROPERTY(bool ctrlHeld READ ctrlHeld NOTIFY ctrlHeldChanged)
public:
    explicit WindowChromeController(QWindow *window, QObject *parent = nullptr);
    ~WindowChromeController() override;
    Q_INVOKABLE void captionCommand(int index);
    Q_INVOKABLE void windowCommand(const QString &command);
    static void applyTitleBarTheme(QWindow *window, bool dark, QColor bg);
    void setDarkTheme(bool dark);
    bool altHeld() const { return m_altHeld; }
    bool ctrlHeld() const { return m_ctrlHeld; }

    bool nativeEventFilter(const QByteArray &eventType, void *message, qintptr *result) override;
    // Used by the HWND subclass, before Qt handles non-client input.
    bool handleNativeMessage(void *message, qintptr *result);

public slots:
    void syncTitleBarTheme();

signals:
    void systemMenuRequested(qreal x, qreal y, bool fromPointer);
    void altHeldChanged();
    void ctrlHeldChanged();

protected:
    bool eventFilter(QObject *watched, QEvent *event) override;

private:
    void setAltHeld(bool held);
    void setCtrlHeld(bool held);
    void clearHeldModifiers();
    void updateReleaseCheck();
    void attachNative();
    void detachNative();
    void synchronize();
    void resetButtons();
    void extendFrame();
    int hitTest(int x, int y) const;
    void requestMenu(int x, int y, bool fromPointer);
    QPointer<QWindow> m_window;
    quintptr m_hwnd = 0;
    int m_pressed = -1;
    bool m_dark = false;
    bool m_card = false;
    bool m_altHeld = false;
    bool m_ctrlHeld = false;
    QTimer m_releaseCheck;
    bool m_subclassed = false;
};

