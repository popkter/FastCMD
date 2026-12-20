#include "window_chrome.h"

#include <QCoreApplication>
#include <QEvent>
#include <QGuiApplication>
#include <QKeyEvent>
#include <QLibrary>
#include <QMargins>
#include <QOperatingSystemVersion>
#include <QPlatformSurfaceEvent>
#include <QScreen>
#include <QTimer>
#include <QVariant>

#ifdef Q_OS_WIN
#include <windows.h>
#include <windowsx.h>
#include <dwmapi.h>
#include <commctrl.h>

namespace {
bool altKeyDown() {
    return (GetAsyncKeyState(VK_MENU) & 0x8000) != 0;
}
bool ctrlKeyDown() {
    return (GetAsyncKeyState(VK_CONTROL) & 0x8000) != 0;
}
constexpr int hits[] = {HTMINBUTTON, HTMAXBUTTON, HTCLOSE};
constexpr Qt::WindowType hints[] = {
    Qt::WindowMinimizeButtonHint, Qt::WindowMaximizeButtonHint, Qt::WindowCloseButtonHint
};
int captionIndex(int hit) {
    for (int i = 0; i < 3; ++i)
        if (hits[i] == hit) return i;
    return -1;
}
using SetSubclass = BOOL (WINAPI *)(HWND, SUBCLASSPROC, UINT_PTR, DWORD_PTR);
using RemoveSubclass = BOOL (WINAPI *)(HWND, SUBCLASSPROC, UINT_PTR);
using DefSubclass = LRESULT (WINAPI *)(HWND, UINT, WPARAM, LPARAM);
LRESULT CALLBACK chromeProc(HWND hwnd, UINT code, WPARAM wp, LPARAM lp,
                           UINT_PTR id, DWORD_PTR data) {
    static const auto next = reinterpret_cast<DefSubclass>(
        QLibrary::resolve(QStringLiteral("comctl32"), "DefSubclassProc"));
    auto *controller = reinterpret_cast<WindowChromeController *>(data);
    MSG msg{};
    msg.hwnd = hwnd;
    msg.message = code;
    msg.wParam = wp;
    msg.lParam = lp;
    qintptr result = 0;
    if (code == WM_GETMINMAXINFO && next)
        result = next(hwnd, code, wp, lp);
    if (code == WM_NCDESTROY) {
        static const auto remove = reinterpret_cast<RemoveSubclass>(
            QLibrary::resolve(QStringLiteral("comctl32"), "RemoveWindowSubclass"));
        if (remove) remove(hwnd, chromeProc, id);
        controller->handleNativeMessage(&msg, &result);
    } else if (controller->handleNativeMessage(&msg, &result)) {
        return result;
    }
    if (code == WM_GETMINMAXINFO && next) return result;
    return next ? next(hwnd, code, wp, lp) : DefWindowProcW(hwnd, code, wp, lp);
}
COLORREF colorRef(const QColor &c) {
    return RGB(c.red(), c.green(), c.blue());
}
}
#endif

WindowChromeController::WindowChromeController(QWindow *window, QObject *parent)
    : QObject(parent), m_window(window) {
    if (!window) return;
    m_card = window->property("nativeCardFrame").toBool();
    if (!m_card) {
        window->setProperty("chromeController", QVariant::fromValue<QObject *>(this));
        // A transient popup can receive modifier events instead of its parent.
        QCoreApplication::instance()->installEventFilter(this);
        // Alt+Tab can consume the release. Never leave hints stuck after the
        // window loses active state or focus.
        connect(window, &QWindow::activeChanged, this, [this] {
            if (m_window && !m_window->isActive()) clearHeldModifiers();
        });
#ifdef Q_OS_WIN
        m_releaseCheck.setInterval(25);
        connect(&m_releaseCheck, &QTimer::timeout, this, [this] {
            if (m_altHeld && !altKeyDown()) setAltHeld(false);
            if (m_ctrlHeld && !ctrlKeyDown()) setCtrlHeld(false);
        });
#endif
    } else {
        window->installEventFilter(this);
    }
    QCoreApplication::instance()->installNativeEventFilter(this);
    const QSize preferred = window->size();
    attachNative();
    synchronize();
    if (!m_card && window->screen()) {
        const QSize area = window->screen()->availableGeometry().size();
        const QMargins margins = window->frameMargins();
        window->resize(
            qMax(window->minimumWidth(), qMin(preferred.width(), qRound(area.width() * .85))
                 - margins.left() - margins.right()),
            qMax(window->minimumHeight(), qMin(preferred.height(), qRound(area.height() * .85))
                 - margins.top() - margins.bottom()));
    }
}

