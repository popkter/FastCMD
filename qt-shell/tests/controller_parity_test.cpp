#include "rust_bridge.h"
#include "controllers/android_controller.h"
#include "controllers/app_controller.h"
#include "controllers/developer_console_controller.h"
#include "controllers/floating_launcher_controller.h"
#include "controllers/plugin_controller.h"
#include "controllers/preset_controller.h"
#include "controllers/settings_controller.h"
#include "controllers/scrcpy_display_controller.h"
#include "controllers/update_controller.h"
#include "controllers/video_preview_controller.h"
#include "platform/single_instance.h"
#include "platform/window_chrome.h"

#include <QApplication>
#include <QClipboard>
#include <QCryptographicHash>
#include <QDir>
#include <QDirIterator>
#include <QElapsedTimer>
#include <QEvent>
#include <QFile>
#include <QKeyEvent>
#include <QProcess>
#include <QQuickImageProvider>
#include <QRegularExpression>
#include <QScreen>
#include <QScopeGuard>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QThread>
#include <QUrl>
#include <QUuid>
#include <memory>
#include <QWindow>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <stdexcept>

struct AndroidControllerTestAccess {
    static void discover(AndroidController &controller, const QStringList &serials) {
        controller.m_devices.clear();
        for (const auto &serial : serials)
            controller.m_devices.append(QVariantMap{{"serial", serial}, {"available", true}});
        controller.reconcileSelection();
        emit controller.stateChanged();
    }
};

struct UpdateControllerTestAccess {
    static void finishCheck(UpdateController &controller, const RustResult &result, bool manual = true) {
        // Exercise the real completion path without a GitHub request. Pending
        // restoration still goes through the live Rust bridge and its checks.
        controller.m_checking = true;
        controller.setState(QStringLiteral("checking"), QStringLiteral("Offline check fixture"));
        controller.finishCheck(result, manual);
    }
};

