#include "system_tray.h"
#include "controllers/app_controller.h"

#include <QAction>
#include <QApplication>
#include <QDir>
#include <QFileInfo>
#include <QMenu>
#include <QShowEvent>
#include <QStyle>
#include <QStyleHints>
#include <QSystemTrayIcon>

#ifdef Q_OS_WIN
#include <windows.h>
#include <dwmapi.h>
#endif

namespace {
class RasterSurfaceScope {
public:
    RasterSurfaceScope() : m_previous(qgetenv("QT_QPA_DISABLE_REDIRECTION_SURFACE")),
        m_set(qEnvironmentVariableIsSet("QT_QPA_DISABLE_REDIRECTION_SURFACE")) {
        qunsetenv("QT_QPA_DISABLE_REDIRECTION_SURFACE");
    }
    ~RasterSurfaceScope() {
        if (m_set) qputenv("QT_QPA_DISABLE_REDIRECTION_SURFACE", m_previous);
    }
private:
    QByteArray m_previous;
    bool m_set;
};

class TrayMenu final : public QMenu {
public:
    explicit TrayMenu(const QString &title = {}, QWidget *parent = nullptr) : QMenu(title, parent) {
        setAttribute(Qt::WA_TranslucentBackground, false);
        refreshAppearance();
        connect(this, &QMenu::aboutToShow, this, &TrayMenu::refreshAppearance);
        RasterSurfaceScope scope;
        winId();
    }
    void setVisible(bool visible) override {
        if (!visible) { QMenu::setVisible(false); return; }
        RasterSurfaceScope scope;
#ifdef Q_OS_WIN
        if (GetWindowLongPtrW(reinterpret_cast<HWND>(winId()), GWL_EXSTYLE) & 0x00200000L)
            destroy();
#endif
        winId();
        QMenu::setVisible(true);
    }
protected:
    void showEvent(QShowEvent *event) override {
        QMenu::showEvent(event);
#ifdef Q_OS_WIN
        const HWND hwnd = reinterpret_cast<HWND>(winId());
        const int none = 1;
        DwmSetWindowAttribute(hwnd, 38, &none, sizeof(none));
        const int cornerPreference = 3; // DWMWCP_ROUNDSMALL
        DwmSetWindowAttribute(hwnd, 33, &cornerPreference, sizeof(cornerPreference));
        const BOOL immersiveDark = isDark() ? TRUE : FALSE;
        DwmSetWindowAttribute(hwnd, 20, &immersiveDark, sizeof(immersiveDark));
#endif
    }
private:
    bool isDark() const {
        const auto scheme = QGuiApplication::styleHints()->colorScheme();
        if (scheme != Qt::ColorScheme::Unknown)
            return scheme == Qt::ColorScheme::Dark;
        return QApplication::palette().color(QPalette::Window).lightness() < 128;
    }

    void refreshAppearance() {
        const bool dark = isDark();
        const QString sheet = QStringLiteral(
            "QMenu { background-color: %1; color: %2; border: 1px solid %3; padding: 4px; }"
            "QMenu::item { padding: 8px 28px 8px 16px; border-radius: 4px; }"
            "QMenu::item:selected { background-color: %4; }"
            "QMenu::item:disabled { color: %5; }"
            "QMenu::separator { height: 1px; background: %3; margin: 4px 8px; }")
            .arg(dark ? QStringLiteral("#242424") : QStringLiteral("#FAFAFA"),
                 dark ? QStringLiteral("#F5F5F5") : QStringLiteral("#202020"),
                 dark ? QStringLiteral("#414141") : QStringLiteral("#DEDEDE"),
                 dark ? QStringLiteral("#383838") : QStringLiteral("#E9E9E9"),
                 dark ? QStringLiteral("#8B8B8B") : QStringLiteral("#888888"));
        if (styleSheet() != sheet)
            setStyleSheet(sheet);
    }
};

QIcon loadIcon(QApplication *app) {
    QDir dir(QCoreApplication::applicationDirPath());
    do {
        const QString path = dir.filePath(QStringLiteral("resources/icons/app-icon.ico"));
        if (QFileInfo::exists(path)) {
            const QIcon icon(path);
            if (!icon.isNull()) return icon;
        }
    } while (dir.cdUp());
    return app->style()->standardIcon(QStyle::SP_ComputerIcon);
}
}

