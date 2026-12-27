#include "platform/scrcpy_window_host.h"

#include <QElapsedTimer>
#include <QGuiApplication>
#include <QProcess>
#include <QQuickWindow>
#include <QScopeGuard>
#include <QThread>
#include <QUuid>
#include <windows.h>

namespace {
constexpr auto fixtureClass = L"FastCmdScrcpyTestWindow";
constexpr UINT replaceWindow = WM_APP + 1;

HWND createFixture(const wchar_t *title) {
    return CreateWindowExW(WS_EX_TOOLWINDOW, fixtureClass, title, WS_POPUP | WS_VISIBLE,
                           -30000, -30000, 1, 1, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
}

LRESULT CALLBACK fixtureEvents(HWND window, UINT message, WPARAM w, LPARAM l) {
    if (message == replaceWindow) {
        wchar_t title[128]{};
        GetWindowTextW(window, title, 128);
        if (createFixture(title)) DestroyWindow(window);
        return 0;
    }
    return DefWindowProcW(window, message, w, l);
}

int runFixture(const QString &title) {
    WNDCLASSW type{};
    type.lpfnWndProc = fixtureEvents;
    type.hInstance = GetModuleHandleW(nullptr);
    type.lpszClassName = fixtureClass;
    if (!RegisterClassW(&type) || !createFixture(title.toStdWString().c_str())) return 1;
    return QGuiApplication::exec();
}

template<typename Check>
bool waitFor(Check check, int timeoutMs = 4000) {
    QElapsedTimer elapsed;
    elapsed.start();
    do {
        QCoreApplication::processEvents();
        if (check()) return true;
        QThread::msleep(10);
    } while (elapsed.elapsed() < timeoutMs);
    return false;
}

QRect childGeometry(HWND parent, HWND child) {
    RECT rect{};
    POINT origin{};
    if (!GetWindowRect(child, &rect) || !ClientToScreen(parent, &origin)) return {};
    return {rect.left - origin.x, rect.top - origin.y, rect.right - rect.left, rect.bottom - rect.top};
}

int failure(const char *message) {
    qCritical("%s", message);
    return 1;
}
}

int main(int argc, char **argv) {
    QGuiApplication app(argc, argv);
    if (app.arguments().size() == 3 && app.arguments().at(1) == "--fixture")
        return runFixture(app.arguments().at(2));

    QQuickWindow::setGraphicsApi(QSGRendererInterface::Software);
    QQuickWindow host;
    host.setGeometry(-30000, -30000, 400, 300);
    host.show();
    const HWND parent = reinterpret_cast<HWND>(host.winId());
    // Qt may already set this style; clear it to exercise attach's repair path.
    SetWindowLongPtrW(parent, GWL_STYLE, GetWindowLongPtrW(parent, GWL_STYLE) & ~WS_CLIPCHILDREN);
    if (GetWindowLongPtrW(parent, GWL_STYLE) & WS_CLIPCHILDREN)
        return failure("Could not clear the host clipping style for the test");
    const auto title = QUuid::createUuid().toString(QUuid::WithoutBraces);
    const auto wideTitle = title.toStdWString();

    QProcess fixture;
    // The fixture communicates through its window only, so it needs no private pipes.
    fixture.setInputChannelMode(QProcess::ForwardedInputChannel);
    fixture.setProcessChannelMode(QProcess::ForwardedChannels);
    fixture.start(app.applicationFilePath(), {"--fixture", title});
    if (!fixture.waitForStarted()) return failure("Could not start the projection fixture");
    const auto cleanup = qScopeGuard([&] { fixture.kill(); fixture.waitForFinished(); });
    HWND child = nullptr;
    if (!waitFor([&] { child = FindWindowW(fixtureClass, wideTitle.c_str()); return child; }))
        return failure("Fixture window did not appear");

    ScrcpyWindowHost projection;
    const auto fixturePid = static_cast<quint32>(fixture.processId());
    int embeddedCount = 0;
    quint32 embeddedPid = 0;
    QString embeddedTitle;
    QObject::connect(&projection, &ScrcpyWindowHost::embedded,
                     [&](quint32 pid, const QString &name) {
                         ++embeddedCount;
                         embeddedPid = pid;
                         embeddedTitle = name;
                     });
    projection.setHostWindow(&host);
    const QRect initialArea(20, 30, 200, 160);
    projection.setGeometry(initialArea, true);
    projection.setSession(GetCurrentProcessId(), title);
    if (waitFor([&] { return GetParent(child) == parent; }, 300) || embeddedCount != 0)
        return failure("Attached to a window owned by another PID");
    projection.setSession(fixturePid, title);
    projection.observeOutput(QStringLiteral("INFO: Texture: 1000x1000"));
    if (!waitFor([&] { return GetParent(child) == parent && IsWindowVisible(child); }))
        return failure("Projection did not appear inside the workbench");
    if (embeddedCount != 1 || embeddedPid != fixturePid || embeddedTitle != title)
        return failure("Embedding did not identify the active projection session");
    if (!(GetWindowLongPtrW(parent, GWL_STYLE) & WS_CLIPCHILDREN))
        return failure("Projection host did not clip native child windows");
    const LONG_PTR childStyle = GetWindowLongPtrW(child, GWL_STYLE);
    if (!(childStyle & WS_CHILD) || !(childStyle & WS_CLIPSIBLINGS) || (childStyle & WS_POPUP))
        return failure("Projection did not have the expected native child styles");
    const auto scaled = [&](int logical) { return qRound(logical * host.devicePixelRatio()); };
    const qreal dpr = host.devicePixelRatio();
    const int side = scaled(160);
    const QRect centered(scaled(20) + (scaled(200) - side) / 2, scaled(30), side, side);
    if (!waitFor([&] { return childGeometry(parent, child) == centered; }))
        return failure("Projection was not centered at the expected native pixel size");

    const POINT center{centered.center().x(), centered.center().y()};
    const auto hitChild = [&] {
        return ChildWindowFromPointEx(parent, center, CWP_SKIPDISABLED | CWP_SKIPINVISIBLE);
    };
    if (hitChild() != child)
        return failure("Projection did not initially receive input");

    // Overlay handoff: the in-app picker lowers the projection behind a backing frame.
    projection.setGeometry(initialArea, true, true);
    if (!waitFor([&] {
            return !IsWindowVisible(child) && projection.backingActive()
                   && !projection.backingFrame().isNull();
        }))
        return failure("Overlay did not lower the projection behind a backing frame");
    if (projection.backingRevision() == 0)
        return failure("Overlay backing frame did not publish a revision");
    const QRectF logicalCentered(centered.x() / dpr, centered.y() / dpr,
                                  centered.width() / dpr, centered.height() / dpr);
    if (projection.backingRect() != logicalCentered)
        return failure("Overlay backing frame did not track the exact projection geometry");
    if (childGeometry(parent, child) != centered)
        return failure("Overlay handoff moved the projection geometry");
    if (IsWindowEnabled(child) || !IsWindowEnabled(parent) || hitChild() == child)
        return failure("Overlay did not block only the projection input while handing off");

    // A terminal menu can open a dialog in the same event, before the next
    // Qt Quick frame clears the backing image from the dismissed menu.
    const auto revision = projection.backingRevision();
    projection.setGeometry(initialArea, true);
    if (!IsWindowVisible(child) || !projection.backingActive())
        return failure("Expected the restored child to overlap the deferred backing clear");
    projection.setGeometry(initialArea, true, true);
    if (!waitFor([&] { return !IsWindowVisible(child) && !IsWindowEnabled(child); }))
        return failure("The projection covered an overlay reopened before the next frame");
    if (!projection.backingActive() || projection.backingRevision() != revision)
        return failure("Reopening an overlay discarded its backing frame");

    projection.setHostWindow(nullptr);
    if (IsWindowVisible(child) || !IsWindowEnabled(child) || projection.backingActive())
        return failure("Removing the host did not release the projection and clear the backing frame");
    projection.setHostWindow(&host);
    // Reattaching while the overlay stays active restores the cached session
    // frame immediately, keeping the native child lowered and disabled.
    if (IsWindowVisible(child) || IsWindowEnabled(child) || !projection.backingActive()
        || projection.backingFrame().isNull() || projection.backingRect() != logicalCentered)
        return failure("Reattaching the host did not restore the overlay handoff");
    projection.setGeometry(initialArea, true);
    if (!waitFor([&] { return IsWindowVisible(child) && !projection.backingActive(); }))
        return failure("Closing the overlay did not restore the projection and clear the backing");
    if (!IsWindowEnabled(child) || hitChild() != child)
        return failure("Closing the overlay did not restore projection input");

    EnableWindow(child, FALSE);
    projection.setGeometry(initialArea, true, true);
    projection.setGeometry(initialArea, true);
    if (IsWindowEnabled(child))
        return failure("Closing a picker enabled a previously disabled projection");
    EnableWindow(child, TRUE);

    // Leaving the scrcpy tab captures the last frame before the child hides.
    projection.setGeometry({}, false);
    if (!waitFor([&] { return !IsWindowVisible(child); })) return failure("Projection stayed visible");
    // Returning while the overlay is already active (Alt+num with the
    // navigation hints open) restores the cached frame immediately behind the
    // hidden native child, with the exact backing geometry.
    projection.setGeometry(initialArea, true, true);
    if (IsWindowVisible(child) || IsWindowEnabled(child))
        return failure("Returning with the overlay active showed or enabled the projection");
    if (!projection.backingActive() || projection.backingFrame().isNull())
        return failure("Returning with the overlay active did not restore the cached frame");
    if (projection.backingRect() != logicalCentered)
        return failure("The restored backing frame lost the exact projection geometry");
    projection.setGeometry(initialArea, true);
    if (!waitFor([&] { return IsWindowVisible(child) && !projection.backingActive(); }))
        return failure("Closing the overlay did not restore the projection and clear the backing");
    projection.setGeometry(QRect(10, 10, 80, 80), true);
    const QRect resized(scaled(10), scaled(10), scaled(80), scaled(80));
    if (!waitFor([&] { return IsWindowVisible(child) && childGeometry(parent, child) == resized; }))
        return failure("Projection did not follow host visibility and geometry");

    host.hide();
    if (!waitFor([&] { return !(GetWindowLongPtrW(child, GWL_STYLE) & WS_VISIBLE); }))
        return failure("Projection stayed enabled after its host was hidden");
    host.show();
    if (!waitFor([&] { return IsWindowVisible(child); })) return failure("Host restore left projection hidden");

    // A replacement window attaching while the overlay is active stays hidden
    // and disabled, and keeps the previously captured backing frame.
    projection.setGeometry(QRect(10, 10, 80, 80), true, true);
    if (!waitFor([&] { return !IsWindowVisible(child) && projection.backingActive(); }))
        return failure("Overlay did not lower the projection before replacement");
    if (!PostMessageW(child, replaceWindow, 0, 0)) return failure("Could not request a replacement window");
    HWND replacement = nullptr;
    if (!waitFor([&] {
            replacement = FindWindowExW(parent, nullptr, fixtureClass, wideTitle.c_str());
            return replacement && replacement != child && !IsWindowVisible(replacement)
                   && !IsWindowEnabled(replacement) && projection.backingActive();
        }))
        return failure("Replacement projection window was not attached under the overlay");
    projection.setGeometry(QRect(10, 10, 80, 80), true);
    if (!waitFor([&] {
            return IsWindowVisible(replacement) && IsWindowEnabled(replacement)
                   && !projection.backingActive() && childGeometry(parent, replacement) == resized;
        }))
        return failure("Clearing the overlay did not restore the replacement projection");
    projection.setSession(fixturePid, title);
    if (embeddedCount != 1)
        return failure("A session reported embedding again after a resize or window replacement");
    projection.setSession(0, {});
    const auto clearedSize = projection.videoSize();
    projection.observeOutput(QStringLiteral("Texture: 1080x2400\n"));
    if (projection.videoSize() != clearedSize)
        return failure("Late output changed the video size after the session was cleared");
    if (IsWindowVisible(replacement) || !IsWindowEnabled(replacement))
        return failure("Clearing the projection session did not hide and release the child");

    if (!PostMessageW(replacement, replaceWindow, 0, 0))
        return failure("Could not create a fixture for a new session");
    // The cleared session must not resurrect the previous session's last
    // frame: the new window attaches hidden under a still-open overlay with
    // no cached frame available.
    projection.setGeometry(initialArea, true, true);
    projection.setSession(fixturePid, title);
    if (!waitFor([&] { return embeddedCount == 2; }))
        return failure("A new projection session did not report successful embedding");
    HWND fresh = nullptr;
    if (!waitFor([&] {
            fresh = FindWindowExW(parent, nullptr, fixtureClass, wideTitle.c_str());
            return fresh && fresh != replacement;
        }))
        return failure("The new projection session did not attach its window");
    if (IsWindowVisible(fresh) || IsWindowEnabled(fresh))
        return failure("A new session window did not stay lowered behind the overlay");
    if (projection.backingActive() || !projection.backingFrame().isNull())
        return failure("A new session resurrected the previous session's last frame");
    projection.setGeometry(initialArea, true);
    if (!waitFor([&] { return IsWindowVisible(fresh) && IsWindowEnabled(fresh); }))
        return failure("Closing the overlay did not restore the new session projection");
    return 0;
}