namespace {
// Unlike assert(), these checks remain active in the Release desktop build.
void check(bool result, const char *expression, int line, const QString &detail = {}) {
    if (!result)
        throw std::runtime_error(QString("%1:%2: %3 %4").arg(__FILE__).arg(line)
            .arg(QString::fromUtf8(expression), detail).toStdString());
}
#define CHECK(expr) check(bool(expr), #expr, __LINE__)
#define CHECK_INFO(expr, detail) check(bool(expr), #expr, __LINE__, detail)
template<class Predicate> bool waitFor(Predicate predicate, int timeout = 15000) {
    QElapsedTimer timer;
    timer.start();
    do {
        QCoreApplication::processEvents(QEventLoop::AllEvents, 20);
        if (predicate()) return true;
        QThread::msleep(10);
    } while (timer.elapsed() < timeout);
    return false;
}
#define WAIT(expr) CHECK(waitFor([&] { return (expr); }))
// Restricted CI runners can supply a writable parent for isolated workspaces.
// QTemporaryDir's private Windows ACL otherwise excludes restricted test tokens.
struct WorkspaceDirectory {
    std::unique_ptr<QTemporaryDir> temporary;
    QString isolatedPath;
    WorkspaceDirectory() {
        const auto parent = qEnvironmentVariable("FASTCMD_TEST_WORKSPACE_ROOT");
        if (parent.isEmpty()) {
            temporary = std::make_unique<QTemporaryDir>();
        } else {
            const QDir root(parent);
            const auto name = QStringLiteral("controller-test-") + QUuid::createUuid().toString(QUuid::WithoutBraces);
            if (root.isAbsolute() && root.mkdir(name))
                isolatedPath = root.absoluteFilePath(name);
        }
    }
    ~WorkspaceDirectory() {
        if (!isolatedPath.isEmpty()) QDir(isolatedPath).removeRecursively();
    }
    bool isValid() const { return temporary ? temporary->isValid() : !isolatedPath.isEmpty(); }
    QString path() const { return temporary ? temporary->path() : isolatedPath; }
    QString filePath(const QString &name) const { return QDir(path()).filePath(name); }
};
struct Workspace {
    WorkspaceDirectory directory;
    RustBridge bridge;
    QString resourceDirectory;
    QJsonArray startupPlugins;
    QJsonObject startupConfig;
    explicit Workspace(const QString &resources = QStringLiteral(FASTCMD_TEST_RESOURCES),
                       bool installedLayout = false, const QString &seedRoot = {}) {
        CHECK(directory.isValid());
        if (!seedRoot.isEmpty()) {
            // Mirror the installer's seed layout into this test's fresh data
            // directory before Rust startup activates the managed runtimes.
            for (const auto &kind : {"python", "powershell", "android", "ffmpeg"}) {
                const QDir source(QDir(seedRoot).filePath(QString(kind) + "/seed"));
                CHECK_INFO(QFileInfo(source.filePath("package.json")).isFile(), source.path());
                CHECK(QFileInfo(source.filePath("runtime")).isDir());
                QDirIterator files(source.path(), QDir::Files | QDir::Hidden, QDirIterator::Subdirectories);
                while (files.hasNext()) {
                    const auto path = files.next();
                    CHECK(!QFileInfo(path).isSymLink());
                    const auto target = directory.filePath(QString("plugins/%1/seed/").arg(kind) + source.relativeFilePath(path));
                    CHECK(QDir().mkpath(QFileInfo(target).absolutePath()));
                    CHECK_INFO(QFile::copy(path, target), target);
                }
            }
        }
        auto resourceRoot = resources;
        if (installedLayout) {
            // A source checkout deliberately permits development tools on PATH.
            // Copy the controller fixtures outside that layout to exercise the
            // same managed-only media resolver as a distributed application.
            resourceRoot = directory.filePath("resources");
            for (const auto &folder : {"tools", "themes", "help"}) {
                const QDir source(QDir(resources).filePath(folder));
                QDirIterator files(source.path(), QDir::Files, QDirIterator::Subdirectories);
                while (files.hasNext()) {
                    const auto path = files.next();
                    const auto target = QDir(resourceRoot).filePath(QString(folder) + "/" + source.relativeFilePath(path));
                    CHECK(QDir().mkpath(QFileInfo(target).absolutePath()));
                    CHECK(QFile::copy(path, target));
                }
            }
        }
        QString error;
        CHECK_INFO(bridge.initialize(resourceRoot, directory.path(), &error), error);
        resourceDirectory = resourceRoot;
        startupConfig = call("get_config").toObject();
        if (!seedRoot.isEmpty()) startupPlugins = call("list_plugins").toArray();
        // Never stop or query a user's real ADB server/device, even if adb is on PATH.
        auto config = startupConfig;
        auto android = config["android"].toObject();
        android["provider"] = "custom";
        android["custom_executable"] = directory.filePath("missing-adb.exe");
        config["android"] = android;
        call("save_config", {{"config", config}});
    }
    QJsonValue call(const QString &method, const QJsonObject &args = {}) {
        const auto result = bridge.invoke(method, args);
        CHECK_INFO(result.ok, method + ": " + result.errorMessage);
        return result.value;
    }
};
QString idOf(const QVariantMap &map) { return map.value("id").toString(); }
QString selectedId(AppController &app) { return idOf(app.selectedTool()); }
QVariantMap row(const QVariantList &rows, const QString &key, const QString &id) {
    for (const auto &entry : rows)
        if (entry.toMap().value(key).toString() == id) return entry.toMap();
    return {};
}
void writeFile(const QString &path, const QByteArray &bytes) {
    QFile file(path);
    CHECK(file.open(QIODevice::WriteOnly));
    CHECK(file.write(bytes) == bytes.size());
}
QByteArray readFile(const QString &path) {
    QFile file(path);
    CHECK(file.open(QIODevice::ReadOnly));
    return file.readAll();
}
void terminalRuntimeRefresh() {
    Workspace w;
    PluginController plugins(&w.bridge);
    DeveloperConsoleController console(&w.bridge, w.directory.path());
    QObject::connect(&plugins, &PluginController::completed, &console,
        [&](const QString &plugin, bool, const QString &) {
            if (plugin == "powershell" || plugin == "python") console.refreshPlugin();
        });

    const auto path = w.directory.filePath("probe-fails.exe");
    auto config = w.call("get_config").toObject();
    auto powershell = config["powershell"].toObject();
    powershell["provider"] = "custom";
    powershell["custom_executable"] = path;
    config["powershell"] = powershell;
    w.call("save_config", {{"config", config}});
    console.refreshPlugin();
#ifdef Q_OS_WIN
    CHECK(!console.pluginInstalled());
    CHECK(!console.pluginInstallStatus().isEmpty());
#endif
    // A valid executable with a failing version probe avoids Windows bad-image
    // dialogs when CTest enables interactive debugging. Resolution still succeeds.
    CHECK(QFile::copy(QCoreApplication::applicationFilePath(), path));
    CHECK(!w.bridge.invoke("probe_runtime", {{"kind", "powershell"}}).ok);
    plugins.refresh();
    console.refreshPlugin();
    CHECK(row(plugins.plugins(), "id", "powershell").value("available").toBool());
    CHECK(console.pluginInstalled() && console.canCreateTerminalTab());
    CHECK(console.pluginInstallStatus().isEmpty());
    CHECK(QFileInfo(console.pluginDirectory()).canonicalFilePath() == QFileInfo(w.directory.path()).canonicalFilePath());
    CHECK(console.requestTerminalAccess());

    bool completed = false;
    QObject::connect(&plugins, &PluginController::completed, &console,
        [&](const QString &plugin, bool success, const QString &) {
            if (plugin == "powershell" || plugin == "python") completed = success;
        });
    CHECK(plugins.configureRuntime("powershell", "managed", "", ""));
    WAIT(completed);
#ifdef Q_OS_WIN
    CHECK(console.pluginInstalled() == row(plugins.plugins(), "id", "powershell").value("available").toBool());
#endif
    const auto managedPath = row(plugins.plugins(), "id", "powershell").value("path").toString();
    if (!managedPath.isEmpty())
        CHECK(console.pluginDirectory() == QFileInfo(managedPath).absolutePath());

    config = w.call("get_config").toObject();
    auto python = config["python"].toObject();
    python["provider"] = "custom";
    python["custom_executable"] = path;
    config["python"] = python;
    w.call("save_config", {{"config", config}});
    console.refreshPlugin();
    CHECK(QFileInfo(console.pythonExecutable()).canonicalFilePath() == QFileInfo(path).canonicalFilePath());
    completed = false;
    CHECK(plugins.configureRuntime("python", "managed", "", ""));
    WAIT(completed);
    const auto pythonPath = row(plugins.plugins(), "id", "python").value("path").toString();
    CHECK(console.pythonExecutable() == (pythonPath.isEmpty() ? QStringLiteral("不可用") : pythonPath));
    console.shutdown();
}
void terminal() {
    Workspace w;
    DeveloperConsoleController console(&w.bridge, w.directory.path());
    CHECK(console.requestTerminalAccess());
    CHECK(!console.cancelPowerShellPluginInstall()); // Idle cancellation is a no-op.
    CHECK(console.activeTerminalDirectory().isEmpty());
    CHECK(console.activeTerminalTabIndex() == -1);
    CHECK(!console.terminalSidebarCollapsed());
    console.toggleTerminalSidebar();
    CHECK(console.terminalSidebarCollapsed());
    console.setTerminalSidebarCollapsed(false);
    CHECK(!console.terminalSidebarCollapsed());
    console.setTerminalSidebarCollapsed(true);
    console.setTerminalTabLayout(QStringLiteral("horizontal"));
    CHECK(console.terminalTabLayout() == QStringLiteral("horizontal"));
    CHECK(console.terminalSidebarCollapsed());
    console.setTerminalTabLayout(QStringLiteral("vertical"));
    CHECK(console.terminalTabLayout() == QStringLiteral("vertical"));
    CHECK(!console.terminalSidebarCollapsed());
    CHECK(console.copyTextToClipboard(w.directory.path()));
    CHECK(QApplication::clipboard()->text() == w.directory.path());
    CHECK(!console.openDirectoryInExplorer(QString()));
    console.ensureStarted();
    WAIT(console.running());
    const auto first = console.activeTerminalTabId();
    CHECK(!first.isEmpty());
    CHECK(console.activeTerminalTabIndex() == 0);
    CHECK(QDir::cleanPath(console.activeTerminalDirectory()) == QDir::cleanPath(w.directory.path()));
    CHECK(console.createTerminalTab());
    const auto second = console.activeTerminalTabId();
    CHECK(first != second);
    CHECK(console.activeTerminalTabIndex() == 1);
    CHECK(console.createTerminalTab());
    const auto third = console.activeTerminalTabId();
    const auto group = console.createTerminalGroup({first});
    const auto other = console.createTerminalGroup({second});
    CHECK(!group.isEmpty() && !other.isEmpty());
    console.editTerminalGroup(group, "Parity group", "blue");
    CHECK(row(console.terminalTabGroups(), "groupId", group).value("title") == "Parity group");
    console.toggleTerminalGroup(group);
    CHECK(row(console.terminalTabGroups(), "groupId", group).value("collapsed").toBool());
    console.toggleTerminalGroup(group);
    CHECK(!row(console.terminalTabGroups(), "groupId", group).value("collapsed").toBool());
    CHECK(console.moveTerminalItems({}, other, first, -1, true));
    CHECK(console.terminalTabGroups().first().toMap().value("groupId") == other);
    CHECK(console.moveTerminalItems({third}, {}, first, 1, false));
    CHECK(row(console.terminalTabs(), "tabId", third).value("groupId") == group);
    CHECK(console.activateTerminalTab(first));
    CHECK(console.renameTerminalTab(first, "Parity shell"));
    CHECK(row(console.terminalTabs(), "tabId", first).value("title") == "Parity shell");
    console.resizeTerminal(100, 35);
    console.terminalReady();
    QString output;
    QObject::connect(&console, &DeveloperConsoleController::terminalData, &console,
        [&](const QString &id, const QString &text) { if (id == first) output += text; });
    const QString selection = "Write-Output ('PARITY_' + 'TERMINAL')";
    CHECK(console.writeInputToTab(first, selection + "\r"));
    WAIT(output.contains("PARITY_TERMINAL"));
    console.restart();
    WAIT(console.running());
    console.ensureStarted(); // Resume the persisted tabs; do not create duplicates.
    CHECK(console.terminalTabs().size() == 3);
    AndroidController appAndroid(&w.bridge);
    appAndroid.stopAutoRefresh();
    ScrcpyDisplayController displays(&w.bridge, &appAndroid);
    AppController app(&w.bridge, &appAndroid, &displays);
    // This is the same selection -> createCommand handoff used by DeveloperConsole.qml.
    CHECK(app.createCommand("Terminal selection", "", "powershell", selection));
    CHECK(app.selectedTool().value("executor").toMap().value("command") == selection);
    CHECK(console.closeTerminalGroup(other));
    CHECK(console.closeTerminalTab(third));
    CHECK(console.closeTerminalTab(first));
    CHECK(console.terminalTabs().isEmpty());
    console.shutdown();
}
void terminalPersistence() {
    Workspace w;
    const auto namedDirectory = w.directory.filePath("named workspace");
    const auto unnamedDirectory = w.directory.filePath("unnamed workspace");
    CHECK(QDir().mkpath(namedDirectory));
    CHECK(QDir().mkpath(unnamedDirectory));
    const auto savedGroups = [&] {
        const auto document = QJsonDocument::fromJson(readFile(w.directory.filePath("config.json")));
        CHECK(document.isObject());
        return document.object()["terminal"].toObject()["open_groups"].toArray();
    };
    {
        DeveloperConsoleController console(&w.bridge, w.directory.path());
        console.ensureStarted();
        WAIT(console.running());
        const auto ungrouped = console.activeTerminalTabId();
        CHECK(console.renameTerminalTab(ungrouped, "Ephemeral first"));
        CHECK(savedGroups().isEmpty());

        CHECK(console.openTerminalAtDirectory(namedDirectory));
        const auto namedTab = console.activeTerminalTabId();
        CHECK(console.renameTerminalTab(namedTab, "Named shell"));
        const auto namedGroup = console.createTerminalGroup({namedTab});
        CHECK(!namedGroup.isEmpty());
        console.editTerminalGroup(namedGroup, "Working", "blue");
        console.toggleTerminalGroup(namedGroup);
        CHECK(row(console.terminalTabGroups(), "groupId", namedGroup).value("collapsed").toBool());

        CHECK(console.openTerminalAtDirectory(unnamedDirectory));
        const auto unnamedTab = console.activeTerminalTabId();
        CHECK(console.renameTerminalTab(unnamedTab, "Unnamed group shell"));
        const auto unnamedGroup = console.createTerminalGroup({unnamedTab});
        CHECK(!unnamedGroup.isEmpty());
        console.editTerminalGroup(unnamedGroup, "", "slate");
        CHECK(row(console.terminalTabGroups(), "groupId", unnamedGroup).value("persistent").toBool());
        CHECK(row(console.terminalTabs(), "tabId", unnamedTab).value("groupId") == unnamedGroup);

        CHECK(console.createTerminalTab());
        CHECK(console.renameTerminalTab(console.activeTerminalTabId(), "Ephemeral second"));
        CHECK(console.activateTerminalTab(ungrouped));
        CHECK(console.terminalTabs().size() == 4);
        CHECK(console.terminalTabGroups().size() == 2);
        CHECK(row(console.terminalTabs(), "tabId", ungrouped).value("groupId").toString().isEmpty());
        const auto stored = savedGroups();
        CHECK(stored.size() == 2);
        for (const auto &entry : stored) {
            const auto group = entry.toObject();
            CHECK(group["persistent"].toBool());
            CHECK(group["tabs"].toArray().size() == 1);
            CHECK(!group["tabs"].toArray().first().toObject()["active"].toBool());
        }
        console.shutdown();
    }
    w.bridge.shutdown();
    {
        RustBridge bridge;
        QString error;
        CHECK_INFO(bridge.initialize(w.resourceDirectory, w.directory.path(), &error), error);
        DeveloperConsoleController console(&bridge, w.directory.path());
        CHECK(console.activeTerminalTabId().isEmpty());
        console.ensureStarted();
        WAIT(console.running());
        CHECK(console.terminalTabs().size() == 2);
        CHECK(console.terminalTabGroups().size() == 2);
        const auto namedTab = row(console.terminalTabs(), "title", "Named shell");
        const auto unnamedTab = row(console.terminalTabs(), "title", "Unnamed group shell");
        CHECK(!namedTab.isEmpty() && !unnamedTab.isEmpty());
        CHECK(QDir::cleanPath(namedTab.value("directory").toString()) == QDir::cleanPath(namedDirectory));
        CHECK(QDir::cleanPath(unnamedTab.value("directory").toString()) == QDir::cleanPath(unnamedDirectory));
        CHECK(!namedTab.value("groupId").toString().isEmpty());
        CHECK(!unnamedTab.value("groupId").toString().isEmpty());
        const auto namedGroup = row(console.terminalTabGroups(), "groupId", namedTab.value("groupId").toString());
        const auto unnamedGroup = row(console.terminalTabGroups(), "groupId", unnamedTab.value("groupId").toString());
        CHECK(namedGroup.value("title") == "Working" && namedGroup.value("color") == "blue");
        CHECK(namedGroup.value("collapsed").toBool());
        CHECK(unnamedGroup.value("title").toString().isEmpty() && unnamedGroup.value("color") == "slate");
        CHECK(namedGroup.value("persistent").toBool() && unnamedGroup.value("persistent").toBool());
        // The formerly active ungrouped tab is gone; prefer the visible group.
        CHECK(console.activeTerminalTabId() == unnamedTab.value("tabId").toString());
        CHECK(unnamedTab.value("running").toBool());
        console.ensureStarted();
        CHECK(console.terminalTabs().size() == 2);
        const auto groups = console.terminalTabGroups();
        for (const auto &entry : groups)
            CHECK(console.closeTerminalGroup(entry.toMap().value("groupId").toString()));
        CHECK(console.terminalTabs().isEmpty() && console.terminalTabGroups().isEmpty());
        CHECK(savedGroups().isEmpty());
        console.shutdown();
        bridge.shutdown();
    }
    {
        RustBridge bridge;
        QString error;
        CHECK_INFO(bridge.initialize(w.resourceDirectory, w.directory.path(), &error), error);
        DeveloperConsoleController console(&bridge, w.directory.path());
        CHECK(console.terminalTabs().isEmpty());
        console.ensureStarted();
        WAIT(console.running());
        CHECK(console.terminalTabs().size() == 1);
        CHECK(console.terminalTabGroups().isEmpty());
        const auto fresh = console.terminalTabs().first().toMap();
        CHECK(fresh.value("groupId").toString().isEmpty());
        CHECK(fresh.value("title") == "PowerShell");
        CHECK(console.activeTerminalTabId() == fresh.value("tabId").toString());
        CHECK(QDir::cleanPath(console.activeTerminalDirectory()) == QDir::cleanPath(w.directory.path()));
        CHECK(savedGroups().isEmpty());
        console.shutdown();
        bridge.shutdown();
    }
    CHECK(savedGroups().isEmpty());
}
void rememberedParameters() {
    Workspace w;
    QString id;
    {
        AndroidController android(&w.bridge);
        android.stopAutoRefresh();
        ScrcpyDisplayController displays(&w.bridge, &android);
        int cardChanges = 0, mainChanges = 0;
        AppController app(&w.bridge, &android, &displays);
        CHECK(app.createCommand("Remembered", "", "batch", "echo ${name:abc} ${token@secret}"));
        id = selectedId(app);
        auto *session = qobject_cast<ToolSessionController *>(app.createToolSession(id));
        CHECK(session);
        QObject::connect(session, &ToolSessionController::parameterValuesChanged, &app, [&] { ++cardChanges; });
        QObject::connect(&app, &AppController::toolParameterValuesChanged, &app, [&](const QString &tid) {
            if (tid == id) ++mainChanges;
        });
        app.updateParameterValue("name", "working");
        CHECK(cardChanges == 1 && session->parameterValues().value("name") == "working");
        session->updateParameterValue("token", "session-only", true);
        CHECK(mainChanges >= 2 && app.selectedParameterValues().value("token") == "session-only");
        app.updateParameterValue("name", "");
        app.navigate("preset");
        app.selectTool(id);
        CHECK(app.selectedParameterValues().value("name") == "");
        CHECK(app.selectedParameterValues().value("token") == "session-only");
        CHECK(w.call("get_parameter_values", {{"tool_id", id}}).toObject()["name"] == "");
        app.updateParameterValue("name", "timer-flush");
        WAIT(w.call("get_parameter_values", {{"tool_id", id}}).toObject()["name"] == "timer-flush");
        app.updateParameterValue("name", "discard-this");
        session->updateParameterValue("token", "still-pending");
        CHECK(session->resetParameterValue("name"));
        CHECK(w.call("get_parameter_values", {{"tool_id", id}}).toObject()["token"] == "still-pending");
        CHECK(app.selectedParameterValues().value("name") == "abc");
        CHECK(app.selectedParameterValues().value("token") == "still-pending");
        session->updateParameterValue("name", "pending");
        CHECK(app.resetParameterValues());
        CHECK(session->parameterValues().value("name") == "abc");
        CHECK(session->parameterValues().value("token") == "");
        app.updateParameterValue("name", "stale");
        CHECK(app.saveSelected("Remembered", "", "batch", "echo ${name:changed} ${token@secret}"));
        CHECK(session->parameterValues().value("name") == "changed");
        session->updateParameterValue("token", "run-secret", true);
        app.updateParameterValue("name", "run-flush");
        CHECK(app.runSelected(app.selectedParameterValues()));
        CHECK(w.call("get_parameter_values", {{"tool_id", id}}).toObject()["name"] == "run-flush");
        WAIT(session->usageCount() >= 1 && !app.running());
        session->updateParameterValue("token", "not-on-disk", true);
        app.updateParameterValue("name", "destructor-flush");
    }
    CHECK(!readFile(w.directory.filePath("parameter-state.json")).contains("not-on-disk"));
    w.bridge.shutdown();
    RustBridge fresh;
    QString error;
    CHECK_INFO(fresh.initialize(w.resourceDirectory, w.directory.path(), &error), error);
    {
        AndroidController android(&fresh);
        android.stopAutoRefresh();
        ScrcpyDisplayController displays(&fresh, &android);
        AppController app(&fresh, &android, &displays);
        app.selectTool(id);
        CHECK(app.selectedParameterValues().value("name") == "destructor-flush");
        CHECK(app.selectedParameterValues().value("token") == "");
    }
    fresh.shutdown();
}
void primaryNavigation() {
    QWindow window;
    WindowChromeController chrome(&window);
    const auto alt = [&](QEvent::Type type, Qt::KeyboardModifiers modifiers = Qt::NoModifier,
                         bool repeat = false) {
        QKeyEvent event(type, Qt::Key_Alt, modifiers, {}, repeat);
        QCoreApplication::sendEvent(&window, &event);
    };
    alt(QEvent::KeyPress);
    CHECK(chrome.altHeld());
    alt(QEvent::KeyRelease, Qt::AltModifier, true);
    CHECK(chrome.altHeld());
    alt(QEvent::KeyRelease, Qt::AltModifier);
    CHECK(!chrome.altHeld());
    alt(QEvent::KeyPress, Qt::ControlModifier);
    CHECK(!chrome.altHeld());
    QWindow popup;
    popup.setTransientParent(&window);
    alt(QEvent::KeyPress);
    // Alt+Tab away must never leave the terminal tab hints stuck.
    QEvent deactivate(QEvent::WindowDeactivate);
    QCoreApplication::sendEvent(&window, &deactivate);
    QFocusEvent focusOut(QEvent::FocusOut);
    QCoreApplication::sendEvent(&window, &focusOut);
    CHECK(!chrome.altHeld());
    QKeyEvent release(QEvent::KeyRelease, Qt::Key_Alt, Qt::AltModifier);
    QCoreApplication::sendEvent(&popup, &release);
    CHECK(!chrome.altHeld());
    QKeyEvent press(QEvent::KeyPress, Qt::Key_Alt, Qt::NoModifier);
    QWindow unrelated;
    QCoreApplication::sendEvent(&unrelated, &press);
    CHECK(!chrome.altHeld());
    QCoreApplication::sendEvent(&popup, &press);
    CHECK(chrome.altHeld());
    alt(QEvent::KeyRelease, Qt::AltModifier);
    CHECK(!chrome.altHeld());
    alt(QEvent::KeyPress);
    QHideEvent hide;
    QCoreApplication::sendEvent(&window, &hide);
    CHECK(!chrome.altHeld());

    const auto ctrl = [&](QWindow &receiver, QEvent::Type type,
                          Qt::KeyboardModifiers modifiers = Qt::NoModifier, bool repeat = false) {
        QKeyEvent event(type, Qt::Key_Control, modifiers, {}, repeat);
        QCoreApplication::sendEvent(&receiver, &event);
    };
    ctrl(window, QEvent::KeyPress, Qt::NoModifier, true);
    CHECK(!chrome.ctrlHeld());
    ctrl(window, QEvent::KeyPress);
    CHECK(chrome.ctrlHeld() && !chrome.altHeld());
    ctrl(window, QEvent::KeyRelease, Qt::ControlModifier, true);
    CHECK(chrome.ctrlHeld());
    ctrl(window, QEvent::KeyRelease, Qt::ControlModifier);
    CHECK(!chrome.ctrlHeld());
    ctrl(window, QEvent::KeyPress, Qt::AltModifier);
    CHECK(!chrome.ctrlHeld());
    ctrl(unrelated, QEvent::KeyPress);
    CHECK(!chrome.ctrlHeld());
    ctrl(popup, QEvent::KeyPress);
    CHECK(chrome.ctrlHeld());
    ctrl(window, QEvent::KeyRelease, Qt::ControlModifier);
    CHECK(!chrome.ctrlHeld());
    ctrl(window, QEvent::KeyPress);
    ctrl(popup, QEvent::KeyRelease, Qt::ControlModifier);
    CHECK(!chrome.ctrlHeld());
    QEvent *resetEvents[] = {&focusOut, &deactivate, &hide};
    for (QEvent *reset : resetEvents) {
        ctrl(window, QEvent::KeyPress);
        CHECK(chrome.ctrlHeld());
        QCoreApplication::sendEvent(&window, reset);
        CHECK(!chrome.ctrlHeld());
    }

    Workspace w;
    AndroidController android(&w.bridge);
    android.stopAutoRefresh();
    ScrcpyDisplayController displays(&w.bridge, &android);
    AppController app(&w.bridge, &android, &displays);
    app.navigate("custom");
    app.setToolSearchQuery("no_such_parity_tool");
    CHECK(app.toolsModel()->count() == 0);

    const auto items = app.presetNavigationItems();
    QStringList ids;
    for (const auto &item : items) {
        const auto entry = item.toMap();
        ids << idOf(entry);
        CHECK(!entry.value("title").toString().isEmpty());
        CHECK(!entry.value("iconName").toString().isEmpty());
    }
    const QStringList expected{"preset.android.recording", "preset.android.scrcpy",
                               "preset.video_preview", "preset.colors"};
    CHECK(ids == expected);
    for (const auto &item : app.presetMenuItems())
        CHECK(idOf(item.toMap()) != "preset.android.scrcpy");

    QStringList selections;
    QObject::connect(&app, &AppController::selectedToolChanged, &app,
                     [&] { selections << selectedId(app); });
    for (const auto &id : ids) {
        selections.clear();
        app.selectTool(id);
        CHECK(app.section() == "preset");
        CHECK(selections == QStringList{id});
        CHECK(app.presetNavigationItems() == items);
        app.navigate("custom");
        CHECK(app.toolsModel()->count() == 0);
    }
    app.navigate("preset");
    CHECK(selectedId(app) == ids.last());
}
void scripts() {
    Workspace w;
    AndroidController appAndroid(&w.bridge);
    appAndroid.stopAutoRefresh();
    ScrcpyDisplayController displays(&w.bridge, &appAndroid);
    AppController app(&w.bridge, &appAndroid, &displays);
    CHECK(app.toolsReady());
    app.navigate("custom");
    CHECK(app.createCommand("Parity parameters", "", "batch", "echo ${Message:old}"));
    const auto id = selectedId(app);
    const auto parameters = app.selectedTool().value("parameters").toList();
    CHECK(parameters.size() == 1);
    const auto parameter = parameters.first().toMap();
    const auto key = idOf(parameter);
    CHECK(!key.isEmpty());
    const auto session = qobject_cast<ToolSessionController *>(app.createToolSession(id));
    CHECK(session);
    {
        QWindow first, second, third;
        QList<QWindow *> cards{&first, &second, &third};
        for (auto *card : cards) {
            card->setObjectName(QStringLiteral("recentToolWindow"));
            card->resize(420, 560);
            session->attachWindow(card);
            session->placeWindow(QStringLiteral("standard"));
            CHECK(card->screen()->availableGeometry().adjusted(16, 16, -16, -16)
                .contains(card->geometry()));
            for (const auto *previous : cards) {
                if (!previous->isVisible()) continue;
                CHECK(qAbs(card->x() - previous->x()) >= 28 || qAbs(card->y() - previous->y()) >= 28);
            }
            card->show();
        }
        session->attachWindow(nullptr);
    }
    CHECK(session->saveParameterDefaults({{key, "persisted-parity"}}));
    CHECK(session->selectedTool().value("parameters").toList().first().toMap().value("default") == "persisted-parity");
    bool persisted = false;
    QDirIterator files(w.directory.filePath("tools/custom"), {"*.json"}, QDir::Files);
    while (files.hasNext()) {
        const auto doc = QJsonDocument::fromJson(readFile(files.next())).object();
        if (doc["id"].toString() == id) {
            CHECK(doc["parameters"].toArray().first().toObject()["default"].toString() == "persisted-parity");
            CHECK(doc["executor"].toObject()["command"].toString().contains("persisted-parity"));
            persisted = true;
        }
    }
    CHECK(persisted);
    CHECK(app.createCommand("Parity secondary", "", "powershell", "Write-Output 'secondary'"));
    const auto other = selectedId(app);
    app.setToolSearchQuery("Parity parameters");
    CHECK(app.toolsModel()->count() == 1);
    CHECK(app.toolsModel()->data(app.toolsModel()->index(0), ToolListModel::IdRole) == id);
    app.setToolSearchQuery("no_such_parity_tool");
    CHECK(app.toolsModel()->count() == 0);
    app.setToolSearchQuery("");
    CHECK(app.setToolSortMode("name"));
    CHECK(app.toolsModel()->indexOfTool(id) < app.toolsModel()->indexOfTool(other));
    app.navigate("preset");
    CHECK(app.toolsModel()->count() > 0);
    CHECK(app.toolsModel()->indexOfTool(id) == -1);
    app.navigate("custom");
    CHECK(app.setToolSortMode("custom"));
    CHECK(app.moveToolRelative(other, id, false));
    CHECK(app.toolsModel()->data(app.toolsModel()->index(0), ToolListModel::IdRole) == other);
    CHECK(app.previewAndroidDetection("batch", "adb shell getprop", "auto") !=
          app.previewAndroidDetection("batch", "echo hello", "auto"));
    CHECK(session->runSelected({}));
    WAIT(session->consoleText().contains("persisted-parity"));
    WAIT(!session->running() && session->usageCount() >= 1);
    app.selectTool(id);
    CHECK(app.consoleText().contains("persisted-parity"));
    CHECK(app.runSelected({}));
    WAIT(!app.running() && app.consoleText().count(QStringLiteral("── ")) == 2);
    const QRegularExpression runHeader(QStringLiteral("(?m)^── \\d{2}:\\d{2}:\\d{2} · .* ──$"));
    auto headers = runHeader.globalMatch(app.consoleText());
    CHECK(headers.hasNext());
    headers.next();
    CHECK(headers.hasNext());
    const auto secondHeader = headers.next();
    CHECK(!headers.hasNext());
    CHECK(app.consoleText().left(secondHeader.capturedStart()).endsWith(QStringLiteral("\n\n")));
    const auto firstOutput = app.consoleText();
    app.selectTool(other);
    CHECK(app.consoleText().isEmpty());
    app.appendConsoleMessage(QStringLiteral("secondary diagnostic\n"));
    CHECK(app.consoleText() == QStringLiteral("secondary diagnostic\n"));
    CHECK(session->consoleText() == firstOutput);
    CHECK(app.runSelected({}));
    WAIT(app.consoleText().contains("secondary\n"));
    WAIT(!app.running());
    app.clearConsole();
    WAIT(app.consoleText().isEmpty());
    app.selectTool(id);
    CHECK(app.consoleText() == firstOutput);
    app.clearToolSelection();
    app.appendConsoleMessage(QStringLiteral("unselected diagnostic\n"));
    CHECK(app.consoleText().isEmpty());
    app.clearConsole();
    app.selectTool(id);
    CHECK(app.consoleText() == firstOutput);
    session->clearConsole();
    WAIT(session->consoleText().isEmpty());
    WAIT(app.consoleText().isEmpty());
    CHECK(app.exportSelectedScriptToClipboard());
    CHECK(app.importScriptFromClipboard().value("status") == "duplicate");
    CHECK(app.confirmScriptImportReplacement().value("status") == "success");

    // Configure encoding with the public RPC; the form itself does not expose it.
    QJsonObject gbk;
    // Use a fresh Python script producing deterministic raw GBK bytes.
    CHECK(app.createCommand("Parity GBK", "", "python",
        "import sys\nsys.stdout.buffer.write(bytes.fromhex('b2e2cad4d6d0cec4') + b'\\n')"));
    const auto gbkId = selectedId(app);
    for (const auto &entry : w.call("list_tools").toArray()) {
        if (entry.toObject()["id"].toString() == gbkId) gbk = entry.toObject();
    }
    CHECK(!gbk.isEmpty());
    auto executor = gbk["executor"].toObject();
    executor["encoding"] = "gbk";
    gbk["executor"] = executor;
    w.call("update_custom_tool", {{"tool", gbk}});
    app.reloadTools();
    const auto gbkSession = qobject_cast<ToolSessionController *>(app.createToolSession(gbkId));
    CHECK(gbkSession);
    CHECK(gbkSession->runSelected({}));
    WAIT(gbkSession->consoleText().contains(QStringLiteral("测试中文")));
    WAIT(!gbkSession->running() && gbkSession->usageCount() >= 1);
    const QList<QPair<QString, QString>> commands{
        {"batch", "echo PARITY_STARTED\r\nping -n 30 127.0.0.1 >nul"},
        {"powershell", "Write-Output 'PARITY_STARTED'; Start-Sleep -Seconds 30"},
        {"python", "import time\nprint('PARITY_STARTED', flush=True)\ntime.sleep(30)"}
    };
    for (const auto &[kind, command] : commands) {
        CHECK(app.createCommand("Parity stop " + kind, "", kind, command));
        auto *run = qobject_cast<ToolSessionController *>(app.createToolSession(selectedId(app)));
        CHECK(run && run->runSelected({}));
        WAIT(run->running() && run->consoleText().contains("PARITY_STARTED"));
        run->stopExecution();
        WAIT(!run->running() && run->usageCount() >= 1);
        run->clearConsole();
        WAIT(run->consoleText().isEmpty());
    }
}
void androidDeviceStartup() {
    Workspace w;
    auto config = w.call("get_config").toObject();
    auto androidConfig = config["android"].toObject();
    androidConfig["selected_device"] = "previously-connected";
    config["android"] = androidConfig;
    w.call("save_config", {{"config", config}});
    AndroidController android(&w.bridge);
    CHECK(android.selectedSerial().isEmpty());
    CHECK(android.selectedAndroidDevice().value("serial").toString().isEmpty());
    CHECK(!android.selectedAndroidDevice().value("available").toBool());
    android.refreshDevices();
    WAIT(!android.androidDeviceRefreshing());
    CHECK(android.androidDevices().isEmpty());
    CHECK(android.selectedAndroidDevice().value("availableCount").toInt() == 0);
    CHECK(android.selectedAndroidDevice().value("issueCount").toInt() == 0);
    CHECK(w.call("get_config").toObject()["android"].toObject()["selected_device"].toString() == "previously-connected");
    android.stopAutoRefresh();

    AndroidControllerTestAccess::discover(android, {"first", "other"});
    android.selectAndroidDevice("first");
    ScrcpyDisplayController displays(&w.bridge, &android);
    {
        const QJsonObject tool{
            {"id", "draft"}, {"title", "ADB target"}, {"section", "custom"}, {"origin", "custom"},
            {"executor", QJsonObject{{"kind", "batch"}, {"command", "adb -s ${target} shell echo ${name}"}}},
            {"parameters", QJsonArray{QJsonObject{{"id", "target"}, {"label", "Device"}, {"kind", "android_device"}}}}
        };
        const auto id = w.call("create_custom_tool", {{"tool", tool}}).toObject()["id"].toString();
        AppController app(&w.bridge, &android, &displays);
        CHECK(app.toolData(id).value("uses_android_device").toBool());
        CHECK(app.toolData(id).value("parameters").toList().size() == 1);
        CHECK(app.renderToolCommand(id, {{"name", "hello"}}) == "adb -s first shell echo hello");
        android.selectDeviceForTool(id, "other");
        CHECK(app.renderToolCommand(id, {{"target", "stale"}, {"name", "world"}}) == "adb -s other shell echo world");
    }
    CHECK(displays.selectDisplay("7"));
    int switches = 0, losses = 0, requestedDisplay = -1;
    QObject::connect(&displays, &ScrcpyDisplayController::projectionDeviceLost, [&] { ++losses; });
    QObject::connect(&displays, &ScrcpyDisplayController::displayRequested,
        [&](const QString &serial, int displayId) {
            CHECK(serial == android.selectedSerial());
            requestedDisplay = displayId;
            ++switches;
        });
    AndroidControllerTestAccess::discover(android, {"first", "other"});
    CHECK(switches == 0 && losses == 0);
    displays.beginProjection();
    displays.projectionEmbedded();
    CHECK(displays.selectDisplay("007") && switches == 0);
    int restored = 0;
    QObject::connect(&displays, &ScrcpyDisplayController::projectionRestored, [&] { ++restored; });
    CHECK(displays.selectDisplay("2") && displays.selectedDisplayId() == 2 && requestedDisplay == 2);
    displays.beginProjection();
    CHECK(displays.restorePreviousSelection());
    CHECK(!displays.restorePreviousSelection());
    CHECK(displays.deviceSerial() == "first" && displays.selectedDisplayId() == 7);
    CHECK(switches == 1 && losses == 0 && restored == 0);
    displays.projectionEmbedded();
    CHECK(restored == 1 && !displays.restorePreviousSelection());
    // Choosing a device in the running projection keeps each device's own display.
    CHECK(displays.selectAndroidDevice("first"));
    CHECK(!displays.selectAndroidDevice("missing"));
    CHECK(switches == 1 && losses == 0 && displays.deviceSerial() == "first");
    CHECK(displays.selectAndroidDevice("other"));
    CHECK(switches == 2 && losses == 0 && requestedDisplay == 0);
    displays.beginProjection();
    displays.projectionEmbedded();
    CHECK(displays.selectDisplay("2") && requestedDisplay == 2);
    displays.beginProjection();
    displays.projectionEmbedded();
    CHECK(displays.selectAndroidDevice("first"));
    CHECK(switches == 4 && losses == 0 && requestedDisplay == 7);
    displays.beginProjection();
    CHECK(displays.restorePreviousSelection());
    CHECK(displays.deviceSerial() == "other" && displays.selectedDisplayId() == 2);
    CHECK(android.selectedSerial() == "other" && switches == 4 && losses == 0);
    CHECK(w.call("get_config").toObject()["android"].toObject()["selected_device"].toString() == "other");
    displays.projectionEmbedded();
    CHECK(restored == 2 && !displays.restorePreviousSelection());
    // A global selection outside the projection still stops the old stream.
    android.selectAndroidDevice("first");
    CHECK(losses == 1 && switches == 4);
    displays.projectionStopped();
    CHECK(!displays.restorePreviousSelection());
    CHECK(displays.selectAndroidDevice("other") && displays.selectedDisplayId() == 2);
    CHECK(displays.selectAndroidDevice("first") && displays.selectedDisplayId() == 7);
    CHECK(switches == 4 && losses == 1); // Selecting a device while idle never starts projection.
    CHECK(displays.selectDisplay("7") && switches == 5 && requestedDisplay == 7);
    displays.beginProjection();
    displays.projectionEmbedded();
    // An automatic fallback on disconnect must not start mirroring a different device.
    AndroidControllerTestAccess::discover(android, {"other"});
    CHECK(switches == 5 && losses == 2);
    displays.projectionStopped();

    // If the old device disappears during a failed switch, do not restore a stale target.
    AndroidControllerTestAccess::discover(android, {"first", "other"});
    displays.beginProjection();
    displays.projectionEmbedded();
    CHECK(displays.selectAndroidDevice("first"));
    displays.beginProjection();
    AndroidControllerTestAccess::discover(android, {"first"});
    CHECK(!displays.restorePreviousSelection());
    CHECK(android.selectedSerial() == "first" && switches == 6 && losses == 3);
}
void settingsAndPlugins() {
    Workspace w(QStringLiteral(FASTCMD_TEST_RESOURCES), true);
    PluginController plugins(&w.bridge);
    SettingsController settings(&w.bridge, &plugins);
    CHECK(!settings.userGuideSections().isEmpty());
    auto preview = settings.previewGuideTemplate("echo ${Name:old}", {});
    CHECK(preview.value("parameters").toList().size() == 1);
    const auto param = idOf(preview.value("parameters").toList().first().toMap());
    preview = settings.previewGuideTemplate("echo ${Name:old}", {{param, "new"}});
    CHECK(preview.value("error").toString().isEmpty());
    CHECK(preview.value("result") == "echo new");
    for (const auto &mode : {"light", "dark", "system"}) {
        CHECK(settings.saveThemeMode(mode));
        CHECK(settings.themeMode() == mode);
    }
    CHECK(settings.refreshThemeCatalog());
    CHECK(!settings.themeStyles().isEmpty());
    CHECK(!settings.themeConfigJson("glass").isEmpty());
    CHECK(settings.saveThemeMode("dark"));
    CHECK(settings.saveThemeStyle("mario"));
    CHECK(!settings.darkTheme());
    CHECK(settings.saveThemeStyle("material3"));
    CHECK(settings.darkTheme());
    CHECK(settings.saveThemeStyle("winxp"));
    CHECK(!settings.darkTheme());
    CHECK(settings.saveThemeStyle("glass"));
    CHECK(settings.darkTheme());
    CHECK(settings.themeMode() == "dark");
    CHECK(settings.saveThemeMode("system"));
    CHECK(settings.saveThemeStyle("glass"));
    CHECK(settings.saveCustomScriptConcurrency(3));
    CHECK(settings.saveTerminalEnabled(false));
    CHECK(settings.saveNavMerged(false));
    CHECK(settings.saveWorkspaceOrientation("landscape"));
    SettingsController reloaded(&w.bridge, &plugins);
    CHECK(!reloaded.navMerged() && reloaded.workspaceOrientation() == "landscape");
    CHECK(!w.call("get_config").toObject()["workspace"].toObject().contains("recent_command_ids"));
    CHECK(reloaded.themeStyle() == "glass" && reloaded.themeMode() == "system");
    CHECK(reloaded.customScriptConcurrency() == 3 && !reloaded.terminalEnabled());
    // Exercise the controller's path-based backup operations without a modal dialog.
    const auto backup = w.directory.filePath("workspace-backup");
    AndroidController appAndroid(&w.bridge);
    appAndroid.stopAutoRefresh();
    ScrcpyDisplayController displays(&w.bridge, &appAndroid);
    AppController app(&w.bridge, &appAndroid, &displays);
    CHECK(app.createCommand("Backup fixture", "", "batch", "echo original"));
    const auto backupId = selectedId(app);
    CHECK(settings.exportConfiguration(backup));
    CHECK(QFileInfo(backup).isDir());
    CHECK(app.deleteSelected());
    CHECK(settings.saveCustomScriptConcurrency(1));
    QObject::connect(&settings, &SettingsController::scriptsImported, &app, &AppController::reloadImportedScripts);
    CHECK(settings.importConfiguration(backup));
    CHECK(app.toolData(backupId).value("title") == "Backup fixture");
    SettingsController restored(&w.bridge, &plugins);
    CHECK(restored.customScriptConcurrency() == 1); // Backup preserves local preferences.

    CHECK(!plugins.plugins().isEmpty());
    for (const auto &kind : {"powershell", "python"})
        CHECK(!w.call("probe_runtime", {{"kind", kind}}).toString().isEmpty());
    const auto media = row(plugins.plugins(), "id", "ffmpeg");
    CHECK(!media.isEmpty() && !media.value("available").toBool());
    CHECK(!media.value("supportsCustom").toBool());
    CHECK(!plugins.configureRuntime("ffmpeg", "custom", "C:/ffmpeg.exe", ""));
    plugins.cancel("powershell");
    CHECK(w.call("plugin_cancel_install", {{"kind", "powershell"}}) == false);
    bool done = false, ok = false;
    QString message;
    QObject::connect(&plugins, &PluginController::completed, &plugins,
        [&](const QString &id, bool success, const QString &text) {
            if (id == "android") { done = true; ok = success; message = text; }
        });
    CHECK(plugins.stopAndroidServices());
    WAIT(done);
    CHECK_INFO(ok, message);
    AndroidController android(&w.bridge);
    android.refreshProcesses("parity-no-device");
    WAIT(!android.processRefreshing());
    CHECK(android.androidProcesses().isEmpty());
    CHECK(!android.processError().isEmpty());
    android.refreshProcesses("");
    CHECK(android.processError().isEmpty() && !android.processRefreshing());
    android.stopAutoRefresh();
    QVariantMap report;
    QObject::connect(&plugins, &PluginController::pythonDoctorChecked, &plugins,
        [&](const QVariantMap &value) { report = value; });
    const QString missing = "fastcmd_parity_nonexistent_7462";
    CHECK(plugins.pythonDoctorCheck("", "import os\nimport json\nimport " + missing));
    WAIT(!report.isEmpty());
    CHECK_INFO(report.value("error").toString().isEmpty(), report.value("error").toString());
    CHECK(report.value("missing").toStringList() == QStringList{missing});
    plugins.shutdown();
}
void videoMissingPlugin() {
    Workspace w(QStringLiteral(FASTCMD_TEST_RESOURCES), true);
    const auto history = w.directory.filePath("history.mp4");
    const auto dropped = w.directory.filePath("dropped.mp4");
    for (const auto &path : {history, dropped}) {
        QFile file(path);
        CHECK(file.open(QIODevice::WriteOnly));
        CHECK(file.write("video fixture") > 0);
    }
    w.call("video_add_files", {{"files", QJsonArray{history}}});
    w.bridge.shutdown();
    QCoreApplication::processEvents();
    QString startupError;
    CHECK_INFO(w.bridge.initialize(w.resourceDirectory, w.directory.path(), &startupError), startupError);
    PluginController plugins(&w.bridge);
    VideoPreviewController controller(&w.bridge, &plugins);
    WAIT(controller.playlist().size() == 1);
    CHECK(!controller.mediaAvailable() && !controller.mediaRepairable());
    CHECK(!controller.loaded() && !controller.busy() && controller.message().isEmpty());
    CHECK(controller.fileName() == "history.mp4");
    CHECK(!controller.cancelMediaInstall());
    CHECK(controller.mediaPluginVersion() == "FFmpeg " + w.call("plugin_latest_package", {{"kind", "ffmpeg"}}).toObject().value("version").toString());
    CHECK(QDir::cleanPath(controller.mediaPluginDirectory()) == QDir::cleanPath(w.directory.filePath("plugins/ffmpeg")));
    controller.setPreviewActive(true);
    CHECK(controller.message().isEmpty());

    QList<QStringList> prompts;
    QObject::connect(&controller, &VideoPreviewController::mediaInstallPromptRequested, &controller,
        [&](const QStringList &files) { prompts.append(files); });
    const auto playlistBeforeDrop = controller.playlist();
    controller.openDroppedFiles({QUrl::fromLocalFile(dropped).toString(), dropped, "https://example.com/video.mp4"});
    CHECK(prompts.size() == 1 && prompts.first() == QStringList{dropped});
    CHECK(controller.playlist() == playlistBeforeDrop && controller.message().isEmpty());
    controller.openDroppedFiles({w.directory.filePath("missing.mp4")});
    CHECK(prompts.size() == 1);
    controller.chooseFiles(); // Missing media must never open a native file picker.
    CHECK(prompts.size() == 2 && prompts.last().isEmpty());

    w.bridge.appEventReceived("plugin_state_changed", QJsonObject{
        {"plugin", "ffmpeg"}, {"status", "downloading:37"}, {"busy", true}});
    CHECK(controller.mediaInstalling() && controller.mediaInstallProgress() == 37);
    const auto installStatus = controller.mediaInstallStatus();
    plugins.refresh();
    CHECK(controller.mediaInstalling() && controller.mediaInstallProgress() == 37);
    CHECK(controller.mediaInstallStatus() == installStatus);
    int pluginRefreshes = 0;
    QObject::connect(&plugins, &PluginController::changed, &controller, [&] { ++pluginRefreshes; });
    controller.probe();
    CHECK(pluginRefreshes == 0 && controller.mediaInstallProgress() == 37);
    CHECK(controller.message() == QStringLiteral("正在安装视频插件，安装完成后将自动打开视频。"));
    controller.chooseFiles();
    CHECK(prompts.size() == 2);
    CHECK(controller.cancelMediaInstall());
    w.bridge.appEventReceived("plugin_state_changed", QJsonObject{
        {"plugin", "ffmpeg"}, {"status", "cancelled"}, {"busy", false}});
    WAIT(!controller.mediaInstalling());
    controller.selectVideo(0);
    CHECK(!controller.message().isEmpty());
    CHECK(!controller.message().contains("invalid data:") && !controller.message().contains("resource busy:"));

    int completions = 0;
    bool completedSuccessfully = true;
    QString completionMessage;
    QObject::connect(&controller, &VideoPreviewController::mediaInstallFinished, &controller,
        [&](bool success, const QString &message) {
            ++completions; completedSuccessfully = success; completionMessage = message;
        });
    plugins.completed("python", false, "ignored");
    CHECK(completions == 0);
    plugins.completed("ffmpeg", false, QStringLiteral("invalid request: resource busy: resource is busy: invalid value: 安装失败"));
    CHECK(completions == 1 && !completedSuccessfully && completionMessage == QStringLiteral("安装失败"));
    controller.shutdown();
    plugins.shutdown();
}
void verifyBundledCommands(Workspace &w) {
    const auto saved = w.call("get_config").toObject();
    QString output;
    QString tab;
    QStringList tools;
    DeveloperConsoleController console(&w.bridge, w.directory.path());
    const auto cleanup = qScopeGuard([&] {
        console.shutdown();
        // Keep cleaning up even if one RPC fails during exception unwinding.
        const auto restore = w.bridge.invoke("save_config", {{"config", saved}});
        if (!restore.ok) qWarning() << restore.errorMessage;
        for (const auto &id : tools) {
            const auto removed = w.bridge.invoke("delete_custom_tool", {{"tool_id", id}});
            if (!removed.ok) qWarning() << removed.errorMessage;
        }
    });
    auto config = saved;
    config["android"] = w.startupConfig["android"];
    w.call("save_config", {{"config", config}});
    // Do not enumerate devices or start an ADB server.
    const auto pythonRoot = QFileInfo(w.directory.filePath("plugins/python")).canonicalFilePath();
    CHECK(!pythonRoot.isEmpty());
    const auto managedPython = "(?i)" + QRegularExpression::escape(QDir::toNativeSeparators(pythonRoot + '/'))
        + R"([^\r\n]*\\env\\Scripts\\python\.exe)";
    const auto managedPip = "(?i)" + QRegularExpression::escape(QDir::toNativeSeparators(pythonRoot + '/'))
        + R"([^\r\n]*\\env\\Lib\\site-packages\\pip\b)";
    const QList<QPair<QString, QString>> probes{
        {"python --version", "Python 3[.]"}, {"python3 --version", "Python 3[.]"},
        {R"cmd(python -c "import sys; print(sys.executable)")cmd", managedPython},
        {"pip --version", managedPip}, {"pip3 --version", managedPip},
        {"adb version", "Android Debug Bridge version "}, {"scrcpy --version", "scrcpy [0-9]"}
    };
    for (const auto &kind : {"batch", "powershell", "process"}) {
        auto toolProbes = probes;
        if (QString::fromLatin1(kind) == QStringLiteral("batch")) {
            // Invoking a .cmd shim without CALL would skip the rest of the batch file.
            toolProbes.emplaceBack("python3 --version\necho AFTER_PYTHON3", R"((?ms)Python 3[.].*^AFTER_PYTHON3\r?$)");
        }
        for (const auto &[command, expected] : toolProbes) {
            const QJsonObject executor{{"kind", kind}, {"command", command}};
            const QJsonObject tool{{"id", "draft"}, {"section", "custom"},
                {"title", QString("%1 %2").arg(kind, command)}, {"executor", executor}};
            const auto id = w.call("create_custom_tool", {{"tool", tool}}).toObject()["id"].toString();
            tools.append(id);
            int code = -1;
            QObject listener;
            QObject::connect(&w.bridge, &RustBridge::appEventReceived, &listener,
                [&](const QString &type, const QJsonValue &payload) {
                    const auto state = payload.toObject();
                    if (type == "execution_state_changed" && state["tool_id"] == id && !state["running"].toBool())
                        code = state["exit_code"].toInt(-2);
                });
            CHECK(w.call("run_tool", {{"tool_id", id}, {"values", QJsonObject{}}}).toObject()["decision"] == "start");
            WAIT(code != -1);
            output.clear();
            for (const auto &line : w.call("get_console_snapshot", {{"tool_id", id}}).toArray())
                output += line.toObject()["text"].toString() + '\n';
            CHECK_INFO(code == 0 && output.contains(QRegularExpression(expected)), kind + QString(" ") + command + "\n" + output);
        }
    }

    console.ensureStarted();
    WAIT(console.running());
    tab = console.activeTerminalTabId();
    QObject::connect(&console, &DeveloperConsoleController::terminalData, &console,
        [&](const QString &id, const QString &text) { if (id == tab) output += text; });
    console.resizeTerminal(180, 40);
    console.terminalReady();
    // ConPTY can insert color resets even between characters of native output.
    const QRegularExpression colors(R"(\x1b\[[0-9;]*m)");
    const auto terminalText = [&] { return QString(output).remove(colors); };
    CHECK(console.writeInputToTab(tab, "'FC_' + 'READY'\r"));
    CHECK_INFO(waitFor([&] { return terminalText().contains("FC_READY"); }, 30000), output);
    for (const auto &[command, expected] : probes) {
        output.clear();
        // Split the marker so the echoed input cannot satisfy the assertion.
        const auto input = command + "; if ($? -and $LASTEXITCODE -eq 0) { 'FC_' + 'SUCCESS' }\r";
        CHECK(console.writeInputToTab(tab, input));
        CHECK_INFO(waitFor([&] { return terminalText().contains("FC_SUCCESS"); }, 20000), output);
        CHECK_INFO(terminalText().contains(QRegularExpression(expected)), output);
    }
    output.clear();
    CHECK(console.writeInputToTab(tab,
        "python3 -c 'import sys; sys.exit(12)' && 'FC_' + 'WRONG'; "
        "if (!$? -and $LASTEXITCODE -eq 12) { 'FC_' + 'FAILED_AS_EXPECTED' }\r"));
    CHECK_INFO(waitFor([&] { return terminalText().contains("FC_FAILED_AS_EXPECTED"); }, 20000), output);
    CHECK_INFO(!terminalText().contains("FC_WRONG"), output);
}

void verifyVideo(const QString &resources, bool packaged, const QString &archive, const QString &seedRoot = {}) {
    const bool bundled = !seedRoot.isEmpty();
    Workspace w(resources, !packaged, seedRoot);
    CHECK_INFO(QFileInfo(archive).isFile(), "A verified FFmpeg test archive is required");
    CHECK(w.bridge.invoke("get_media_runtime").ok == bundled);
    if (bundled) {
        for (const auto &kind : {"python", "powershell", "android", "ffmpeg"}) {
            QJsonObject plugin;
            for (const auto &entry : w.startupPlugins)
                if (entry.toObject().value("kind").toString() == kind) plugin = entry.toObject();
            CHECK_INFO(!plugin.isEmpty() && plugin.value("available").toBool(), kind);
            const auto record = plugin.value("record").toObject();
            CHECK(!record.isEmpty() && !record.value("removed").toBool());
            const auto managedRoot = QFileInfo(w.directory.filePath(QString("plugins/%1").arg(kind))).canonicalFilePath();
            const auto executable = QFileInfo(plugin.value("resolved_path").toString()).canonicalFilePath();
            CHECK_INFO(!managedRoot.isEmpty() && executable.startsWith(managedRoot + '/'), executable);
            if (QString::fromLatin1(kind) == QStringLiteral("python")) {
                CHECK_INFO(executable.endsWith("/env/Scripts/python.exe", Qt::CaseInsensitive), executable);
                const auto scripts = QFileInfo(executable).dir();
                CHECK(QFileInfo(scripts.filePath("pip.exe")).isFile());
                CHECK(QFileInfo(scripts.filePath("python3.exe")).isFile());
                CHECK(!scripts.exists("python3.cmd"));
            }
            if (QString::fromLatin1(kind) != QStringLiteral("ffmpeg"))
                CHECK(w.startupConfig.value(kind).toObject().value("provider").toString() == "managed");
            CHECK(!QFileInfo(w.directory.filePath(QString("plugins/%1/seed").arg(kind))).exists());
        }
        verifyBundledCommands(w);
    }
    if (packaged) {
        CHECK(!QFileInfo(QDir(resources).filePath("ffmpeg")).exists());
        for (const auto &kind : {"ffmpeg", "ffprobe"})
            CHECK_INFO(QStandardPaths::findExecutable(kind).isEmpty(), "Packaged video test requires a PATH without FFmpeg");
    }
    const auto package = w.call("plugin_latest_package", {{"kind", "ffmpeg"}}).toObject();
    const QJsonObject installArgs{{"kind", "ffmpeg"}, {"package", package}, {"archive", archive}};
    // Bundled creates its sample directly with the activated seed. Clean and
    // Portable use a second workspace while their workspace stays uninstalled.
    std::unique_ptr<Workspace> fixture;
    QJsonObject fixtureRuntime;
    if (bundled) fixtureRuntime = w.call("get_media_runtime").toObject();
    else {
        fixture = std::make_unique<Workspace>(resources);
        fixture->call("install_plugin", installArgs);
        fixtureRuntime = fixture->call("get_media_runtime").toObject();
    }
    const QString input = w.directory.filePath(QStringLiteral("视频 preview.mp4"));
    QProcess ffmpeg;
    ffmpeg.start(fixtureRuntime.value("ffmpeg").toString(),
        {"-v", "error", "-f", "lavfi", "-i", "testsrc2=size=642x360:rate=30000/1001",
         "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=44100", "-t", "3",
         "-map", "0:v:0", "-map", "1:a:0", "-c:v", "libx264", "-pix_fmt", "yuv420p",
         "-c:a", "aac", "-y", input});
    CHECK_INFO(ffmpeg.waitForStarted(), ffmpeg.errorString());
    CHECK(ffmpeg.waitForFinished(30000));
    CHECK_INFO(ffmpeg.exitCode() == 0, QString::fromUtf8(ffmpeg.readAllStandardError()));
    PluginController plugins(&w.bridge);
    VideoPreviewController controller(&w.bridge, &plugins);
    std::unique_ptr<QQuickImageProvider> provider(controller.createImageProvider());
    CHECK(controller.mediaAvailable() == bundled && !controller.mediaInstalling());
    CHECK(w.bridge.invoke("get_media_runtime").ok == bundled);
    controller.addFiles({input});
    const auto selectedBeforeInstall = controller.fileName();
    if (!bundled) {
        WAIT(!controller.playlist().isEmpty() && !controller.message().isEmpty());
        CHECK(!controller.loaded() && !controller.mediaAvailable());
        struct InstallState { bool finished = false, sawProgress = false; RustResult result; };
        const auto installation = std::make_shared<InstallState>();
        const auto progressConnection = QObject::connect(&controller, &VideoPreviewController::mediaChanged, &controller, [installation, &controller] {
            installation->sawProgress = installation->sawProgress || controller.mediaInstalling();
        });
        w.bridge.invokeAsync("install_plugin", installArgs, &controller, [installation](const RustResult &result) {
            installation->result = result;
            installation->finished = true;
        });
        CHECK(waitFor([&] { return installation->finished; }, 60000));
        CHECK_INFO(installation->result.ok, installation->result.errorMessage);
        plugins.refresh();
        WAIT(controller.mediaAvailable() && !controller.mediaInstalling());
        QObject::disconnect(progressConnection);
        CHECK(installation->sawProgress);
    }
    WAIT(controller.mediaAvailable() && !controller.mediaInstalling());
    WAIT(controller.loaded() && !controller.busy()); // Bundled opens immediately; other editions retry the same selection.
    CHECK(controller.fileName() == selectedBeforeInstall);
    const auto runtime = w.call("get_media_runtime").toObject();
    const auto ffmpegPath = runtime.value("ffmpeg").toString();
    const auto pluginRoot = QDir(w.directory.path()).filePath("plugins/ffmpeg");
    for (const auto &kind : {"ffmpeg", "ffprobe"}) {
        const auto path = runtime.value(kind).toString();
        CHECK(QFileInfo(path).isAbsolute() && QFileInfo(path).isFile());
        CHECK_INFO(QFileInfo(path).canonicalFilePath().startsWith(QFileInfo(pluginRoot).canonicalFilePath() + '/'), path);
        CHECK(w.call("probe_runtime", {{"kind", kind}}).toString().startsWith(QString("%1 version ").arg(kind)));
    }
    CHECK(w.bridge.invoke("uninstall_plugin", {{"kind", "ffmpeg"}}).errorCode == "busy");
    CHECK(w.bridge.invoke("install_plugin", installArgs).errorCode == "busy"); // Active desktop lease also blocks repair/update.
    // Verify the managed AAC decoder and the PCM format used by the desktop
    // audio player without requiring an audio device on a CI/clean machine.
    QProcess audio;
    audio.start(ffmpegPath, {"-v", "error", "-nostdin", "-i", input, "-t", "0.25",
        "-vn", "-ac", "2", "-ar", "48000", "-f", "s16le", "pipe:1"});
    CHECK_INFO(audio.waitForStarted(), audio.errorString());
    CHECK(audio.waitForFinished(30000));
    CHECK_INFO(audio.exitCode() == 0, QString::fromUtf8(audio.readAllStandardError()));
    const auto pcm = audio.readAllStandardOutput();
    CHECK(pcm.size() == 48000); // 0.25 seconds * 48000 Hz * stereo * int16.
    CHECK(std::any_of(pcm.cbegin(), pcm.cend(), [](char value) { return value != 0; }));
    CHECK(w.call("video_probe").toObject().value("has_audio").toBool());
    CHECK(std::abs(controller.duration() - 3.0) < .02);
    CHECK(std::abs(controller.nominalFps() - 30000.0 / 1001) < .01);
    const double framePeriod = 1.0 / controller.nominalFps();
    const double duration = controller.duration();
    CHECK(controller.resolutionOptions().size() == 1);
    CHECK(controller.resolutionOptions().first().toMap().value("label").toString() == QStringLiteral("原生"));
    auto verifyFrame = [&](double position) {
        CHECK_INFO(controller.message().isEmpty(), controller.message());
        CHECK(std::abs(controller.position() - position) < .002);
        QSize size;
        CHECK(controller.frameSource().startsWith("image://video/live/"));
        auto image = provider->requestImage(controller.frameSource().mid(QStringLiteral("image://video/").size()), &size, {});
        CHECK(!image.isNull() && size == image.size());
        CHECK(size == QSize(642, 360));
        CHECK(image.format() == QImage::Format_RGB888);
    };
    verifyFrame(0);
    QElapsedTimer warmup;
    warmup.start();
    WAIT(warmup.elapsed() >= 1000);
    QElapsedTimer steps;
    steps.start();
    auto stepCached = [&](int direction, double position) {
        const auto prior = controller.frameSource();
        controller.step(direction);
        CHECK(!controller.busy());
        CHECK(controller.frameSource() != prior);
        verifyFrame(position);
    };
    for (int i = 1; i <= 20; ++i) stepCached(1, i * framePeriod);
    for (int i = 19; i >= 5; --i) stepCached(-1, i * framePeriod);
    CHECK_INFO(steps.elapsed() < 350, QString("35 steps took %1 ms").arg(steps.elapsed()));
    for (const double position : {duration - framePeriod / 2, duration, 2.85}) {
        const auto prior = controller.frameSource();
        controller.scrub(position);
        WAIT(!controller.busy());
        CHECK(controller.frameSource() != prior);
        verifyFrame(position);
    }
    controller.setVolume(.3);
    CHECK(std::abs(controller.volume() - .3) < .001);
    controller.toggleMute();
    CHECK(controller.volume() == 0);
    controller.toggleMute();
    CHECK(std::abs(controller.volume() - .3) < .001);
    controller.setRate(1.5);
    CHECK(controller.rate() == 1.5);
    controller.setRate(1);
    controller.setResolution(240);
    WAIT(!controller.busy());
    CHECK(controller.resolution() == 240);
    controller.setResolution(0);
    WAIT(!controller.busy());
    verifyFrame(2.85);
    controller.seek(0);
    WAIT(!controller.busy());
    controller.requestThumbnails(0, 3, 100);
    WAIT(!controller.thumbnailBusy() && !controller.thumbnails().isEmpty());
    const auto thumbnailId = controller.thumbnails().first().toMap().value("source").toString().section('/', -1);
    const auto thumbnail = provider->requestImage(thumbnailId, nullptr, {});
    CHECK(!thumbnail.isNull());
    // Evict previously warmed frames so the pause assertion requires stream lookahead.
    controller.setResolution(240);
    WAIT(!controller.busy());
    controller.setResolution(0);
    WAIT(!controller.busy());
    int liveFrames = 0;
    const double startPosition = controller.position();
    double lastPosition = startPosition;
    bool monotonic = true;
    auto lastSource = controller.frameSource();
    QObject::connect(&controller, &VideoPreviewController::frameChanged, &controller, [&] {
        if (!controller.playing() || !controller.frameSource().startsWith("image://video/live/") ||
            controller.frameSource() == lastSource) return;
        lastSource = controller.frameSource();
        const auto image = provider->requestImage(lastSource.mid(QStringLiteral("image://video/").size()), nullptr, {});
        if (image.isNull()) return;
        monotonic = monotonic && controller.position() >= lastPosition;
        lastPosition = controller.position();
        ++liveFrames;
    });
    controller.play();
    CHECK(controller.playing());
    WAIT(liveFrames >= 1);
    QElapsedTimer playbackWindow;
    playbackWindow.start();
    WAIT(playbackWindow.elapsed() >= 700);
    CHECK_INFO(liveFrames >= 12 && controller.position() >= startPosition + 11 * framePeriod - .002 && monotonic,
               QString("frames=%1 position=%2 playing=%3 message=%4")
                   .arg(liveFrames).arg(controller.position()).arg(controller.playing()).arg(controller.message()));
    CHECK(controller.playing());
    CHECK(provider->requestImage(thumbnailId, nullptr, {}) == thumbnail);
    controller.setVolume(.2);
    CHECK(controller.playing() && std::abs(controller.volume() - .2) < .001);
    controller.toggleMute();
    CHECK(controller.playing() && controller.volume() == 0);
    controller.toggleMute();
    CHECK(controller.playing() && std::abs(controller.volume() - .2) < .001);
    controller.pause();
    CHECK(!controller.playing());
    const double pausedPosition = controller.position();
    stepCached(1, pausedPosition + framePeriod);
    controller.play();
    CHECK(controller.playing());
    controller.beginScrub();
    CHECK(!controller.playing());
    controller.scrub(1.5);
    controller.endScrub(1.5);
    WAIT(controller.playing());
    WAIT(!controller.playing() && !controller.busy());
    verifyFrame(duration);
    controller.step(-1);
    WAIT(!controller.busy());
    verifyFrame(duration - framePeriod);
    controller.step(-1);
    CHECK(!controller.busy()); // Previously streamed frame is available immediately.
    verifyFrame(duration - 2 * framePeriod);
    controller.step(1);
    CHECK(!controller.busy());
    verifyFrame(duration - framePeriod);
    CHECK(waitFor([&] { return !controller.previewOptimizing() && controller.previewReady(); }, 30000));
    controller.clearPlaylist();
    CHECK(!controller.loaded() && controller.playlist().isEmpty());
    // After the desktop releases FFmpeg, Rust jobs keep their leases until their
    // child processes exit. Both removal and repair must wait for those jobs.
    auto mutateAfterMediaJobs = [&](const QString &method, const QJsonObject &args) {
        RustResult result;
        const bool finished = waitFor([&] {
            result = w.bridge.invoke(method, args);
            return result.ok || result.errorCode != "busy";
        }, 30000);
        CHECK_INFO(finished && result.ok, method + ": " + result.errorMessage);
    };
    mutateAfterMediaJobs("uninstall_plugin", {{"kind", "ffmpeg"}});
    plugins.refresh();
    CHECK(!controller.mediaAvailable() && !w.bridge.invoke("get_media_runtime").ok);
    controller.cancelMediaInstall();
    CHECK(w.call("plugin_cancel_install", {{"kind", "ffmpeg"}}) == false);
    {
        bool sawExtraction = false, installEventsDelivered = false;
        QObject installEventContext;
        QObject::connect(&w.bridge, &RustBridge::appEventReceived, &installEventContext,
            [&](const QString &type, const QJsonValue &payload) {
                const auto event = payload.toObject();
                if (type != "plugin_state_changed" || event.value("plugin").toString() != "ffmpeg") return;
                const auto status = event.value("status").toString();
                if (status == "extracting" && event.value("busy").toBool()) sawExtraction = true;
                if (sawExtraction && status == "complete" && !event.value("busy").toBool())
                    installEventsDelivered = true;
            });
        w.call("install_plugin", installArgs);
        plugins.refresh();
        controller.addFiles({input});
        WAIT(controller.loaded() && !controller.busy());
        // Wait for this install's final Rust event, then drain the zero-delay
        // refresh it queued. A previous uninstall's complete is not this barrier.
        WAIT(installEventsDelivered);
        QCoreApplication::sendPostedEvents(&plugins, QEvent::MetaCall);
        CHECK(controller.loaded() && controller.mediaAvailable() && !controller.mediaInstalling());
    }
    // Proxy generation probes the reinstalled runtime before encoding, and that
    // ffprobe child still holds the binary on Windows while the job runs. Wait
    // for the scrub proxy to finish before simulating the external damage below.
    CHECK(waitFor([&] { return !controller.previewOptimizing() && controller.previewReady(); }, 30000));
    const auto installedProbe = w.call("get_media_runtime").toObject().value("ffprobe").toString();
    CHECK(QFile::remove(installedProbe));
    // An already loaded video must detect external damage on the next failed
    // media job, without requiring a Settings refresh or restarting the app.
    controller.requestPreview(1.234);
    WAIT(!controller.mediaAvailable());
    CHECK(!controller.loaded() && controller.mediaRepairable());
    CHECK(!controller.message().isEmpty() && !controller.message().contains("invalid data:"));
    CHECK(row(plugins.plugins(), "id", "ffmpeg").value("recorded").toBool());
    mutateAfterMediaJobs("install_plugin", installArgs); // Repair the recorded but incomplete pair.
    plugins.refresh();
    CHECK(controller.mediaAvailable() && QFileInfo(w.call("get_media_runtime").toObject().value("ffprobe").toString()).isFile());
    WAIT(controller.loaded() && !controller.busy());
    controller.clearPlaylist();
    mutateAfterMediaJobs("uninstall_plugin", {{"kind", "ffmpeg"}});
    plugins.refresh();
    CHECK(!controller.mediaAvailable());
    controller.shutdown();
    plugins.shutdown();
    w.bridge.shutdown();
    RustBridge restarted;
    QString startupError;
    CHECK_INFO(restarted.initialize(w.resourceDirectory, w.directory.path(), &startupError), startupError);
    CHECK(!restarted.invoke("get_media_runtime").ok);
    const auto afterRestart = restarted.invoke("list_plugins");
    CHECK(afterRestart.ok);
    bool keptRemoved = false;
    for (const auto &entry : afterRestart.array()) {
        const auto plugin = entry.toObject();
        if (plugin.value("kind").toString() == "ffmpeg")
            keptRemoved = !plugin.value("available").toBool() && plugin.value("record").toObject().value("removed").toBool();
    }
    CHECK(keptRemoved);
    CHECK(!QFileInfo(w.directory.filePath("plugins/ffmpeg/seed")).exists());
    restarted.shutdown();
}
QString videoArchive() {
    auto archive = qEnvironmentVariable("FASTCMD_TEST_FFMPEG_ARCHIVE");
    if (archive.isEmpty()) {
        const auto manifest = QJsonDocument::fromJson(readFile(QDir(QStringLiteral(FASTCMD_TEST_RESOURCES)).filePath("vendor/ffmpeg-runtime.json"))).object();
        archive = QDir(QStringLiteral(FASTCMD_TEST_RESOURCES)).filePath("vendor/" + manifest.value("archive").toString());
    }
    return archive;
}
void video() {
    verifyVideo(QStringLiteral(FASTCMD_TEST_RESOURCES), false, videoArchive());
}
void videoYcgco() {
    Workspace w;
    // Use the source checkout's paired runtime, or the verified archive on CI.
    if (!w.bridge.invoke("get_media_runtime").ok)
        w.call("install_plugin", {{"kind", "ffmpeg"}, {"package", w.call("plugin_latest_package", {{"kind", "ffmpeg"}})},
                                  {"archive", videoArchive()}});
    const auto ffmpeg = w.call("get_media_runtime").toObject().value("ffmpeg").toString();
    auto generate = [&](const QStringList &args) {
        QProcess process;
        process.start(ffmpeg, QStringList{"-v", "error", "-nostdin"} + args);
        CHECK_INFO(process.waitForStarted(), process.errorString());
        CHECK(process.waitForFinished(30000));
        CHECK_INFO(process.exitCode() == 0, QString::fromUtf8(process.readAllStandardError()));
    };
    const auto ordinary = w.directory.filePath("ordinary.mp4");
    generate({"-f", "lavfi", "-i", "testsrc2=size=640x360:rate=25", "-t", "2", "-c:v", "libx264", ordinary});
    auto recording = qEnvironmentVariable("FASTCMD_TEST_YCGCO_VIDEO");
    if (recording.isEmpty()) {
        recording = w.directory.filePath("recording.mp4");
        // Reproduce the scrcpy AVC tags without changing the encoded pixels.
        generate({"-i", ordinary, "-c", "copy", "-bsf:v",
                  "h264_metadata=colour_primaries=2:transfer_characteristics=6:matrix_coefficients=8",
                  "-metadata", "comment=Recorded by scrcpy 4.0", recording});
    }
    CHECK_INFO(QFileInfo(recording).isFile(), recording);
    PluginController plugins(&w.bridge);
    VideoPreviewController controller(&w.bridge, &plugins);
    std::unique_ptr<QQuickImageProvider> provider(controller.createImageProvider());
    auto verifyFirstFrame = [&](const QString &filter) {
        WAIT(!controller.busy());
        CHECK_INFO(controller.loaded() && controller.message().isEmpty(), controller.message());
        CHECK(w.call("video_probe").toObject().value("preview_color_filter") == filter);
        CHECK(controller.position() == 0 && controller.frameSource().startsWith("image://video/live/"));
        const auto id = controller.frameSource().mid(QStringLiteral("image://video/").size());
        CHECK(!provider->requestImage(id, nullptr, {}).isNull());
    };
    controller.addFiles({recording, ordinary});
    verifyFirstFrame(QStringLiteral("setparams=colorspace=smpte170m"));
    controller.play();
    WAIT(controller.position() > 0 || !controller.playing());
    CHECK_INFO(controller.position() > 0 && controller.message().isEmpty(), controller.message());
    controller.selectVideo(1);
    verifyFirstFrame(QStringLiteral(""));
    controller.shutdown();
    plugins.shutdown();
}
void presetsLauncherUpdate() {
    Workspace w;
    PresetController preset(&w.bridge, nullptr);
    const auto color = preset.fromRgb(255, 0, 0, 128);
    CHECK(preset.toHex(color) == "#FF0000");
    CHECK(preset.toArgb(color) == "#80FF0000");
    CHECK(preset.fromHex(preset.toArgb(color)) == color);
    const auto rgb = preset.toRgb(color);
    CHECK(rgb.value("a") == 128 && rgb.value("r") == 255);
    const auto hsv = preset.toHsv(color);
    CHECK(preset.fromHsv(hsv.value("h").toInt(), hsv.value("s").toInt(),
                         hsv.value("v").toInt(), hsv.value("a").toInt()).rgba() == color.rgba());
    PluginController plugins(&w.bridge);
    SettingsController settings(&w.bridge, &plugins);
    AndroidController appAndroid(&w.bridge);
    appAndroid.stopAutoRefresh();
    ScrcpyDisplayController displays(&w.bridge, &appAndroid);
    AppController app(&w.bridge, &appAndroid, &displays);
    CHECK(app.createCommand("Launcher parity", "", "batch", "echo parity"));
    const auto id = selectedId(app);
    QWindow main, notch, panel;
    FloatingLauncherController launcher(&w.bridge, &app, &settings);
    launcher.setMainWindow(&main);
    launcher.attachWindows(&notch, &panel, 44, 108, 360, 480);
    for (const auto &style : {"default", "decade", "zio"}) {
        CHECK(settings.saveFloatingLauncherStyle(style));
        CHECK(launcher.style() == style);
    }
    CHECK(settings.saveFloatingLauncherEnabled(true));
    launcher.reconcile();
    CHECK(launcher.visible());
    const bool pinned = launcher.pinned();
    launcher.togglePinned();
    CHECK(launcher.pinned() != pinned);
    launcher.toggleExpanded();
    CHECK(launcher.expanded());
    launcher.collapse();
    CHECK(!launcher.expanded());
    launcher.attachDockWindow(&notch, 360, 64);
    CHECK(launcher.dockLaunchOrigin().isValid());
    launcher.setCardOpen(id, true);
    CHECK(launcher.isCardOpen(id));
    CHECK(launcher.beginCardReturn(id));
    CHECK(launcher.returningCardIds().contains(id));
    launcher.setCardOpen(id, false);
    CHECK(!launcher.isCardOpen(id));
    CHECK(settings.saveFloatingLauncherEnabled(false));
    CHECK(!launcher.visible());
    launcher.shutdown();

    const auto lock = w.directory.filePath("parity.lock");
    SingleInstanceLock primary(lock), secondary(lock);
    CHECK(primary.tryAcquire());
    CHECK(!secondary.tryAcquire());

    UpdateController updater(&w.bridge);
    CHECK(!updater.cancelDownload());
    CHECK(updater.releasePageUrl() == "https://github.com/popkter/FastCMD/releases");
    const auto appInfo = w.call("get_app_info").toObject();
    CHECK(appInfo["repo_url"].toString() == "https://github.com/popkter/FastCMD");
    const auto edition = appInfo["edition"].toString();
    CHECK(updater.currentEdition() == edition);
    const auto editionLabel = edition == "bundled" ? QStringLiteral("集成插件版")
        : edition == "clean" ? QStringLiteral("纯净安装版")
        : edition == "portable" ? QStringLiteral("免安装便携版") : QStringLiteral("开发构建");
    CHECK(updater.currentEditionLabel() == editionLabel);
    const QByteArray archive = QByteArray::fromHex("504b0506000000000000000000000000000000000000");
    const auto source = w.directory.filePath("source.zip");
    writeFile(source, archive);
    QJsonObject release{{"version", "99.0.0"}, {"name", "parity.zip"},
        {"url", QUrl::fromLocalFile(source).toString(QUrl::FullyEncoded)},
        {"size", archive.size()}, {"sha256", QString::fromLatin1(QCryptographicHash::hash(archive, QCryptographicHash::Sha256).toHex())},
        {"release_name", "FastCmd parity release"}, {"notes", "## Changes\nVerified offline update."},
        {"release_page_url", "https://github.com/popkter/FastCMD/releases/tag/v99.0.0"}};
    auto incorrect = release;
    incorrect["sha256"] = QString(64, '0');
    incorrect.remove("release_name");
    CHECK(updater.downloadUpdate(incorrect));
    CHECK(updater.releaseName() == "FastCmd v99.0.0");
    WAIT(updater.state() == "error");
    CHECK(updater.status().contains("checksum", Qt::CaseInsensitive));
    CHECK(updater.downloadPath().isEmpty());
    // A local file may finish before the cancel worker runs. Either completion
    // or cancellation is legitimate; neither may leave an error/partial file.
    CHECK(updater.downloadUpdate(release));
    CHECK(updater.cancelDownload());
    WAIT(updater.state() == "available" || updater.state() == "downloaded");
    if (updater.state() == "available") {
        CHECK(updater.downloadUpdate());
        WAIT(updater.state() == "downloaded");
    }
    const auto downloaded = updater.downloadPath();
    CHECK(readFile(downloaded) == archive);
    CHECK(QFileInfo(downloaded).fileName() == "parity.zip");
    CHECK(updater.releaseName() == release["release_name"].toString());
    CHECK(updater.releaseAssetName() == "parity.zip");
    CHECK(updater.releaseNotes() == release["notes"].toString());
    CHECK(updater.releasePageUrl() == release["release_page_url"].toString());
    const auto pending = w.call("update_get_pending").toObject();
    CHECK(pending["version"].toString() == "99.0.0" && pending["name"].toString() == "parity.zip");
    CHECK(pending["size"].toInteger() == archive.size());
    CHECK(pending["sha256"] == release["sha256"]);
    CHECK(QFileInfo(pending["path"].toString()).canonicalFilePath() == QFileInfo(downloaded).canonicalFilePath());
    UpdateController restored(&w.bridge);
    CHECK(restored.state() == "downloaded" && restored.downloadProgress() == 100);
    CHECK(restored.releaseName() == "FastCmd v99.0.0");
    CHECK(restored.releaseAssetName() == "parity.zip");
    CHECK(restored.releasePageUrl() == "https://github.com/popkter/FastCMD/releases");
    CHECK(QFileInfo(restored.downloadPath()).canonicalFilePath() == QFileInfo(downloaded).canonicalFilePath());
    // Delivery from Rust and the async completion callback uses separate queues.
    // Late check events must not overwrite an already validated pending update.
    for (const auto &state : {"checking", "available", "current", "failed"}) {
        w.bridge.appEventReceived("update_state_changed", QJsonObject{
            {"state", state}, {"version", "100.0.0"}});
        CHECK(restored.state() == "downloaded" && restored.downloadProgress() == 100);
        CHECK(restored.availableVersion() == "99.0.0");
        CHECK(restored.downloadPath() == pending["path"].toString());
        CHECK(updater.releaseName() == release["release_name"].toString());
        CHECK(updater.releaseNotes() == release["notes"].toString());
    }
    // All check outcomes must retain an already verified local package. The
    // same-version result also refreshes metadata without requesting a download.
    auto refreshedRelease = release;
    refreshedRelease["release_name"] = "FastCmd refreshed release title";
    refreshedRelease["notes"] = "## Updated notes\nKeep the verified local package.";
    refreshedRelease["release_page_url"] = "https://github.com/popkter/FastCMD/releases/tag/V99.0.0";
    int pendingNotifications = 0;
    const auto pendingConnection = QObject::connect(&restored, &UpdateController::updateAvailable,
        &restored, [&pendingNotifications] { ++pendingNotifications; });
    const auto checkRetainedPending = [&] {
        CHECK(restored.state() == "downloaded" && restored.downloadProgress() == 100);
        CHECK(restored.canChangeUpdateChannel());
        CHECK(restored.availableVersion() == "99.0.0");
        CHECK(restored.downloadPath() == pending["path"].toString());
        CHECK(restored.releaseName() == refreshedRelease["release_name"].toString());
        CHECK(restored.releaseNotes() == refreshedRelease["notes"].toString());
        CHECK(restored.releasePageUrl() == refreshedRelease["release_page_url"].toString());
        CHECK(w.call("update_get_pending").toObject() == pending);
    };
    RustResult sameVersion;
    sameVersion.ok = true;
    sameVersion.value = refreshedRelease;
    UpdateControllerTestAccess::finishCheck(restored, sameVersion);
    checkRetainedPending();
    CHECK(pendingNotifications == 1);
    RustResult checkFailed;
    checkFailed.errorMessage = "offline check failure";
    UpdateControllerTestAccess::finishCheck(restored, checkFailed);
    checkRetainedPending();
    CHECK(restored.status().contains(checkFailed.errorMessage));
    CHECK(restored.status().contains(QStringLiteral("仍可安装")));
    CHECK(pendingNotifications == 2);
    RustResult noRemoteRelease;
    noRemoteRelease.ok = true;
    noRemoteRelease.value = QJsonValue::Null;
    UpdateControllerTestAccess::finishCheck(restored, noRemoteRelease);
    checkRetainedPending();
    CHECK(pendingNotifications == 3);
    QObject::disconnect(pendingConnection);
    CHECK(restored.installLater());
    CHECK(w.call("update_cancel_download") == false);
    updater.shutdown();
    restored.shutdown();

    const auto storedPending = w.call("get_config").toObject()["update"].toObject()["pending_update"].toObject();
    // Equal-length tampering passed the former C++ existence/size checks. Startup
    // must now consult Rust's SHA-256 validation and discard the stale record.
    auto tampered = archive;
    tampered[0] = 'X';
    writeFile(downloaded, tampered);
    UpdateController corrupted(&w.bridge);
    CHECK(corrupted.state() == "idle" && corrupted.downloadPath().isEmpty());
    CHECK(w.call("update_get_pending").isNull());
    CHECK(w.call("get_config").toObject()["update"].toObject()["pending_update"].isNull());
    CHECK(!QFileInfo::exists(downloaded));
    corrupted.shutdown();

    // A valid package for an older version is also rejected; comparing version
    // strings for inequality would incorrectly offer this downgrade on startup.
    writeFile(downloaded, archive);
    auto obsoletePending = storedPending;
    obsoletePending["version"] = "0.0.1";
    auto updateConfig = w.call("get_config").toObject();
    auto update = updateConfig["update"].toObject();
    update["pending_update"] = obsoletePending;
    updateConfig["update"] = update;
    w.call("save_config", {{"config", updateConfig}});
    UpdateController obsolete(&w.bridge);
    CHECK(obsolete.state() == "idle" && obsolete.downloadPath().isEmpty());
    CHECK(w.call("update_get_pending").isNull());
    CHECK(w.call("get_config").toObject()["update"].toObject()["pending_update"].isNull());
    CHECK(!QFileInfo::exists(downloaded));
    obsolete.shutdown();

    // An uninitialized bridge gives a deterministic asynchronous check failure
    // without a network request. Events racing that callback must not win.
    RustBridge offlineBridge;
    UpdateController checking(&offlineBridge);
    CHECK(checking.checkForUpdates());
    CHECK(checking.state() == "checking");
    offlineBridge.appEventReceived("update_state_changed", QJsonObject{
        {"state", "available"}, {"version", "100.0.0"}});
    CHECK(checking.state() == "checking" && checking.availableVersion().isEmpty());
    WAIT(checking.state() == "error");
    offlineBridge.appEventReceived("update_state_changed", QJsonObject{{"state", "current"}});
    CHECK(checking.state() == "idle");
    checking.shutdown();
}
} // namespace

