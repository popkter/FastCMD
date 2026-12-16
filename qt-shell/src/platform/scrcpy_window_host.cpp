#include "scrcpy_window_host.h"

#include <QRegularExpression>
#include <QWindow>

#ifdef Q_OS_WIN
#include <qt_windows.h>

namespace {
constexpr int discoveryIntervalMs = 10;
constexpr int healthCheckIntervalMs = 250;
constexpr int discoveryTimeoutMs = 10000;

bool matchesSession(HWND window, quint32 pid, const QString &title) {
    DWORD owner = 0;
    if (!window || !GetWindowThreadProcessId(window, &owner) || owner != pid)
        return false;

    wchar_t caption[256];
    const int length = GetWindowTextW(window, caption, 256);
    return length > 0 && title == QStringView(caption, length);
}

struct WindowSearch {
    quint32 pid;
    const QString &title;
    HWND result = nullptr;
};

BOOL CALLBACK findVisibleWindow(HWND candidate, LPARAM data) {
    auto &search = *reinterpret_cast<WindowSearch *>(data);
    if (!IsWindowVisible(candidate) || !matchesSession(candidate, search.pid, search.title))
        return TRUE;
    search.result = candidate;
    return FALSE;
}

bool attach(HWND child, HWND parent) {
    const LONG_PTR parentStyle = GetWindowLongPtrW(parent, GWL_STYLE);
    if ((parentStyle & WS_CLIPCHILDREN) == 0) {
        SetLastError(ERROR_SUCCESS);
        if (!SetWindowLongPtrW(parent, GWL_STYLE, parentStyle | WS_CLIPCHILDREN)
            && GetLastError() != ERROR_SUCCESS)
            return false;
    }
    ShowWindow(child, SW_HIDE);
    const LONG_PTR style = GetWindowLongPtrW(child, GWL_STYLE);
    constexpr LONG_PTR decorations = WS_POPUP | WS_CAPTION | WS_THICKFRAME | WS_SYSMENU
                                     | WS_MINIMIZEBOX | WS_MAXIMIZEBOX;
    SetLastError(ERROR_SUCCESS);
    if (!SetWindowLongPtrW(child, GWL_STYLE, (style & ~decorations) | WS_CHILD | WS_CLIPSIBLINGS)
        && GetLastError() != ERROR_SUCCESS)
        return false;
    SetLastError(ERROR_SUCCESS);
    if (!SetParent(child, parent) && GetLastError() != ERROR_SUCCESS)
        return false;
    return SetWindowPos(child, HWND_TOP, 0, 0, 0, 0,
                        SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_FRAMECHANGED);
}

QRect videoRect(const QRect &logical, qreal scale, const QSize &video) {
    QRect rect(qRound(logical.x() * scale), qRound(logical.y() * scale),
               qRound(logical.width() * scale), qRound(logical.height() * scale));
    if (!video.isEmpty() && !rect.isEmpty()) {
        const qreal factor = qMin(qreal(rect.width()) / video.width(),
                                  qreal(rect.height()) / video.height());
        const QSize size(qMax(1, qRound(video.width() * factor)),
                         qMax(1, qRound(video.height() * factor)));
        rect = QRect(rect.x() + (rect.width() - size.width()) / 2,
                     rect.y() + (rect.height() - size.height()) / 2, size.width(), size.height());
    }
    return rect;
}

bool hasGeometry(HWND child, HWND parent, const QRect &expected) {
    RECT rect;
    POINT origin{};
    return GetWindowRect(child, &rect) && ClientToScreen(parent, &origin)
           && expected == QRect(rect.left - origin.x, rect.top - origin.y,
                                rect.right - rect.left, rect.bottom - rect.top);
}
} // namespace
#endif

ScrcpyWindowHost::ScrcpyWindowHost(QObject *parent) : QObject(parent) {
    connect(&m_timer, &QTimer::timeout, this, &ScrcpyWindowHost::discoverWindow);
}

ScrcpyWindowHost::~ScrcpyWindowHost() {
    restoreChildInput();
}

void ScrcpyWindowHost::restoreChildInput() {
#ifdef Q_OS_WIN
    const HWND child = reinterpret_cast<HWND>(m_child);
    if (m_disabledByHost && matchesSession(child, m_pid, m_title))
        EnableWindow(child, TRUE);
#endif
    m_disabledByHost = false;
}

void ScrcpyWindowHost::setHostWindow(QWindow *window) {
    if (m_window == window)
        return;
    if (m_window)
        disconnect(m_window, nullptr, this, nullptr);
    m_window = window;
    if (window) {
        connect(window, &QWindow::visibilityChanged, this, &ScrcpyWindowHost::synchronize);
        connect(window, &QWindow::screenChanged, this, &ScrcpyWindowHost::synchronize);
    }
    synchronize();
}

