#pragma once

#include <QIcon>
#include <QObject>
#include <QPointer>
#include <QWindow>
#include <memory>

class QApplication;
class AppController;
class QMenu;
class QSystemTrayIcon;

class SystemTrayController : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool available READ available CONSTANT)
    Q_PROPERTY(bool quitting READ quitting NOTIFY quittingChanged)
public:
    explicit SystemTrayController(QApplication *app, QObject *parent = nullptr);
    ~SystemTrayController() override;
    QIcon icon() const { return m_icon; }
    bool available() const { return m_available; }
    bool quitting() const { return m_quitting; }
    void setAppController(AppController *controller);
    void setMainWindow(QWindow *window);
    Q_INVOKABLE void quitApplication();
    Q_INVOKABLE void quit_application() { quitApplication(); }
    Q_INVOKABLE void notify_hidden();
    Q_INVOKABLE void show_window();

signals:
    void quittingChanged();

private:
    void buildMenu(bool preset);
    QApplication *m_app;
    QPointer<AppController> m_controller;
    QPointer<QWindow> m_window;
    QIcon m_icon;
    QSystemTrayIcon *m_tray;
    std::unique_ptr<QMenu> m_menu;
    QMenu *m_presetMenu;
    QMenu *m_recentMenu;
    bool m_available = false;
    bool m_quitting = false;
    bool m_notified = false;
};
