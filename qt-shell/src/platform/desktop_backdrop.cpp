#include "desktop_backdrop.h"
#include "window_chrome.h"

#include <QEvent>
#include <QMargins>
#include <QtAlgorithms>
#include <QOperatingSystemVersion>
#include <QQuickWindow>
#include <QTimer>
#include <QVariant>

#ifdef Q_OS_WIN
#include <windows.h>
#include <dwmapi.h>
#endif

namespace {
bool direct3DBackend() {
    const QByteArray backend = qgetenv("QSG_RHI_BACKEND");
    return qgetenv("QT_QUICK_BACKEND") != "software" &&
        (backend.isEmpty() || backend == "d3d11" || backend == "d3d12");
}
}

SystemBackdropController::SystemBackdropController(QObject *parent) : QObject(parent) {
#ifdef Q_OS_WIN
    m_supported = QOperatingSystemVersion::current().microVersion() >= 22621;
#endif
}

SystemBackdropController::~SystemBackdropController() { shutdown(); }

void SystemBackdropController::prepareSystemBackdrops() {
#ifdef Q_OS_WIN
    QQuickWindow::setDefaultAlphaBuffer(true);
    if (direct3DBackend() && !qEnvironmentVariableIsSet("QT_QPA_DISABLE_REDIRECTION_SURFACE"))
        qputenv("QT_QPA_DISABLE_REDIRECTION_SURFACE", "1");
#endif
}

bool SystemBackdropController::cardFramesSupported() const {
    return supported() && direct3DBackend();
}

void SystemBackdropController::observe(QWindow *window) {
    if (m_observed.contains(window)) return;
    m_observed.insert(window, window);
    window->installEventFilter(this);
    if (auto *quick = qobject_cast<QQuickWindow *>(window))
        connect(quick, &QQuickWindow::colorChanged, this, &SystemBackdropController::scheduleReapply);
    connect(window, &QObject::destroyed, this, [this, window] {
        m_targets.remove(window);
        m_observed.remove(window);
        delete m_cards.take(window);
    });
}

void SystemBackdropController::prepareCardWindow(QObject *object) {
    auto *window = qobject_cast<QWindow *>(object);
    if (!window || !cardFramesSupported() || m_stopped) return;
    if (window->property("nativeCardFrame").toBool()) {
        if (!m_cards.contains(window)) {
            observe(window);
            m_cards.insert(window, new WindowChromeController(window, this));
        }
    } else if (auto *chrome = m_cards.take(window)) {
        release(window);
        delete chrome;
        window->setProperty("_q_windowsCustomMargins", QVariant::fromValue(QMargins()));
    }
}

QString SystemBackdropController::apply(QWindow *window, bool enabled, bool dark) const {
#ifdef Q_OS_WIN
    const auto hwnd = reinterpret_cast<HWND>(window->winId());
    const BOOL theme = dark ? TRUE : FALSE;
    DwmSetWindowAttribute(hwnd, 20, &theme, sizeof(theme));
    // DWMSBT_TRANSIENTWINDOW = Desktop Acrylic (LiquidGlass).
    // DWMSBT_NONE restores normal compositor painting.
    int kind = enabled ? 3 : 1;
    const HRESULT typeResult = DwmSetWindowAttribute(hwnd, 38, &kind, sizeof(kind));
    if (FAILED(typeResult))
        return QStringLiteral("系统 Acrylic 设置失败：0x%1").arg(static_cast<quint32>(typeResult), 8, 16, QLatin1Char('0'));
    const int margin = enabled ? -1 : window->property("customTitleBar").toBool() ? 1 : 0;
    const MARGINS margins{margin, margin, margin, margin};
    const HRESULT frameResult = DwmExtendFrameIntoClientArea(hwnd, &margins);
    if (FAILED(frameResult)) {
        if (enabled) {
            kind = 1;
            DwmSetWindowAttribute(hwnd, 38, &kind, sizeof(kind));
        }
        return QStringLiteral("系统背景扩展失败：0x%1").arg(static_cast<quint32>(frameResult), 8, 16, QLatin1Char('0'));
    }
#else
    Q_UNUSED(window); Q_UNUSED(enabled); Q_UNUSED(dark);
#endif
    return {};
}

QString SystemBackdropController::configure(QObject *object, bool enabled, bool dark) {
    auto *window = qobject_cast<QWindow *>(object);
    if (!window) return QStringLiteral("无法取得窗口的系统背景目标");
    if (m_stopped) return enabled ? QStringLiteral("系统背景服务已关闭") : QString();
    if (!supported()) return enabled ? QStringLiteral("系统 Acrylic 需要 Windows 11 22H2 或更新版本") : QString();
    if (enabled && !direct3DBackend())
        return QStringLiteral("系统 Acrylic 需要 Direct3D 图形后端，当前使用实色背景");
    if (!enabled && !m_targets.contains(window)) return {};
    if (enabled && window->property("nativeCardFrame").toBool()) prepareCardWindow(window);
    if (enabled && m_targets.contains(window) && m_targets.value(window) == dark) return {};
    const QString error = apply(window, enabled, dark);
    if (error.isEmpty()) {
        if (enabled) {
            observe(window);
            m_targets.insert(window, dark);
            scheduleReapply();
        } else {
            m_targets.remove(window);
        }
    }
    return error;
}

void SystemBackdropController::release(QObject *window) { configure(window, false, false); }

bool SystemBackdropController::eventFilter(QObject *watched, QEvent *event) {
    if (event->type() == QEvent::PlatformSurface || event->type() == QEvent::Show)
        scheduleReapply();
    return QObject::eventFilter(watched, event);
}

void SystemBackdropController::scheduleReapply() {
    if (m_stopped || m_pending) return;
    m_pending = true;
    QTimer::singleShot(0, this, &SystemBackdropController::reapply);
}

void SystemBackdropController::reapply() {
    m_pending = false;
    if (m_stopped) return;
    for (auto it = m_targets.cbegin(); it != m_targets.cend(); ++it)
        if (it.key()->isVisible()) apply(it.key(), true, it.value());
}

void SystemBackdropController::shutdown() {
    if (m_stopped) return;
    m_stopped = true;
    for (auto it = m_targets.cbegin(); it != m_targets.cend(); ++it)
        apply(it.key(), false, it.value());
    m_targets.clear();
    const auto cards = m_cards;
    m_cards.clear();
    qDeleteAll(cards);
    for (auto window : m_observed)
        if (window) window->removeEventFilter(this);
    m_observed.clear();
}