void ScrcpyWindowHost::setSession(quint32 pid, const QString &title) {
    if (pid == m_pid && title == m_title)
        return;
#ifdef Q_OS_WIN
    const HWND child = reinterpret_cast<HWND>(m_child);
    if (matchesSession(child, m_pid, m_title))
        ShowWindow(child, SW_HIDE);
#endif
    restoreChildInput();
    m_timer.stop();
    m_pid = pid;
    m_title = title;
    m_child = 0;
    m_embedded = false;
    m_videoSize = {};
    m_outputTail.clear();
#ifdef Q_OS_WIN
    if (pid && !title.isEmpty()) {
        m_wait.start();
        m_timer.start(discoveryIntervalMs);
    }
#endif
}

void ScrcpyWindowHost::setGeometry(const QRect &rect, bool visible, bool inputBlocked) {
    if (m_rect == rect && m_visible == visible && m_inputBlocked == inputBlocked)
        return;
    m_rect = rect;
    m_visible = visible;
    m_inputBlocked = inputBlocked;
    synchronize();
}

void ScrcpyWindowHost::observeOutput(const QString &text) {
    if (!m_pid || text.isEmpty())
        return;
    static const QRegularExpression dimensions(QStringLiteral(R"((?:Texture|Video size):\s*(\d+)x(\d+))"),
                                               QRegularExpression::CaseInsensitiveOption);
    const QString output = m_outputTail + text;
    m_outputTail = output.right(128);
    auto matches = dimensions.globalMatch(output);
    QSize size = m_videoSize;
    while (matches.hasNext()) {
        const auto match = matches.next();
        const QSize reported(match.capturedView(1).toInt(), match.capturedView(2).toInt());
        if (!reported.isEmpty())
            size = reported;
    }
    if (size != m_videoSize) {
        m_videoSize = size;
        synchronize();
    }
}

void ScrcpyWindowHost::discoverWindow() {
#ifdef Q_OS_WIN
    if (m_child) {
        if (matchesSession(reinterpret_cast<HWND>(m_child), m_pid, m_title)) {
            synchronize();
            return;
        }
        // SDL may replace the startup window when the video renderer initializes.
        m_disabledByHost = false;
        m_child = 0;
        m_wait.restart();
        m_timer.setInterval(discoveryIntervalMs);
    }

    WindowSearch search{m_pid, m_title};
    if (m_window) {
        EnumWindows(findVisibleWindow, reinterpret_cast<LPARAM>(&search));
        if (search.result) {
            m_child = reinterpret_cast<quintptr>(search.result);
            m_timer.setInterval(healthCheckIntervalMs);
            synchronize();
            return;
        }
    }
    if (m_wait.elapsed() >= discoveryTimeoutMs)
        fail(QStringLiteral("等待 scrcpy 投屏窗口超时。"));
#endif
}

void ScrcpyWindowHost::synchronize() {
#ifdef Q_OS_WIN
    const HWND child = reinterpret_cast<HWND>(m_child);
    if (!matchesSession(child, m_pid, m_title))
        return;
    if (!m_window) {
        ShowWindow(child, SW_HIDE);
        restoreChildInput();
        return;
    }
    const HWND parent = reinterpret_cast<HWND>(m_window->winId());
    if (GetParent(child) != parent && !attach(child, parent)) {
        // A window destroyed during the attach will be rediscovered on the next tick.
        if (matchesSession(child, m_pid, m_title))
            fail(QStringLiteral("无法将 scrcpy 投屏窗口嵌入工作台。"));
        return;
    }
    const QRect rect = videoRect(m_rect, m_window->devicePixelRatio(), m_videoSize);
    const bool visible = m_visible && !rect.isEmpty() && m_window->isVisible()
                         && m_window->windowState() != Qt::WindowMinimized;
    // Keep the live video visible under the picker. Only undo a disable that
    // we applied to this HWND, never one that scrcpy had set itself.
    if (visible && m_inputBlocked) {
        if (IsWindowEnabled(child))
            m_disabledByHost = !EnableWindow(child, FALSE) && !IsWindowEnabled(child);
    } else {
        restoreChildInput();
    }
    // Compare the child's own visibility bit even while its parent is hidden.
    const bool shown = (GetWindowLongPtrW(child, GWL_STYLE) & WS_VISIBLE) != 0;
    if (!visible) {
        if (shown)
            ShowWindow(child, SW_HIDE);
    } else if (!shown || !hasGeometry(child, parent, rect)) {
        SetWindowPos(child, shown ? nullptr : HWND_TOP, rect.x(), rect.y(), rect.width(), rect.height(),
                     (shown ? SWP_NOZORDER : 0) | SWP_NOACTIVATE | SWP_SHOWWINDOW);
        if (!shown) {
            InvalidateRect(child, nullptr, FALSE);
            UpdateWindow(child);
        }
    }
    if (!m_embedded && GetParent(child) == parent && matchesSession(child, m_pid, m_title)) {
        m_embedded = true;
        emit embedded(m_pid, m_title);
    }
#endif
}

void ScrcpyWindowHost::fail(const QString &message) {
    m_timer.stop();
    restoreChildInput();
    m_child = 0;
    emit embeddingFailed(m_pid, m_title, message);
}
