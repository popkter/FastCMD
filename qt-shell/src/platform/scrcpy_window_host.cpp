#include "scrcpy_window_host.h"

#include <QRegularExpression>
#include <QQuickWindow>
#include <QWindow>

#ifdef Q_OS_WIN
#include <qt_windows.h>

#ifndef PW_RENDERFULLCONTENT
#define PW_RENDERFULLCONTENT 0x00000002
#endif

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

// Capture the child's current frame for the in-app backing surface. PrintWindow
// with PW_RENDERFULLCONTENT covers most renderers; the flip-model DXGI surfaces
// of SDL3 leave the buffer untouched, so an all-zero buffer falls back to BitBlt.
QImage captureChildFrame(HWND child) {
    RECT rc{};
    if (!GetWindowRect(child, &rc))
        return {};
    const int w = rc.right - rc.left;
    const int h = rc.bottom - rc.top;
    if (w <= 0 || h <= 0)
        return {};
    HDC screenDC = GetDC(nullptr);
    if (!screenDC)
        return {};
    HDC memDC = CreateCompatibleDC(screenDC);
    BITMAPINFO info{};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = w;
    info.bmiHeader.biHeight = -h; // Top-down rows, matching QImage's layout.
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    info.bmiHeader.biCompression = BI_RGB;
    void *bits = nullptr;
    // CreateDIBSection returns a zero-initialized buffer.
    HBITMAP dib = CreateDIBSection(screenDC, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (!memDC || !dib || !bits) {
        if (dib) DeleteObject(dib);
        if (memDC) DeleteDC(memDC);
        ReleaseDC(nullptr, screenDC);
        return {};
    }
    const HGDIOBJ previous = SelectObject(memDC, dib);
    bool captured = PrintWindow(child, memDC, PW_RENDERFULLCONTENT) == TRUE;
    if (captured) {
        const auto *pixels = static_cast<const quint32 *>(bits);
        bool content = false;
        for (qsizetype i = 0, count = qsizetype(w) * h; i < count; ++i) {
            if (pixels[i] != 0) {
                content = true;
                break;
            }
        }
        captured = content;
    }
    if (!captured)
        BitBlt(memDC, 0, 0, w, h, screenDC, rc.left, rc.top, SRCCOPY);
    QImage frame(w, h, QImage::Format_RGB32);
    for (int y = 0; y < h; ++y) {
        const auto *source = reinterpret_cast<const quint32 *>(
            static_cast<uchar *>(bits) + qsizetype(y) * w * 4);
        auto *target = reinterpret_cast<QRgb *>(frame.scanLine(y));
        for (int x = 0; x < w; ++x) {
            const quint32 bgra = source[x];
            target[x] = qRgb((bgra >> 16) & 0xff, (bgra >> 8) & 0xff, bgra & 0xff);
        }
    }
    SelectObject(memDC, previous);
    DeleteObject(dib);
    DeleteDC(memDC);
    ReleaseDC(nullptr, screenDC);
    return frame;
}
} // namespace
#endif

ScrcpyWindowHost::ScrcpyWindowHost(QObject *parent) : QObject(parent) {
    connect(&m_timer, &QTimer::timeout, this, &ScrcpyWindowHost::discoverWindow);
    m_overlayHideFallback.setSingleShot(true);
    m_overlayHideFallback.setInterval(50);
    connect(&m_overlayHideFallback, &QTimer::timeout, this, [this] {
        runOverlayHide(m_hideGeneration);
    });
    m_backingClearFallback.setSingleShot(true);
    m_backingClearFallback.setInterval(50);
    connect(&m_backingClearFallback, &QTimer::timeout, this, [this] {
        runBackingClear(m_backingClearGeneration);
    });
}

ScrcpyWindowHost::~ScrcpyWindowHost() {
    cancelOverlayHide();
    cancelBackingClear();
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
    cancelOverlayHide();
    cancelBackingClear();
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
    cancelOverlayHide();
    cancelBackingClear();
#ifdef Q_OS_WIN
    const HWND child = reinterpret_cast<HWND>(m_child);
    if (matchesSession(child, m_pid, m_title))
        ShowWindow(child, SW_HIDE);
#endif
    restoreChildInput();
    clearBackingFrame();
    m_timer.stop();
    // A new session must never resurrect the previous session's last frame.
    m_sessionLastFrame = {};
    m_pid = pid;
    m_title = title;
    m_child = 0;
    m_embedded = false;
    m_regionSize = {};
    m_regionRadius = 0;
    if (!m_videoSize.isEmpty()) {
        m_videoSize = {};
        emit videoSizeChanged(videoSize());
    }
    m_outputTail.clear();
#ifdef Q_OS_WIN
    if (pid && !title.isEmpty()) {
        m_wait.start();
        m_timer.start(discoveryIntervalMs);
    }
#endif
}

void ScrcpyWindowHost::setGeometry(const QRect &rect, bool visible, bool overlayActive) {
    if (m_rect == rect && m_visible == visible && m_overlayActive == overlayActive)
        return;
    m_rect = rect;
    m_visible = visible;
    m_overlayActive = overlayActive;
    synchronize();
}