WindowChromeController::~WindowChromeController() {
    detachNative();
    if (m_card && m_window) m_window->removeEventFilter(this);
    if (auto *app = QCoreApplication::instance()) {
        if (!m_card) app->removeEventFilter(this);
        app->removeNativeEventFilter(this);
    }
}

void WindowChromeController::attachNative() {
#ifdef Q_OS_WIN
    if (!m_window || m_hwnd || QGuiApplication::platformName() != QStringLiteral("windows")
        || (!m_card && !m_window->property("customTitleBar").toBool())) return;
    const DWORD style = m_card ? WS_THICKFRAME
        : WS_THICKFRAME | WS_SYSMENU | WS_MINIMIZEBOX | WS_MAXIMIZEBOX;
    RECT frame{};
    const UINT dpi = static_cast<UINT>(qRound(m_window->devicePixelRatio() * 96));
    const int border = m_card ? 0 : 1;
    if (AdjustWindowRectExForDpi(&frame, style, FALSE, 0, dpi))
        m_window->setProperty("_q_windowsCustomMargins", QVariant::fromValue(
            QMargins(frame.left + border, frame.top + border,
                     border - frame.right, border - frame.bottom)));
    // winId creates the native surface; the SurfaceCreated callback is queued.
    m_hwnd = m_window->winId();
    const auto hwnd = reinterpret_cast<HWND>(m_hwnd);
    const auto set = reinterpret_cast<SetSubclass>(
        QLibrary::resolve(QStringLiteral("comctl32"), "SetWindowSubclass"));
    m_subclassed = set && set(hwnd, chromeProc, reinterpret_cast<UINT_PTR>(this),
                             reinterpret_cast<DWORD_PTR>(this));
    const LONG_PTR oldStyle = GetWindowLongPtrW(hwnd, GWL_STYLE);
    SetWindowLongPtrW(hwnd, GWL_STYLE,
        (oldStyle & ~static_cast<LONG_PTR>(WS_CAPTION | WS_POPUP | WS_THICKFRAME |
                                          WS_SYSMENU | WS_MINIMIZEBOX | WS_MAXIMIZEBOX)) | style);
    if (!m_card)
        m_window->setProperty("modernCaptionControls",
            QOperatingSystemVersion::current().microVersion() >= 22000);
    extendFrame();
    if (!m_card) syncTitleBarTheme();
    SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                 SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
#endif
}

void WindowChromeController::detachNative() {
#ifdef Q_OS_WIN
    if (m_hwnd && m_subclassed) {
        static const auto remove = reinterpret_cast<RemoveSubclass>(
            QLibrary::resolve(QStringLiteral("comctl32"), "RemoveWindowSubclass"));
        if (remove) remove(reinterpret_cast<HWND>(m_hwnd), chromeProc, reinterpret_cast<UINT_PTR>(this));
    }
#endif
    m_hwnd = 0;
    m_subclassed = false;
}

void WindowChromeController::synchronize() {
    if (m_window && !m_card)
        m_window->setProperty("nativeTitleBarHeight", qMax(0, m_window->frameMargins().top()));
}

void WindowChromeController::setAltHeld(bool held) {
    if (held == m_altHeld) return;
    m_altHeld = held;
    updateReleaseCheck();
    emit altHeldChanged();
}

void WindowChromeController::setCtrlHeld(bool held) {
    if (held == m_ctrlHeld) return;
    m_ctrlHeld = held;
    updateReleaseCheck();
    emit ctrlHeldChanged();
}

