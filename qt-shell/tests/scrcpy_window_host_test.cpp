#include "platform/scrcpy_window_host.h"

#include <QElapsedTimer>
#include <QGuiApplication>
#include <QProcess>
#include <QScopeGuard>
#include <QThread>
#include <QUuid>
#include <QWindow>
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

    QWindow host;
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
    fixture.start(app.applicationFilePath(), {"--fixture", title});
    if (!fixture.waitForStarted()) return failure("Could not start the projection fixture");
    const auto cleanup = qScopeGuard([&] { fixture.kill(); fixture.waitForFinished(); });
    HWND child = nullptr;
    if (!waitFor([&] { child = FindWindowW(fixtureClass, wideTitle.c_str()); return child; }))
        return failure("Fixture window did not appear");

    ScrcpyWindowHost projection;
    projection.setHostWindow(&host);
    projection.setGeometry(QRect(20, 30, 200, 160), true);
    projection.setSession(GetCurrentProcessId(), title);
    if (waitFor([&] { return GetParent(child) == parent; }, 300))
        return failure("Attached to a window owned by another PID");
    projection.setSession(static_cast<quint32>(fixture.processId()), title);
    projection.observeOutput(QStringLiteral("INFO: Texture: 1000x1000"));
    if (!waitFor([&] { return GetParent(child) == parent && IsWindowVisible(child); }))
        return failure("Projection did not appear inside the workbench");
    if (!(GetWindowLongPtrW(parent, GWL_STYLE) & WS_CLIPCHILDREN))
        return failure("Projection host did not clip native child windows");
    const LONG_PTR childStyle = GetWindowLongPtrW(child, GWL_STYLE);
    if (!(childStyle & WS_CHILD) || !(childStyle & WS_CLIPSIBLINGS) || (childStyle & WS_POPUP))
        return failure("Projection did not have the expected native child styles");
    const auto scaled = [&](int logical) { return qRound(logical * host.devicePixelRatio()); };
    const int side = scaled(160);
    const QRect centered(scaled(20) + (scaled(200) - side) / 2, scaled(30), side, side);
    if (!waitFor([&] { return childGeometry(parent, child) == centered; }))
        return failure("Projection was not centered at the expected native pixel size");

    projection.setGeometry({}, false);
    if (!waitFor([&] { return !IsWindowVisible(child); })) return failure("Projection stayed visible");
    projection.setGeometry(QRect(10, 10, 80, 80), true);
    const QRect resized(scaled(10), scaled(10), scaled(80), scaled(80));
    if (!waitFor([&] { return IsWindowVisible(child) && childGeometry(parent, child) == resized; }))
        return failure("Projection did not follow host visibility and geometry");

    host.hide();
    if (!waitFor([&] { return !(GetWindowLongPtrW(child, GWL_STYLE) & WS_VISIBLE); }))
        return failure("Projection stayed enabled after its host was hidden");
    host.show();
    if (!waitFor([&] { return IsWindowVisible(child); })) return failure("Host restore left projection hidden");

    if (!PostMessageW(child, replaceWindow, 0, 0)) return failure("Could not request a replacement window");
    HWND replacement = nullptr;
    if (!waitFor([&] {
            replacement = FindWindowExW(parent, nullptr, fixtureClass, wideTitle.c_str());
            return replacement && replacement != child && IsWindowVisible(replacement)
                   && childGeometry(parent, replacement) == resized;
        }))
        return failure("Replacement projection window was not attached");
    projection.setSession(0, {});
    if (!waitFor([&] { return !IsWindowVisible(replacement); }))
        return failure("Clearing the projection session left the child visible");
    return 0;
}