void ScrcpyWindowHost::setFallbackVideoSize(const QSize &size) {
    if (m_fallbackVideoSize == size)
        return;
    const QSize before = videoSize();
    m_fallbackVideoSize = size;
    const QSize after = videoSize();
    if (after != before) {
        emit videoSizeChanged(after);
        if (m_pid)
            synchronize();
    }
}

void ScrcpyWindowHost::observeOutput(const QString &text) {
    if (!m_pid || text.isEmpty())
        return;
    static const QRegularExpression dimensions(
        QStringLiteral(R"((?:(?:New\s+)?Texture|Video size):\s*(\d+)x(\d+))"),
        QRegularExpression::CaseInsensitiveOption);
    const QString output = m_outputTail + text;
    m_outputTail = output.right(192);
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
        emit videoSizeChanged(m_videoSize);
        if (m_pid)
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
        m_regionSize = {};
        m_regionRadius = 0;
        m_wait.restart();
        m_timer.setInterval(discoveryIntervalMs);
    }

    WindowSearch search{m_pid, m_title};
    if (m_window) {
        EnumWindows(findVisibleWindow, reinterpret_cast<LPARAM>(&search));
        if (search.result) {
            m_child = reinterpret_cast<quintptr>(search.result);
            if (m_videoSize.isEmpty()) {
                RECT clientRect{};
                if (GetClientRect(search.result, &clientRect)) {
                    const QSize initialSize(clientRect.right - clientRect.left,
                                            clientRect.bottom - clientRect.top);
                    if (initialSize.width() > 32 && initialSize.height() > 32) {
                        m_videoSize = initialSize;
                        emit videoSizeChanged(m_videoSize);
                    }
                }
            }
            m_timer.setInterval(healthCheckIntervalMs);
            synchronize();
            return;
        }
    }
    if (m_wait.elapsed() >= discoveryTimeoutMs)
        fail(QStringLiteral("等待 scrcpy 投屏窗口超时。"));
#endif
}

void ScrcpyWindowHost::scheduleOverlayHide() {
    ++m_hideGeneration;
    const quint64 generation = m_hideGeneration;
    auto *quick = qobject_cast<QQuickWindow *>(m_window.data());
    if (!quick) {
        // A plain QWindow presents no Qt frame; hide the child right away.
        runOverlayHide(generation);
        return;
    }
    quick->requestUpdate();
    disconnect(m_frameSwapConnection);
    m_frameSwapConnection = connect(quick, &QQuickWindow::frameSwapped, this,
        [this, generation] { runOverlayHide(generation); }, Qt::QueuedConnection);
    m_overlayHideFallback.start();
}

void ScrcpyWindowHost::cancelOverlayHide() {
    ++m_hideGeneration;
    disconnect(m_frameSwapConnection);
    m_frameSwapConnection = {};
    m_overlayHideFallback.stop();
}

void ScrcpyWindowHost::runOverlayHide(quint64 generation) {
    if (generation != m_hideGeneration || !m_overlayActive)
        return;
    cancelOverlayHide();
#ifdef Q_OS_WIN
    const HWND child = reinterpret_cast<HWND>(m_child);
    if (matchesSession(child, m_pid, m_title))
        ShowWindow(child, SW_HIDE);
#endif
}

void ScrcpyWindowHost::clearBackingFrame() {
    if (!m_backingActive)
        return;
    m_backingActive = false;
    m_backingFrame = {};
    m_backingRect = {};
    emit backingFrameChanged();
}

void ScrcpyWindowHost::scheduleBackingClear() {
    ++m_backingClearGeneration;
    const quint64 generation = m_backingClearGeneration;
    auto *quick = qobject_cast<QQuickWindow *>(m_window.data());
    if (!quick) {
        // A plain QWindow presents no Qt frame; clear the backing right away.
        runBackingClear(generation);
        return;
    }
    // The restored child repaints behind the backing image, so keep the frame
    // for one more swap to avoid a dark flash before SDL presents again.
    quick->requestUpdate();
    disconnect(m_backingClearSwapConnection);
    m_backingClearSwapConnection = connect(quick, &QQuickWindow::frameSwapped, this,
        [this, generation] { runBackingClear(generation); }, Qt::QueuedConnection);
    m_backingClearFallback.start();
}

void ScrcpyWindowHost::cancelBackingClear() {
    ++m_backingClearGeneration;
    disconnect(m_backingClearSwapConnection);
    m_backingClearSwapConnection = {};
    m_backingClearFallback.stop();
}

void ScrcpyWindowHost::runBackingClear(quint64 generation) {
    if (generation != m_backingClearGeneration || !m_backingActive || m_overlayActive)
        return;
    cancelBackingClear();
    clearBackingFrame();
}