void WindowChromeController::clearHeldModifiers() {
    setAltHeld(false);
    setCtrlHeld(false);
}

void WindowChromeController::updateReleaseCheck() {
#ifdef Q_OS_WIN
    // Only poll physical presses that began in this window or one of its popups.
    if ((m_altHeld && altKeyDown()) || (m_ctrlHeld && ctrlKeyDown()))
        m_releaseCheck.start();
    else
        m_releaseCheck.stop();
#endif
}

bool WindowChromeController::eventFilter(QObject *watched, QEvent *event) {
    if (!m_card && m_window &&
        (event->type() == QEvent::KeyPress || event->type() == QEvent::KeyRelease)) {
        const auto *key = static_cast<QKeyEvent *>(event);
        const bool alt = key->key() == Qt::Key_Alt;
        const bool ctrl = key->key() == Qt::Key_Control;
        if ((alt || ctrl) && !key->isAutoRepeat()) {
            const auto *receiver = qobject_cast<QWindow *>(watched);
            if (event->type() == QEvent::KeyRelease) {
#ifdef Q_OS_WIN
                // Losing focus can synthesize a release while the key is still down.
                if (m_releaseCheck.isActive() && (alt ? altKeyDown() : ctrlKeyDown())) return false;
#endif
                if (alt) setAltHeld(false);
                if (ctrl) setCtrlHeld(false);
            } else if (receiver && (receiver == m_window || m_window->isAncestorOf(receiver))) {
                if (alt && !key->modifiers().testFlag(Qt::ControlModifier)) setAltHeld(true);
                if (ctrl && !key->modifiers().testFlag(Qt::AltModifier)) setCtrlHeld(true);
            }
        }
    }
    if (watched == m_window) {
        if (event->type() == QEvent::Hide || event->type() == QEvent::FocusOut ||
            event->type() == QEvent::WindowDeactivate)
            clearHeldModifiers();
        if (event->type() == QEvent::PlatformSurface) {
            const auto *surface = static_cast<QPlatformSurfaceEvent *>(event);
            if (surface->surfaceEventType() == QPlatformSurfaceEvent::SurfaceAboutToBeDestroyed)
                detachNative();
            else
                QTimer::singleShot(0, this, [this] { attachNative(); synchronize(); });
        } else if (event->type() == QEvent::Show || event->type() == QEvent::Resize ||
                   event->type() == QEvent::WindowStateChange ||
                   event->type() == QEvent::ScreenChangeInternal
#if QT_VERSION >= QT_VERSION_CHECK(6, 6, 0)
                   || event->type() == QEvent::DevicePixelRatioChange
#endif
                   ) {
            QTimer::singleShot(0, this, &WindowChromeController::synchronize);
        }
    }
    return QObject::eventFilter(watched, event);
}

void WindowChromeController::extendFrame() {
#ifdef Q_OS_WIN
    if (!m_hwnd || !m_window) return;
    const auto hwnd = reinterpret_cast<HWND>(m_hwnd);
    const int policy = 2, corners = 2;
    DwmSetWindowAttribute(hwnd, 2, &policy, sizeof(policy));
    DwmSetWindowAttribute(hwnd, 33, &corners, sizeof(corners));
    const int margin = m_window->property("glassBackgroundReady").toBool() ? -1 : (m_card ? 0 : 1);
    const MARGINS margins{margin, margin, margin, margin};
    DwmExtendFrameIntoClientArea(hwnd, &margins);
#endif
}

