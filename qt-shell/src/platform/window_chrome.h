#pragma once

#include <QAbstractNativeEventFilter>
#include <QColor>
#include <QObject>
#include <QPointer>
#include <QWindow>

class WindowChromeController : public QObject, public QAbstractNativeEventFilter {
    Q_OBJECT
public:
    explicit WindowChromeController(QWindow *window, QObject *parent = nullptr);
    ~WindowChromeController() override;
    Q_INVOKABLE void captionCommand(int index);
    Q_INVOKABLE void windowCommand(const QString &command);
    static void applyTitleBarTheme(QWindow *window, bool dark, QColor bg);
    void setDarkTheme(bool dark);

    bool nativeEventFilter(const QByteArray &eventType, void *message, qintptr *result) override;
    // Used by the HWND subclass, before Qt handles non-client input.
    bool handleNativeMessage(void *message, qintptr *result);

public slots:
    void syncTitleBarTheme();

signals:
    void systemMenuRequested(qreal x, qreal y, bool fromPointer);

protected:
    bool eventFilter(QObject *watched, QEvent *event) override;

private:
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
    bool m_subclassed = false;
};