void ScrcpyWindowHost::synchronize() {
#ifdef Q_OS_WIN
    const HWND child = reinterpret_cast<HWND>(m_child);
    if (!matchesSession(child, m_pid, m_title))
        return;
    if (!m_window) {
        cancelOverlayHide();
        cancelBackingClear();
        ShowWindow(child, SW_HIDE);
        restoreChildInput();
        clearBackingFrame();
        return;
    }
    const HWND parent = reinterpret_cast<HWND>(m_window->winId());
    if (GetParent(child) != parent && !attach(child, parent)) {
        // A window destroyed during the attach will be rediscovered on the next tick.
        if (matchesSession(child, m_pid, m_title))
            fail(QStringLiteral("无法将 scrcpy 投屏窗口嵌入工作台。"));
        return;
    }
    const qreal dpr = m_window->devicePixelRatio();
    const QRect rect = videoRect(m_rect, dpr, videoSize());
    // The backing surface must track the exact native video geometry, in
    // logical parent coordinates, including resizes that settle while the
    // overlay keeps the child hidden.
    const QRectF logicalBackingRect(rect.x() / dpr, rect.y() / dpr,
                                    rect.width() / dpr, rect.height() / dpr);
    if (m_backingActive && logicalBackingRect != m_backingRect) {
        m_backingRect = logicalBackingRect;
        emit backingFrameChanged();
    }
    const bool visible = m_visible && !rect.isEmpty() && m_window->isVisible()
                         && m_window->windowState() != Qt::WindowMinimized;
    // Compare the child's own visibility bit even while its parent is hidden.
    const bool shown = (GetWindowLongPtrW(child, GWL_STYLE) & WS_VISIBLE) != 0;
    if (visible && m_overlayActive) {
        // In-app pickers render above the child, so lower it behind the Qt
        // overlay: block input and hand the last frame to the backing surface.
        // Only undo a disable that we applied, never one scrcpy set itself.
        if (IsWindowEnabled(child))
            m_disabledByHost = !EnableWindow(child, FALSE) && !IsWindowEnabled(child);
        cancelBackingClear();
        if (!m_backingActive) {
            if (shown) {
                m_backingFrame = captureChildFrame(child);
                if (!m_backingFrame.isNull())
                    m_sessionLastFrame = m_backingFrame;
                m_backingRect = logicalBackingRect;
                ++m_backingRevision;
                m_backingActive = true;
                emit backingFrameChanged();
            } else if (!m_sessionLastFrame.isNull()) {
                // Returning to a hidden child (e.g. switching back to the
                // scrcpy tab while navigation hints are already open) restores
                // the cached frame immediately, without a native repaint.
                m_backingFrame = m_sessionLastFrame;
                m_backingRect = logicalBackingRect;
                ++m_backingRevision;
                m_backingActive = true;
                emit backingFrameChanged();
            }
        }
        // A menu can reopen before the previous backing frame is cleared.
        // Reuse that frame, but still hide the child restored on dismissal.
        if (shown && !m_overlayHideFallback.isActive())
            scheduleOverlayHide();
        // A child attached or replaced while the overlay is active stays hidden
        // and disabled; geometry changes only settle once the overlay clears.
    } else {
        cancelOverlayHide();
        restoreChildInput();
        if (!visible) {
            cancelBackingClear();
            if (shown) {
                // Cache the last frame before the tab switch hides the child so
                // returning behind an open overlay shows it immediately.
                const QImage last = captureChildFrame(child);
                if (!last.isNull())
                    m_sessionLastFrame = last;
                ShowWindow(child, SW_HIDE);
            }
            clearBackingFrame();
        } else {
            if (!shown || !hasGeometry(child, parent, rect)) {
                SetWindowPos(child, shown ? nullptr : HWND_TOP, rect.x(), rect.y(), rect.width(), rect.height(),
                             (shown ? SWP_NOZORDER : 0) | SWP_NOACTIVATE | SWP_SHOWWINDOW);
                if (!shown) {
                    InvalidateRect(child, nullptr, FALSE);
                    UpdateWindow(child);
                }
            }
            const int cornerRadius = qMax(0, qRound(12.0 * dpr));
            if (rect.size() != m_regionSize || cornerRadius != m_regionRadius) {
                const int diam = cornerRadius * 2;
                HRGN rgn = CreateRoundRectRgn(0, 0, rect.width() + 1, rect.height() + 1, diam, diam);
                if (rgn) {
                    if (SetWindowRgn(child, rgn, TRUE) == 0)
                        DeleteObject(rgn);
                    m_regionSize = rect.size();
                    m_regionRadius = cornerRadius;
                }
            }
            if (m_backingActive && qobject_cast<QQuickWindow *>(m_window.data())) {
                // Keep the backing image behind the child for one more frame
                // swap so its first presented frame lands before it disappears.
                scheduleBackingClear();
            } else {
                clearBackingFrame();
            }
        }
    }
    if (!m_embedded && GetParent(child) == parent && matchesSession(child, m_pid, m_title)) {
        m_embedded = true;
        emit embedded(m_pid, m_title);
    }
#endif
}

void ScrcpyWindowHost::fail(const QString &message) {
    cancelOverlayHide();
    cancelBackingClear();
    m_timer.stop();
    restoreChildInput();
    clearBackingFrame();
    m_sessionLastFrame = {};
    m_child = 0;
    emit embeddingFailed(m_pid, m_title, message);
}