void WindowChromeController::applyTitleBarTheme(QWindow *window, bool dark, QColor bg) {
#ifdef Q_OS_WIN
    if (!window) return;
    const auto hwnd = reinterpret_cast<HWND>(window->winId());
    const BOOL enabled = dark ? TRUE : FALSE;
    DwmSetWindowAttribute(hwnd, 20, &enabled, sizeof(enabled));
    const int corners = 2;
    DwmSetWindowAttribute(hwnd, 33, &corners, sizeof(corners));
    if (bg.isValid()) {
        const COLORREF caption = window->property("glassBackgroundReady").toBool()
            ? 0xFFFFFFFFu : colorRef(bg);
        const COLORREF border = window->property("drawWindowBorder").toBool()
            ? colorRef(bg) : 0xFFFFFFFEu;
        DwmSetWindowAttribute(hwnd, 35, &caption, sizeof(caption));
        DwmSetWindowAttribute(hwnd, 34, &border, sizeof(border));
    }
    const QColor fg = window->property("chromeForegroundColor").value<QColor>();
    if (fg.isValid()) {
        const COLORREF text = colorRef(fg);
        DwmSetWindowAttribute(hwnd, 36, &text, sizeof(text));
    }
#else
    Q_UNUSED(window); Q_UNUSED(dark); Q_UNUSED(bg);
#endif
}

void WindowChromeController::setDarkTheme(bool dark) {
    m_dark = dark;
    syncTitleBarTheme();
}

void WindowChromeController::syncTitleBarTheme() {
#ifdef Q_OS_WIN
    if (m_window && m_hwnd)
        applyTitleBarTheme(m_window, m_dark, m_window->property("chromeBackgroundColor").value<QColor>());
#endif
}

void WindowChromeController::captionCommand(int index) {
#ifdef Q_OS_WIN
    if (!m_window || !m_hwnd || index < 0 || index >= 3 || !m_window->flags().testFlag(hints[index])) return;
    const auto hwnd = reinterpret_cast<HWND>(m_hwnd);
    const WPARAM commands[] = {SC_MINIMIZE, IsZoomed(hwnd) ? WPARAM(SC_RESTORE) : WPARAM(SC_MAXIMIZE), SC_CLOSE};
    PostMessageW(hwnd, WM_SYSCOMMAND, commands[index], 0);
#else
    if (!m_window) return;
    if (index == 0) m_window->showMinimized();
    if (index == 1) {
        if (m_window->windowState() == Qt::WindowMaximized) m_window->showNormal();
        else m_window->showMaximized();
    }
    if (index == 2) m_window->close();
#endif
}

void WindowChromeController::windowCommand(const QString &command) {
#ifdef Q_OS_WIN
    if (!m_hwnd || !m_window) return;
    const auto hwnd = reinterpret_cast<HWND>(m_hwnd);
    const bool zoomed = IsZoomed(hwnd), minimized = IsIconic(hwnd);
    WPARAM code = 0;
    if (command == QStringLiteral("restore") && (zoomed || minimized)) code = SC_RESTORE;
    if (command == QStringLiteral("move") && !zoomed && !minimized) code = SC_MOVE;
    if (command == QStringLiteral("resize") && !zoomed && !minimized &&
        !m_window->flags().testFlag(Qt::MSWindowsFixedSizeDialogHint) &&
        m_window->minimumSize() != m_window->maximumSize()) code = SC_SIZE;
    if (command == QStringLiteral("minimize") && !minimized) { captionCommand(0); return; }
    if (command == QStringLiteral("maximize") && !zoomed) { captionCommand(1); return; }
    if (command == QStringLiteral("close")) { captionCommand(2); return; }
    if (code) { ReleaseCapture(); PostMessageW(hwnd, WM_SYSCOMMAND, code, 0); }
#else
    Q_UNUSED(command);
#endif
}

void WindowChromeController::resetButtons() {
    m_pressed = -1;
    if (m_window) {
        m_window->setProperty("captionPressed", -1);
        m_window->setProperty("captionHovered", -1);
    }
}

