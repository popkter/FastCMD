#include "desktop_backdrop.h"
#include "window_chrome.h"

#include <QEvent>
#include <QDebug>
#include <QMargins>
#include <QtAlgorithms>
#include <QOperatingSystemVersion>
#include <QPlatformSurfaceEvent>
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
    connect(window, &QObject::destroyed, this, [this, window] {
        cancelPendingDisable(window);
        m_targets.remove(window);
        m_applied.remove(window);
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

QString SystemBackdropController::apply(QWindow *window, bool enabled, bool dark) {
#ifdef Q_OS_WIN
    // winId() can synchronously create a surface and invalidate the cache.
    const auto hwnd = reinterpret_cast<HWND>(window->winId());
#endif
    const auto previous = m_applied.constFind(window);
    if (previous != m_applied.cend() && previous->enabled == enabled && previous->dark == dark)
        return {};
#ifdef Q_OS_WIN
    const BOOL theme = dark ? TRUE : FALSE;
    DwmSetWindowAttribute(hwnd, 20, &theme, sizeof(theme));
    // A dark-mode-only change does not need to reset the compositor backdrop.
    if (previous != m_applied.cend() && previous->enabled == enabled) {
        m_applied.insert(window, {enabled, dark});
        return {};
    }
    // DWMSBT_TRANSIENTWINDOW = Desktop Acrylic (LiquidGlass).
    // DWMSBT_NONE restores normal compositor painting.
    const int normalMargin = window->property("customTitleBar").toBool() ? 1 : 0;
    const MARGINS normalMargins{normalMargin, normalMargin, normalMargin, normalMargin};
    const MARGINS glassMargins{-1, -1, -1, -1};
    auto frameError = [](HRESULT result) {
        return QStringLiteral("系统背景扩展失败：0x%1").arg(static_cast<quint32>(result), 8, 16, QLatin1Char('0'));
    };
    if (enabled) {
        const HRESULT frameResult = DwmExtendFrameIntoClientArea(hwnd, &glassMargins);
        if (FAILED(frameResult))
            return frameError(frameResult);
    }
    int kind = enabled ? 3 : 1;
    const HRESULT typeResult = DwmSetWindowAttribute(hwnd, 38, &kind, sizeof(kind));
    if (FAILED(typeResult)) {
        if (enabled)
            DwmExtendFrameIntoClientArea(hwnd, &normalMargins);
        return QStringLiteral("系统 Acrylic 设置失败：0x%1").arg(static_cast<quint32>(typeResult), 8, 16, QLatin1Char('0'));
    }
    if (!enabled) {
        const HRESULT frameResult = DwmExtendFrameIntoClientArea(hwnd, &normalMargins);
        if (FAILED(frameResult)) {
            // The backdrop is off, but the frame still needs restoring.
            m_applied.remove(window);
            return frameError(frameResult);
        }
    }
#endif
    m_applied.insert(window, {enabled, dark});
    return {};
}

void SystemBackdropController::cancelPendingDisable(QWindow *window) {
    auto it = m_pendingDisables.find(window);
    if (it == m_pendingDisables.end()) return;
    disconnect(it->frameConnection);
    m_pendingDisables.erase(it);
}

void SystemBackdropController::finishPendingDisable(QWindow *window, quint64 generation) {
    const auto it = m_pendingDisables.constFind(window);
    if (it == m_pendingDisables.cend() || it->generation != generation) return;
    const bool dark = it->dark;
    cancelPendingDisable(window);
    if (!window->handle()) return;
    const QString error = apply(window, false, dark);
    if (!error.isEmpty())
        qWarning() << error;
}

QString SystemBackdropController::configure(QObject *object, bool enabled, bool dark) {
    auto *window = qobject_cast<QWindow *>(object);
    if (!window) return QStringLiteral("无法取得窗口的系统背景目标");
    if (m_stopped) return enabled ? QStringLiteral("系统背景服务已关闭") : QString();
    if (!supported()) return enabled ? QStringLiteral("系统 Acrylic 需要 Windows 11 22H2 或更新版本") : QString();
    if (enabled && !direct3DBackend())
        return QStringLiteral("系统 Acrylic 需要 Direct3D 图形后端，当前使用实色背景");
    if (enabled) {
        cancelPendingDisable(window);
        if (window->property("nativeCardFrame").toBool()) prepareCardWindow(window);
        observe(window);
        const QString error = apply(window, true, dark);
        if (error.isEmpty())
            m_targets.insert(window, dark);
        return error;
    }

    const bool wasTarget = m_targets.remove(window) != 0;
    if (auto it = m_pendingDisables.find(window); it != m_pendingDisables.end()) {
        it->dark = dark;
        return {};
    }
    const bool acrylicEnabled = m_applied.contains(window) && m_applied.value(window).enabled;
    if ((!wasTarget && !acrylicEnabled) || !window->handle()) return {};
    if (auto *quick = qobject_cast<QQuickWindow *>(window); quick && quick->isVisible() && acrylicEnabled) {
        // Leave Acrylic active until Qt has presented the opaque replacement
        // frame. A generation also protects against stale queued swaps/timers
        // after a disable-enable-disable sequence.
        const quint64 generation = ++m_disableGeneration;
        const QPointer<QWindow> guard(window);
        auto finish = [this, guard, generation] {
            if (guard) finishPendingDisable(guard.data(), generation);
        };
        const auto connection = connect(quick, &QQuickWindow::frameSwapped, this, finish,
            Qt::ConnectionType(Qt::QueuedConnection | Qt::SingleShotConnection));
        m_pendingDisables.insert(window, {dark, generation, connection});
        QTimer::singleShot(50, this, finish);
        quick->requestUpdate();
        return {};
    }
    return apply(window, false, dark);
}

void SystemBackdropController::release(QObject *window) { configure(window, false, false); }

bool SystemBackdropController::eventFilter(QObject *watched, QEvent *event) {
    if (event->type() == QEvent::PlatformSurface) {
        auto *window = static_cast<QWindow *>(watched);
        m_applied.remove(window); // The cached DWM state belongs to the old handle.
        if (static_cast<QPlatformSurfaceEvent *>(event)->surfaceEventType() ==
            QPlatformSurfaceEvent::SurfaceAboutToBeDestroyed)
            cancelPendingDisable(window);
        else
            scheduleReapply();
    } else if (event->type() == QEvent::Show) {
        scheduleReapply();
    }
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
        if (it.key()->isVisible() && it.key()->handle()) apply(it.key(), true, it.value());
}

void SystemBackdropController::shutdown() {
    if (m_stopped) return;
    m_stopped = true;
    // Include pending disables even though they are no longer enabled targets.
    auto disables = m_targets;
    for (auto it = m_applied.cbegin(); it != m_applied.cend(); ++it)
        if (it->enabled && !disables.contains(it.key())) disables.insert(it.key(), it->dark);
    while (!m_pendingDisables.isEmpty()) {
        const auto it = m_pendingDisables.cbegin();
        QWindow *window = it.key();
        disables.insert(window, it->dark);
        cancelPendingDisable(window);
    }
    for (auto it = disables.cbegin(); it != disables.cend(); ++it)
        if (it.key()->handle()) apply(it.key(), false, it.value());
    m_targets.clear();
    m_applied.clear();
    const auto cards = m_cards;
    m_cards.clear();
    qDeleteAll(cards);
    for (auto window : m_observed)
        if (window) window->removeEventFilter(this);
    m_observed.clear();
}