SystemTrayController::SystemTrayController(QApplication *app, QObject *parent)
    : QObject(parent), m_app(app), m_icon(loadIcon(app)),
      m_tray(new QSystemTrayIcon(m_icon, this)), m_menu(std::make_unique<TrayMenu>()),
      m_presetMenu(new TrayMenu(QStringLiteral("预置功能"), m_menu.get())),
      m_recentMenu(new TrayMenu(QStringLiteral("最近使用"), m_menu.get())),
      m_available(QSystemTrayIcon::isSystemTrayAvailable()) {
#ifdef Q_OS_WIN
    // Qt fade helpers allocate raster HWNDs outside the menu's lifetime.
    QApplication::setEffectEnabled(Qt::UI_AnimateMenu, false);
    QApplication::setEffectEnabled(Qt::UI_FadeMenu, false);
#endif
    m_tray->setToolTip(QStringLiteral("FastCmd"));
    m_menu->addAction(QStringLiteral("显示主界面"), this, &SystemTrayController::show_window);
    m_paletteAction = m_menu->addAction(QStringLiteral("自定义脚本"), this, &SystemTrayController::commandPaletteRequested);
    m_menu->addMenu(m_presetMenu);
    m_menu->addMenu(m_recentMenu);
    m_menu->addSeparator();
    m_menu->addAction(QStringLiteral("退出"), this, &SystemTrayController::quitApplication);
    connect(m_presetMenu, &QMenu::aboutToShow, this, [this] { buildMenu(true); });
    connect(m_recentMenu, &QMenu::aboutToShow, this, [this] { buildMenu(false); });
    m_tray->setContextMenu(m_menu.get());
    connect(m_tray, &QSystemTrayIcon::activated, this, [this](QSystemTrayIcon::ActivationReason reason) {
        if (reason == QSystemTrayIcon::Trigger || reason == QSystemTrayIcon::DoubleClick) show_window();
    });
    if (m_available) {
        m_app->setQuitOnLastWindowClosed(false);
        m_tray->show();
    }
}

SystemTrayController::~SystemTrayController() {
    m_tray->hide();
    m_tray->setContextMenu(nullptr);
}

void SystemTrayController::setAppController(AppController *controller) { m_controller = controller; }
void SystemTrayController::setMainWindow(QWindow *window) { m_window = window; }

void SystemTrayController::setPaletteShortcutHint(const QString &shortcut) {
    if (!m_paletteAction) return;
    const QString trimmed = shortcut.trimmed();
    m_paletteAction->setText(trimmed.isEmpty()
        ? QStringLiteral("自定义脚本")
        : QStringLiteral("自定义脚本 (%1)").arg(trimmed));
}

void SystemTrayController::show_window() {
    if (!m_window || m_quitting) return;
    m_window->setWindowStates(m_window->windowStates() & ~Qt::WindowMinimized);
    m_window->show();
    m_window->raise();
    m_window->requestActivate();
#ifdef Q_OS_WIN
    SetForegroundWindow(reinterpret_cast<HWND>(m_window->winId()));
#endif
}

void SystemTrayController::notify_hidden() {
    if (!m_available || m_notified || m_quitting) return;
    m_notified = true;
    m_tray->showMessage(QStringLiteral("FastCmd 已最小化到托盘"),
        QStringLiteral("右键托盘图标可直接使用预置功能，也可显示主界面或退出。"),
        QSystemTrayIcon::Information, 3000);
}

void SystemTrayController::quitApplication() {
    if (m_quitting) return;
    m_quitting = true;
    emit quittingChanged();
    m_tray->hide();
    if (m_window) m_window->close();
    QCoreApplication::quit();
}

void SystemTrayController::buildMenu(bool preset) {
    QMenu *menu = preset ? m_presetMenu : m_recentMenu;
    menu->clear();
    const QVariantList items = !m_controller ? QVariantList() :
        preset ? m_controller->presetMenuItems() : m_controller->recentMenuItems();
    for (const auto &item : items) {
        const QVariantMap data = item.toMap();
        const QString id = data.value(QStringLiteral("id"), data.value(QStringLiteral("toolId"))).toString();
        if (id.isEmpty()) continue;
        menu->addAction(data.value(QStringLiteral("title")).toString(), this, [this, id, preset] {
            if (!m_controller) return;
            if (preset) m_controller->openPresetToolFromTray(id);
            else m_controller->openRecentToolFromTray(id);
        });
    }
    if (menu->actions().isEmpty())
        menu->addAction(preset ? QStringLiteral("(暂无预置功能)") : QStringLiteral("(暂无最近使用)"))->setEnabled(false);
}