int WindowChromeController::hitTest(int x, int y) const {
#ifdef Q_OS_WIN
    if (!m_window || m_window->windowState() == Qt::WindowFullScreen) return HTCLIENT;
    const auto hwnd = reinterpret_cast<HWND>(m_hwnd);
    RECT rect{}, client{};
    GetWindowRect(hwnd, &rect);
    GetClientRect(hwnd, &client);
    const UINT dpi = GetDpiForWindow(hwnd);
    const qreal scale = dpi / 96.0;
    POINT point{x, y};
    ScreenToClient(hwnd, &point);
    const QRectF actions = m_window->property("titleBarActionsRect").toRectF();
    const QRectF device = m_window->property("titleBarDeviceRect").toRectF();
    const QPointF position(point.x / scale, point.y / scale);
    if (y > rect.top + 1 && (actions.contains(position) || device.contains(position)))
        return HTCLIENT;
    const int controlWidth = m_window->property("captionControlWidth").toInt();
    if (!IsZoomed(hwnd)) {
        const int bx = GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
        const int by = GetSystemMetricsForDpi(SM_CYSIZEFRAME, dpi) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
        const bool left = x < rect.left + bx, right = x >= rect.right - bx;
        const bool top = y < rect.top + by, bottom = y >= rect.bottom - by;
        if (left) return top ? HTTOPLEFT : bottom ? HTBOTTOMLEFT : HTLEFT;
        if (right && (!top || y <= rect.top + 1)) return top ? HTTOPRIGHT : bottom ? HTBOTTOMRIGHT : HTRIGHT;
        if (top && (x < rect.right - qRound(3 * controlWidth * scale) || y <= rect.top + 1))
            return right ? HTTOPRIGHT : HTTOP;
        if (bottom) return right ? HTBOTTOMRIGHT : HTBOTTOM;
    }
    if (point.y < qRound(m_window->property("titleBarHeight").toDouble() * scale)) {
        for (int i = 0; i < 3; ++i)
            if (point.x >= client.right - qRound((3 - i) * controlWidth * scale) &&
                point.x < client.right - qRound((2 - i) * controlWidth * scale)) return hits[i];
        return HTCAPTION;
    }
    return HTCLIENT;
#else
    Q_UNUSED(x); Q_UNUSED(y); return 0;
#endif
}

void WindowChromeController::requestMenu(int x, int y, bool fromPointer) {
#ifdef Q_OS_WIN
    const auto hwnd = reinterpret_cast<HWND>(m_hwnd);
    POINT p{x, y};
    ScreenToClient(hwnd, &p);
    const qreal scale = GetDpiForWindow(hwnd) / 96.0;
    QTimer::singleShot(0, this, [this, x = p.x / scale, y = p.y / scale, fromPointer] {
        emit systemMenuRequested(x, y, fromPointer);
    });
#else
    Q_UNUSED(x); Q_UNUSED(y); Q_UNUSED(fromPointer);
#endif
}

bool WindowChromeController::nativeEventFilter(const QByteArray &eventType, void *message, qintptr *result) {
    if (m_subclassed || eventType != "windows_generic_MSG") return false;
    return handleNativeMessage(message, result);
}