int main(int argc, char **argv) {
    // The runtime-refresh fixture is a real executable that intentionally fails
    // all probes, without creating a GUI or recursively running this test suite.
    if (QFileInfo(QString::fromLocal8Bit(argv[0])).fileName() == QStringLiteral("probe-fails.exe"))
        return 2;
    QApplication application(argc, argv);
    application.setQuitOnLastWindowClosed(false);
    if (argc > 1 && QString::fromLocal8Bit(argv[1]) == QStringLiteral("packaged-video")) {
        try {
            CHECK_INFO(argc == 4 || argc == 5, "Usage: controller_parity_test packaged-video <absolute resources directory> <verified FFmpeg archive> [plugin seed root]");
            const auto resources = QString::fromLocal8Bit(argv[2]);
            CHECK(QFileInfo(resources).isAbsolute() && QFileInfo(resources).isDir());
            const auto seedRoot = argc == 5 ? QString::fromLocal8Bit(argv[4]) : QString();
            if (!seedRoot.isEmpty()) CHECK(QFileInfo(seedRoot).isAbsolute() && QFileInfo(seedRoot).isDir());
            verifyVideo(resources, true, QString::fromLocal8Bit(argv[3]), seedRoot);
            std::fprintf(stderr, "PASS packaged-video: %s, managed probes, playback, PCM audio, lease, uninstall, repair and restart\n",
                seedRoot.isEmpty() ? "absent plugin, local install, same-video retry" : "four managed seeds, immediate video availability");
            return 0;
        } catch (const std::exception &error) {
            std::fprintf(stderr, "FAIL packaged-video: %s\n", error.what());
            return 1;
        }
    }
    int failures = 0;
    bool ran = false;
    for (const auto &[name, test] : QList<QPair<const char *, void(*)()>>{
        {"androidDeviceStartup", androidDeviceStartup},
        {"primaryNavigation", primaryNavigation},
        {"terminal", terminal}, {"terminalRuntimeRefresh", terminalRuntimeRefresh},
        {"terminalPersistence", terminalPersistence},
        {"scripts", scripts}, {"rememberedParameters", rememberedParameters}, {"settingsAndPlugins", settingsAndPlugins},
        {"videoMissingPlugin", videoMissingPlugin}, {"video", video}, {"videoYcgco", videoYcgco},
        {"presetsLauncherUpdate", presetsLauncherUpdate}}) {
        if (argc > 1 && QString::fromLocal8Bit(argv[1]) != QString::fromLatin1(name)) continue;
        ran = true;
        try { test(); std::fprintf(stderr, "PASS %s\n", name); }
        catch (const std::exception &error) { std::fprintf(stderr, "FAIL %s: %s\n", name, error.what()); ++failures; }
    }
    return failures || !ran ? 1 : 0;
}