bool WindowChromeController::handleNativeMessage(void *message, qintptr *result) {
#ifdef Q_OS_WIN
    const auto *msg = static_cast<MSG *>(message);
    const auto hwnd = reinterpret_cast<HWND>(m_hwnd);
    if (!m_window || !hwnd || msg->hwnd != hwnd) return false;
    const auto code = msg->message;
    const auto wp = msg->wParam;
    const auto lp = msg->lParam;
    if (code == WM_NCDESTROY) {
        m_hwnd = 0;
        m_subclassed = false;
        return false;
    }
    if (code == WM_NCCALCSIZE && lp) {
        auto *rect = reinterpret_cast<RECT *>(lp);
        if (!m_card && m_window->windowState() != Qt::WindowFullScreen) {
            if (IsZoomed(hwnd)) {
                MONITORINFO monitor{sizeof(MONITORINFO)};
                if (GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &monitor))
                    *rect = monitor.rcWork;
            } else InflateRect(rect, -1, -1);
        }
        *result = 0; return true;
    }
    if (code == WM_DWMCOMPOSITIONCHANGED || code == WM_THEMECHANGED) extendFrame();
    if (m_card) return false;
    if (code == WM_GETMINMAXINFO && m_window->windowState() != Qt::WindowFullScreen) {
        if (!m_subclassed) DefWindowProcW(hwnd, code, wp, lp);
        MONITORINFO monitor{sizeof(MONITORINFO)};
        if (GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &monitor)) {
            auto *info = reinterpret_cast<MINMAXINFO *>(lp);
            info->ptMaxPosition = {monitor.rcWork.left - monitor.rcMonitor.left, monitor.rcWork.top - monitor.rcMonitor.top};
            info->ptMaxSize = {monitor.rcWork.right - monitor.rcWork.left, monitor.rcWork.bottom - monitor.rcWork.top};
        }
        *result = 0; return true;
    }
    if (code == WM_NCHITTEST) {
        *result = hitTest(GET_X_LPARAM(lp), GET_Y_LPARAM(lp)); return true;
    }
    const auto clientHit = [&] {
        POINT point{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
        ClientToScreen(hwnd, &point);
        return hitTest(point.x, point.y);
    };
    if (code == WM_NCMOUSEMOVE || code == WM_MOUSEMOVE) {
        const int index = captionIndex(code == WM_NCMOUSEMOVE ? static_cast<int>(wp) : m_pressed >= 0 ? clientHit() : HTCLIENT);
        m_window->setProperty("captionHovered", index);
        TRACKMOUSEEVENT track{sizeof(TRACKMOUSEEVENT), TME_LEAVE | (code == WM_NCMOUSEMOVE ? TME_NONCLIENT : 0u), hwnd, 0};
        TrackMouseEvent(&track);
        if (index >= 0) {
            if (index == 1 && m_pressed < 0 && code == WM_NCMOUSEMOVE) DefWindowProcW(hwnd, code, wp, lp);
            *result = 0; return true;
        }
    }
    if (code == WM_NCLBUTTONDOWN && captionIndex(static_cast<int>(wp)) >= 0) {
        const int index = captionIndex(static_cast<int>(wp));
        if (m_window->flags().testFlag(hints[index])) {
            m_pressed = index;
            m_window->setProperty("captionPressed", index);
            SetCapture(hwnd);
        }
        *result = 0; return true;
    }
    if ((code == WM_NCLBUTTONUP || code == WM_LBUTTONUP) && m_pressed >= 0) {
        const int pressed = m_pressed;
        const int hit = code == WM_NCLBUTTONUP ? static_cast<int>(wp) : clientHit();
        resetButtons();
        ReleaseCapture();
        if (hit == hits[pressed]) captionCommand(pressed);
        *result = 0; return true;
    }
    if (code == WM_NCLBUTTONDBLCLK && captionIndex(static_cast<int>(wp)) >= 0) {
        *result = 0; return true;
    }
    if (code == WM_NCRBUTTONUP && wp == HTCAPTION) {
        requestMenu(GET_X_LPARAM(lp), GET_Y_LPARAM(lp), true); *result = 0; return true;
    }
    if (code == WM_SYSKEYDOWN && wp == VK_SPACE && (HIWORD(lp) & KF_ALTDOWN)) {
        if (!(HIWORD(lp) & KF_REPEAT)) {
            RECT rect{};
            GetWindowRect(hwnd, &rect);
            const int titleHeight = qRound(m_window->property("titleBarHeight").toDouble()
                                           * GetDpiForWindow(hwnd) / 96.0);
            requestMenu(rect.left, rect.top + titleHeight, false);
        }
        *result = 0;
        return true;
    }
    // TranslateMessage can queue the character before the keydown reaches this handler.
    if (code == WM_SYSCHAR && wp == L' ' && (HIWORD(lp) & KF_ALTDOWN)) {
        *result = 0;
        return true;
    }
    if ((code == WM_NCMOUSELEAVE || code == WM_MOUSELEAVE) && m_pressed < 0)
        m_window->setProperty("captionHovered", -1);
    if (code == WM_CANCELMODE || code == WM_CAPTURECHANGED || (code == WM_NCACTIVATE && !wp)) {
        resetButtons();
        if (GetCapture() == hwnd) ReleaseCapture();
    }
    // Alt+Tab away delivers the release to another application. An in-app
    // overlay popup never deactivates this window, so pickers keep shortcuts working.
    if (code == WM_ACTIVATE && LOWORD(wp) == WA_INACTIVE)
        clearHeldModifiers();
#else
    Q_UNUSED(message); Q_UNUSED(result);
#endif
    return false;
}



