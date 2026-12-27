#include "rust_bridge.h"
#include "terminalitem.h"
#include "controllers/android_controller.h"
#include "controllers/app_controller.h"
#include "controllers/command_palette_controller.h"
#include "controllers/developer_console_controller.h"
#include "controllers/floating_launcher_controller.h"
#include "controllers/plugin_controller.h"
#include "controllers/preset_controller.h"
#include "controllers/settings_controller.h"
#include "controllers/scrcpy_display_controller.h"
#include "controllers/tool_list_model.h"
#include "controllers/update_controller.h"
#include "controllers/video_preview_controller.h"
#include "platform/global_hotkey.h"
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
#include <QQmlComponent>
#include <QQmlEngine>
#include <QQuickImageProvider>
#include <QQuickWindow>
#include <QRegularExpression>
#include <QScreen>
#include <QScopeGuard>
#include <QSemaphore>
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
#include <optional>
#include <stdexcept>
#include <thread>
#include <vterm.h>
#ifdef Q_OS_WIN
#include <qt_windows.h>
#endif

struct AndroidControllerTestAccess {
    static void discover(AndroidController &controller, const QStringList &serials) {
        controller.m_devices.clear();
        for (const auto &serial : serials)
            controller.m_devices.append(QVariantMap{{"serial", serial}, {"available", true}});
        controller.reconcileSelection();
        emit controller.stateChanged();
    }
};

struct AppControllerTestAccess {
    static void finishRecheck(AppController &app, const RustResult &result) {
        // Exercise the real post-install callback without running pip.
        app.m_pythonInstalling = true;
        app.finishPythonDoctorCheck(result);
    }
    static QJsonObject doctorArgs(const AppController &app) { return app.m_lastDoctorArgs; }
};

struct VideoPreviewControllerTestAccess {
    static auto previewCancel(const VideoPreviewController &controller) { return controller.m_previewCancel; }
    static auto previewGeneration(const VideoPreviewController &controller) { return controller.m_previewGeneration; }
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

struct RustBridgeTestAccess {
    static QThreadPool &rpc(RustBridge &bridge) { return bridge.m_rpcPool; }
    static QThreadPool &control(RustBridge &bridge) { return bridge.m_controlPool; }
    static QThreadPool &media(RustBridge &bridge) { return bridge.m_mediaPool; }
    static bool workerClaimed(RustBridge &bridge, const QString &key) {
        std::lock_guard lock(bridge.m_pendingOpsMutex);
        const auto op = bridge.m_pendingOps.constFind(key);
        return op != bridge.m_pendingOps.cend() && !op->queuedReply;
    }
    static void holdHandle(RustBridge &bridge, QSemaphore &ready, QSemaphore &resume) {
        std::unique_lock lock(bridge.m_handleMutex);
        ready.release();
        (void)resume.tryAcquire(1, 5000);
    }
    static bool observeVideoShutdown(RustBridge &bridge, QSemaphore &ready) {
        // Model an in-flight media call. The shared lock must remain held until
        // the Rust service sees shutdown, even if no actual decoder is installed.
        std::shared_lock lock(bridge.m_handleMutex);
        ready.release();
        QElapsedTimer timer;
        timer.start();
        while (timer.elapsed() < 5000) {
            if (bridge.m_shuttingDown.load(std::memory_order_acquire)) {
                auto *raw = fastcmd_invoke(bridge.m_handle, "video_seek", R"({"seconds":0})");
                if (!raw) return false;
                const auto reply = QJsonDocument::fromJson(QByteArray(raw)).object();
                fastcmd_free_string(raw);
                if (reply.value("error").toObject().value("code") == "closed") return true;
            }
            QThread::msleep(2);
        }
        return false;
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
    const auto generation = row(console.terminalTabs(), "tabId", first).value("generation").toULongLong();
    CHECK(generation > 0);
    // 64 KiB coalescing must trim precisely instead of dropping whole chunks.
    emit w.bridge.terminalDataReceived(first, QString(65536, QLatin1Char('a')) + QLatin1Char('$'), generation);
    CHECK(console.output().size() == 65536);
    CHECK(console.output().endsWith(QLatin1Char('$')));
    // Replace the history with a chunk starting with a surrogate pair, then
    // force a one-unit head trim so it must skip the whole pair, not orphan
    // the low surrogate.
    emit w.bridge.terminalDataReceived(first, QString(65536, QLatin1Char('a')), generation);
    emit w.bridge.terminalDataReceived(first,
        QStringLiteral("\U0001F600") + QString(65534, QLatin1Char('b')), generation);
    emit w.bridge.terminalDataReceived(first, QStringLiteral("$"), generation);
    CHECK(console.output().size() == 65535);
    CHECK(!console.output().at(0).isLowSurrogate());
    CHECK(console.output().startsWith(QLatin1Char('b')));
    CHECK(console.output().endsWith(QLatin1Char('$')));
    QString output;
    QObject::connect(&console, &DeveloperConsoleController::terminalData, &console,
        [&](const QString &id, const QString &text) { if (id == first) output += text; });
    const QString selection = "Write-Output ('PARITY_' + 'TERMINAL')";
    CHECK(console.writeInputToTab(first, selection + "\r"));
    WAIT(output.contains("PARITY_TERMINAL"));
    QMetaObject::invokeMethod(&w.bridge, [&] {
        emit w.bridge.terminalDataReceived(first, "old-session-tail", generation);
    }, Qt::QueuedConnection);
    console.restart();
    WAIT(console.running());
    const auto restarted = row(console.terminalTabs(), "tabId", first).value("generation").toULongLong();
    CHECK(restarted > generation);
    QCoreApplication::sendPostedEvents(&w.bridge, QEvent::MetaCall);
    CHECK(!output.contains("old-session-tail"));
    CHECK(!console.output().contains("old-session-tail"));
    emit w.bridge.terminalDataReceived(first, "new-session", restarted);
    CHECK(console.output().endsWith("new-session"));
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
    QMetaObject::invokeMethod(&w.bridge, [&] {
        emit w.bridge.terminalDataReceived(first, "closed-session-tail", restarted);
    }, Qt::QueuedConnection);
    CHECK(console.closeTerminalTab(first));
    CHECK(console.terminalTabs().isEmpty());
    QCoreApplication::sendPostedEvents(&w.bridge, QEvent::MetaCall);
    CHECK(!output.contains("closed-session-tail"));
    bool replayed = false;
    QObject::connect(&console, &DeveloperConsoleController::terminalSnapshotData, &console,
        [&](const QString &id, const QString &) { if (id == first) replayed = true; });
    console.terminalReady();
    CHECK(!replayed);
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
// Reconstructs the console exactly like the QML console does: reset replaces
// the text, otherwise N lines leave the head and the chunk is appended. The
// reconstruction must stay byte-identical to AppController::consoleFor().
void consoleDeltaParity() {
    Workspace w;
    AndroidController android(&w.bridge);
    android.stopAutoRefresh();
    ScrcpyDisplayController displays(&w.bridge, &android);
    AppController app(&w.bridge, &android, &displays);
    app.navigate("custom");
    CHECK(app.createCommand("Delta fixture", "", "batch", "echo delta"));
    const auto id = selectedId(app);

    // Mirrors the QML console: head removals commute with tail appends, so a
    // delta is applied as "append then trim" — this round's evictions happen
    // while the lines are appended and can exceed the old text's line count.
    const auto trimLines = [](QString &text, int trimmedLines) {
        for (int removed = 0; removed < trimmedLines; ++removed) {
            const auto newline = text.indexOf(QLatin1Char('\n'));
            if (newline < 0) { text.clear(); return; }
            text.remove(0, newline + 1);
        }
    };
    QString rebuilt, sessionRebuilt, selectedRebuilt;
    int resetDeltas = 0, deltaCount = 0;
    QObject::connect(&app, &AppController::toolConsoleDelta, &app,
        [&](const QString &toolId, bool reset, int trimmedLines, const QString &appended) {
            if (toolId != id) return;
            ++deltaCount;
            if (reset) { rebuilt.clear(); ++resetDeltas; }
            rebuilt += appended;
            if (!reset) trimLines(rebuilt, trimmedLines);
        });
    // The selected-tool projection must mirror the per-tool stream.
    QObject::connect(&app, &AppController::consoleDelta, &app,
        [&](bool reset, int trimmedLines, const QString &appended) {
            if (reset) selectedRebuilt.clear();
            selectedRebuilt += appended;
            if (!reset) trimLines(selectedRebuilt, trimmedLines);
        });

    const auto pushDelta = [&](const QString &toolId, bool reset, int trimmed,
                               const QStringList &lines, qint64 baseSeq) {
        QJsonArray appended;
        for (int i = 0; i < lines.size(); ++i)
            appended.append(QJsonObject{{"seq", baseSeq + i}, {"stream", "stdout"}, {"text", lines.at(i)}});
        w.bridge.appEventReceived(QStringLiteral("console_delta"), QJsonObject{
            {"tool_id", toolId}, {"reset", reset}, {"trimmed_count", trimmed}, {"appended", appended}});
    };

    // Regular increments and a multi-line batch.
    pushDelta(id, false, 0, {"first", "second"}, 1);
    CHECK(app.consoleFor(id) == QStringLiteral("first\nsecond\n"));
    pushDelta(id, false, 0, {"third"}, 3);
    CHECK(rebuilt == app.consoleFor(id) && selectedRebuilt == app.consoleFor(id));
    // A fully stale replay changes nothing and emits nothing.
    const auto deltasBefore = deltaCount;
    pushDelta(id, false, 0, {"stale"}, 3);
    CHECK(deltaCount == deltasBefore && rebuilt == app.consoleFor(id));

    // Head trimming driven by the backend trimmed_count.
    pushDelta(id, false, 2, {"after-trim"}, 10);
    CHECK(rebuilt == app.consoleFor(id));
    CHECK(app.consoleFor(id) == QStringLiteral("third\nafter-trim\n"));

    // Local append messages (UI diagnostics) go through the same delta stream.
    app.appendConsoleMessage(QStringLiteral("local diagnostic\n"));
    CHECK(rebuilt == app.consoleFor(id));

    // Local cap eviction: both the 10k-line and the 200KB limits must report
    // the evicted lines through trimmedLines.
    QStringList bulk;
    for (int i = 0; i < 10050; ++i) bulk.append(QStringLiteral("line-%1").arg(i));
    pushDelta(id, false, 0, bulk, 100);
    CHECK(rebuilt == app.consoleFor(id));
    CHECK(rebuilt == bulk.last(10000).join(QLatin1Char('\n')) + QLatin1Char('\n'));
    QStringList wide;
    for (int i = 0; i < 2100; ++i) wide.append(QString(100, QLatin1Char('w')));
    pushDelta(id, false, 0, wide, 12000);
    CHECK(rebuilt == app.consoleFor(id));
    CHECK(rebuilt == wide.last(200000 / 101).join(QLatin1Char('\n')) + QLatin1Char('\n'));
    CHECK(selectedRebuilt == rebuilt);

    // Reset replaces the whole buffer.
    pushDelta(id, true, 0, {"fresh-start"}, 20000);
    CHECK(app.consoleFor(id) == QStringLiteral("fresh-start\n"));
    CHECK(rebuilt == app.consoleFor(id) && resetDeltas == 1);

    // A coalesced delta straddling the last snapshot sequence must not trim
    // already-present lines twice: 10,000 lines (seq 2..10001) plus an
    // overlapping batch trimmed_count=2 with [10001, 10002] stays 10,000 lines.
    {
        QStringList initial;
        initial.reserve(10000);
        for (int seq = 2; seq <= 10001; ++seq) initial.append(QString::number(seq));
        pushDelta(id, true, 0, initial, 2);
        CHECK(app.consoleFor(id) == initial.join(QLatin1Char('\n')) + QLatin1Char('\n'));
        pushDelta(id, false, 2, {"10001", "10002"}, 10001);
        const auto text = app.consoleFor(id);
        CHECK(text.count(QLatin1Char('\n')) == 10000);
        CHECK(text.startsWith(QStringLiteral("3\n")));
        CHECK(text.endsWith(QStringLiteral("10002\n")));
        CHECK(rebuilt == text && selectedRebuilt == text);

        // A lag recovery replays the complete ring. Keep local rows at their
        // original sequence, exactly once, and count their local evictions.
        app.appendConsoleMessage(QStringLiteral("local A\nlocal B\n"));
        QVector<RustConsoleLine> snapshot;
        for (int seq = 4; seq <= 10003; ++seq) snapshot.append({seq, QString::number(seq)});
        for (int replay = 0; replay < 2; ++replay) {
            w.bridge.consoleDeltaReceived(id, true, 0, snapshot);
            CHECK(rebuilt.count(QLatin1Char('\n')) == 10000);
            CHECK(rebuilt.startsWith(QStringLiteral("6\n")));
            CHECK(rebuilt.endsWith(QStringLiteral("10002\nlocal A\nlocal B\n10003\n")));
            CHECK(rebuilt == app.consoleFor(id) && selectedRebuilt == rebuilt);
        }
        pushDelta(id, false, 1, {"10004"}, 10004);
        CHECK(rebuilt.startsWith(QStringLiteral("7\n")));
        CHECK(rebuilt.count(QLatin1Char('\n')) == 10000);
        CHECK(rebuilt == app.consoleFor(id) && selectedRebuilt == rebuilt);

        // A disjoint generation clears old local rows. A partial diagnostic
        // must also evict cleanly even when QML cannot trim it as a whole row.
        pushDelta(id, true, 0, {"new-generation"}, 20000);
        CHECK(rebuilt == QStringLiteral("new-generation\n"));
        app.appendConsoleMessage(QStringLiteral("partial"));
        pushDelta(id, false, 0, initial, 20001);
        CHECK(rebuilt == initial.join(QLatin1Char('\n')) + QLatin1Char('\n'));
        CHECK(rebuilt == app.consoleFor(id) && selectedRebuilt == rebuilt);
    }

    // The session controller forwards the same stream for its own tool. Like
    // the QML card console, a late listener starts from a full snapshot.
    auto *session = qobject_cast<ToolSessionController *>(app.createToolSession(id));
    CHECK(session);
    sessionRebuilt = session->consoleText();
    QObject::connect(session, &ToolSessionController::consoleDelta, session,
        [&](bool reset, int trimmedLines, const QString &appended) {
            if (reset) sessionRebuilt.clear();
            sessionRebuilt += appended;
            if (!reset) trimLines(sessionRebuilt, trimmedLines);
        });
    pushDelta(id, false, 1, {"session-visible"}, 30001);
    CHECK(sessionRebuilt == session->consoleText() && sessionRebuilt == app.consoleFor(id));

    // A lazily loaded tool reports its full snapshot as a reset delta even
    // when the delta itself carried appended lines. Created outside the
    // AppController so no selection ever loads its console eagerly.
    const QString lazy = QStringLiteral("custom.delta-lazy");
    w.call("create_custom_tool", {{"tool", QJsonObject{
        {"id", lazy}, {"section", "custom"}, {"title", "Delta lazy"},
        {"executor", QJsonObject{{"kind", "batch"}, {"command", "echo lazy"}}}}}});
    pushDelta(lazy, false, 0, {"lazy-line"}, 1);
    CHECK(app.consoleFor(lazy).isEmpty()); // The snapshot is authoritative.
    CHECK(rebuilt == app.consoleFor(id)); // Unrelated tool: untouched.

    // The real clear_console round trip resets through the Rust event.
    app.selectTool(id);
    app.clearConsole();
    WAIT(app.consoleText().isEmpty());
    CHECK(rebuilt.isEmpty() && sessionRebuilt.isEmpty());
    CHECK(rebuilt == app.consoleFor(id));

    // Force a partially overlapping delivery against a real Rust snapshot.
    // Placeholder text proves that reconciliation used the authoritative
    // source while keeping the local message ahead of the newly arrived row.
    CHECK(app.runSelected({}));
    WAIT(!app.running() && app.consoleText().contains(QStringLiteral("delta\n")));
    const auto snapshot = w.call("get_console_snapshot", {{"tool_id", id}}).toArray();
    CHECK(snapshot.size() >= 2);
    const auto anchor = snapshot.at(snapshot.size()-2).toObject()["seq"].toInteger();
    const auto last = snapshot.last().toObject()["seq"].toInteger();
    w.bridge.consoleDeltaReceived(id, true, 0, {{anchor, "placeholder"}});
    app.appendConsoleMessage(QStringLiteral("local diagnostic\n"));
    w.bridge.consoleDeltaReceived(id, false, 1, {{anchor, "placeholder"}, {last, "placeholder"}});
    QString expected;
    for (const auto &entry : snapshot) {
        const auto row = entry.toObject();
        expected += row["text"].toString() + QLatin1Char('\n');
        if (row["seq"].toInteger() == anchor) expected += QStringLiteral("local diagnostic\n");
    }
    CHECK(app.consoleFor(id) == expected && rebuilt == expected);
    CHECK(sessionRebuilt == expected && selectedRebuilt == expected);
    app.clearConsole();
    WAIT(app.consoleText().isEmpty());
    CHECK(rebuilt.isEmpty() && sessionRebuilt.isEmpty() && selectedRebuilt.isEmpty());

    // ── Performance: 2000 high-frequency batches on the main thread.
    qint64 deltaNanos = 0, readNanos = 0;
    {
        QElapsedTimer timer;
        timer.start();
        for (int i = 0; i < 2000; ++i)
            pushDelta(id, false, 0, {QStringLiteral("perf-%1").arg(i)}, 40000 + i);
        deltaNanos = timer.nsecsElapsed();
        timer.restart();
        QString text;
        for (int i = 0; i < 100; ++i) text = app.consoleText();
        readNanos = timer.nsecsElapsed();
        CHECK(text == app.consoleFor(id));
        CHECK(rebuilt == app.consoleFor(id));
    }
    std::fprintf(stderr, "console delta perf: 2000 batches in %lld ms (%.1f us/batch), "
        "100 consoleText() reads in %lld ms\n", deltaNanos / 1000000,
        deltaNanos / 2000.0 / 1000.0, readNanos / 1000000);
    // Generous regression guard: the incremental cache keeps a batch at
    // microsecond scale; a full O(N) re-concatenation per batch is ~100x this.
    CHECK(deltaNanos < 2000000000);
    CHECK(readNanos < 2000000000);
    session->dispose();
}
void toolCatalogSharedState() {
    Workspace w;
    AndroidController android(&w.bridge);
    android.stopAutoRefresh();
    ScrcpyDisplayController displays(&w.bridge, &android);
    AppController app(&w.bridge, &android, &displays);
    app.navigate("custom");

    // reloadTools() fills the ADB annotations, sort mode and batched parameter
    // values through the single get_tool_catalog round trip.
    CHECK(app.createCommand("Catalog plain", "", "batch", "echo plain ${Name:seed}"));
    const auto plain = selectedId(app);
    CHECK(app.createCommand("Catalog adb", "", "batch", "adb -s emulator-5554 shell getprop"));
    const auto adbTool = selectedId(app);
    CHECK(app.toolData(plain).value("uses_android_device").toBool() == false);
    CHECK(app.toolData(adbTool).value("uses_android_device").toBool() == true);
    CHECK(app.toolData(adbTool).value("android_explicit_target").toBool() == true);
    CHECK(!app.toolData(adbTool).value("android_detection_reason").toString().isEmpty());

    app.selectTool(plain);
    w.call("set_parameter_values", {{"tool_id", plain}, {"values", QJsonObject{{"Name", "batched"}}}});
    app.reloadTools();
    // The selected tool's values came back with the catalog batch.
    CHECK(app.parameterValuesFor(plain).value("Name").toString() == QStringLiteral("batched"));
    CHECK(app.toolSortMode() == QStringLiteral("added_time"));
    CHECK(app.runningToolIds().isEmpty());

    // Sibling controllers consume the shared snapshot without extra FFI calls.
    PluginController plugins(&w.bridge);
    SettingsController settings(&w.bridge, &plugins);
    CommandPaletteController palette(&w.bridge, &app);
    FloatingLauncherController launcher(&w.bridge, &app, &settings);
    const auto paletteCount = palette.toolsModel()->count();
    CHECK(paletteCount == 2);
    CHECK(paletteCount == static_cast<int>(app.customToolsSnapshot().size()));
    // The snapshot rows carry the derived ADB fields the palette QML consumes.
    const auto paletteSelected = palette.selectedTool();
    CHECK(!paletteSelected.isEmpty());
    CHECK(paletteSelected.contains(QStringLiteral("uses_android_device")));
    CHECK(paletteSelected.contains(QStringLiteral("requires_android_device")));
    // Sort transitions propagate through the shared state.
    CHECK(app.setToolSortMode(QStringLiteral("name")));
    WAIT(palette.toolsModel()->count() == 2 && launcher.toolSortMode() == QStringLiteral("name")
        && palette.toolsModel()->data(palette.toolsModel()->index(0), ToolListModel::IdRole) == adbTool);
    CHECK(palette.toolsModel()->data(palette.toolsModel()->index(1), ToolListModel::IdRole) == plain);

    // Running-state transitions fan out through runningToolsChanged.
    w.bridge.appEventReceived(QStringLiteral("execution_state_changed"), QJsonObject{
        {"tool_id", plain}, {"running", true}, {"exit_code", 0}, {"status", "running"}});
    WAIT(app.runningToolIds().contains(plain));
    WAIT(launcher.runningScriptCount() == 1);
    WAIT(palette.runningFor(plain));
    w.bridge.appEventReceived(QStringLiteral("execution_state_changed"), QJsonObject{
        {"tool_id", plain}, {"running", false}, {"exit_code", 0}, {"status", "completed"}});
    WAIT(!app.runningToolIds().contains(plain));
    WAIT(launcher.runningScriptCount() == 0);
    WAIT(!palette.runningFor(plain));

    // Equal usage falls back to name. Running the second script must reorder
    // all three unfiltered views without changing their selections.
    auto *drawer = qobject_cast<ToolListModel *>(launcher.toolsModel());
    CHECK(drawer);
    CHECK(app.setToolSortMode(QStringLiteral("usage")));
    const auto plainAt = [&](int index) {
        return app.toolsModel()->indexOfTool(plain) == index
            && palette.toolsModel()->indexOfTool(plain) == index
            && drawer->indexOfTool(plain) == index;
    };
    WAIT(plainAt(1));
    palette.selectTool(adbTool);
    CHECK(app.runTool(plain, {}));
    WAIT(app.usageFor(plain) == 1 && !app.runningFor(plain) && plainAt(0));
    CHECK(selectedId(app) == plain && palette.selectedToolId() == adbTool);
    CHECK(app.parameterValuesFor(plain).value("Name").toString() == QStringLiteral("batched"));
    palette.setToolSearchQuery(QStringLiteral("Catalog"));
    CHECK(plainAt(0));
    palette.setToolSearchQuery(QString());
    CHECK(plainAt(0));

    // Tool deletion shrinks the shared snapshot everywhere.
    CHECK(app.deleteTool(adbTool));
    WAIT(palette.toolsModel()->count() == 1);
    CHECK(static_cast<int>(app.customToolsSnapshot().size()) == 1);
    palette.shutdown();
    launcher.shutdown();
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

    // Audit #1: saveTool/deleteTool address an explicit toolId instead of
    // silently targeting the current selection.
    CHECK(app.createCommand(QStringLiteral("测试脚本"), QString(), QStringLiteral("batch"), QStringLiteral("echo chinese")));
    const auto auditA = selectedId(app);
    CHECK(app.createCommand(QStringLiteral("beta"), QString(), QStringLiteral("batch"), QStringLiteral("echo beta")));
    const auto auditB = selectedId(app);
    app.selectTool(auditB);
    CHECK(selectedId(app) == auditB);
    CHECK(app.saveTool(auditA, QStringLiteral("alpha edited"), QString(), QStringLiteral("batch"), QStringLiteral("echo alpha")));
    CHECK(app.toolData(auditA).value(QStringLiteral("title")).toString() == QStringLiteral("alpha edited"));
    CHECK(app.toolData(auditA).value(QStringLiteral("executor")).toMap().value(QStringLiteral("command")).toString()
        == QStringLiteral("echo alpha"));
    CHECK(app.toolData(auditB).value(QStringLiteral("title")).toString() == QStringLiteral("beta"));
    CHECK(app.toolData(auditB).value(QStringLiteral("executor")).toMap().value(QStringLiteral("command")).toString()
        == QStringLiteral("echo beta"));
    // saveTool re-selects the edited tool; move the selection back to B.
    app.selectTool(auditB);
    CHECK(app.deleteTool(auditA));
    CHECK(app.toolData(auditA).value(QStringLiteral("id")).toString().isEmpty());
    CHECK(selectedId(app) == auditB);
    CHECK(app.toolData(auditB).value(QStringLiteral("title")).toString() == QStringLiteral("beta"));
    CHECK(app.toolData(auditB).value(QStringLiteral("executor")).toMap().value(QStringLiteral("command")).toString()
        == QStringLiteral("echo beta"));
    CHECK(!app.deleteTool(auditA)); // already deleted
    CHECK(selectedId(app) == auditB);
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
void pythonDoctor() {
    Workspace w;
    AndroidController android(&w.bridge);
    android.stopAutoRefresh();
    ScrcpyDisplayController displays(&w.bridge, &android);
    AppController app(&w.bridge, &android, &displays);
    app.navigate("custom");
    const QString missing = "fastcmd_parity_nonexistent_7462";
    CHECK(app.createCommand("Doctor", "", "python", "import " + missing));
    const auto script = selectedId(app);
    app.navigate("preset");
    const auto mainSelection = selectedId(app);

    QWindow mainWindow, paletteWindow;
    CommandPaletteController palette(&w.bridge, &app);
    palette.setMainWindow(&mainWindow);
    palette.attachWindow(&paletteWindow);
    palette.openFromBackground(script);
    palette.togglePinned();
    CHECK(palette.visible() && !mainWindow.isVisible());
    QStringList suggestions;
    QObject::connect(&app, &AppController::pythonDoctorInstallSuggestion, &app,
        [&](const QString &packages) { suggestions.append(packages); });
    CHECK(palette.checkSelectedPythonDependencies());
    WAIT(!app.pythonDoctorChecking());
    CHECK(suggestions == QStringList{missing});
    CHECK(!palette.visible() && mainWindow.isVisible());
    CHECK(selectedId(app) == mainSelection);

    const auto args = AppControllerTestAccess::doctorArgs(app);
    CHECK(args.value("source").toString() == "import " + missing);
    QList<bool> results;
    QString status;
    QObject::connect(&app, &AppController::pythonDependencyInstallFinished, &app,
        [&](bool success, const QString &message) { results.append(success); status = message; });
    const auto recheck = [&](const RustResult &result, bool success) {
        const auto previous = results.size();
        AppControllerTestAccess::finishRecheck(app, result);
        CHECK(!app.pythonDependencyInstalling());
        CHECK(results.size() == previous + 1 && results.last() == success);
        CHECK(AppControllerTestAccess::doctorArgs(app) == (success ? QJsonObject{} : args));
    };
    recheck({false, {}, "io", "script unreadable"}, false);
    CHECK(status.contains("script unreadable"));
    recheck({true, QJsonObject{{"error", "probe failed"}, {"missing", QJsonArray{}}}}, false);
    CHECK(status.contains("probe failed"));
    recheck({true, QJsonObject{}}, false);
    CHECK(suggestions.size() == 1);
    recheck({true, QJsonObject{{"missing", QJsonArray{missing}}}}, false);
    CHECK(suggestions.size() == 2 && suggestions.last() == missing);
    recheck({true, QJsonObject{{"missing", QJsonArray{"transitive"}}}}, false);
    CHECK(suggestions.size() == 3 && suggestions.last() == "transitive");
    recheck({true, QJsonObject{{"missing", QJsonArray{}}}}, true);
    CHECK(suggestions.size() == 3);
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

    // All clicks below use the same visible rows. Volume persistence posts its
    // completion to the GUI thread, so the edits stay queued until WAIT pumps it.
    const auto c = w.directory.filePath("C.mp4");
    const auto d = w.directory.filePath("D.mp4");
    const auto e = w.directory.filePath("E.mp4");
    for (const auto &path : {c, d, e}) CHECK(QFile::copy(history, path));
    controller.addFiles({dropped, c, d, e});
    CHECK(controller.playlist().size() == 5);
    controller.setVolume(.45);
    controller.removeVideo(0);     // history
    controller.removeVideo(1);     // dropped
    controller.reorderVideo(4, 2); // E before C
    controller.selectVideo(3);     // D
    controller.removeVideo(1);     // already removed, never delete its successor
    controller.reorderVideo(3, 0); // drop target already removed
    CHECK(controller.busy() && controller.playlist().size() == 5);
    WAIT(!controller.busy());
    const auto rows = controller.playlist();
    CHECK(rows.size() == 3);
    CHECK(rows.at(0).toMap().value("name") == "E.mp4");
    CHECK(rows.at(1).toMap().value("name") == "C.mp4");
    CHECK(rows.at(2).toMap().value("name") == "D.mp4");
    CHECK(controller.fileName() == "D.mp4");

    // Shutdown drains edits without processing any GUI refreshes.
    controller.setVolume(.55);
    controller.removeVideo(0);
    controller.selectVideo(1);     // C
    controller.reorderVideo(2, 1); // D before C
    controller.shutdown();
    const auto stored = w.call("video_get_state").toObject().value("playlist").toObject();
    const auto savedRows = stored.value("playlist").toArray();
    CHECK(savedRows.size() == 2);
    CHECK(savedRows.at(0).toObject().value("name") == "D.mp4");
    CHECK(savedRows.at(1).toObject().value("name") == "C.mp4");
    CHECK(stored.value("selected") == savedRows.at(1).toObject().value("path"));
    plugins.shutdown();
}
// ConPTY can move the cursor, redraw a line or toggle cursor visibility even
// between letters. Match the same screen text as the desktop terminal.
class ProbeTerminal {
public:
    static constexpr int columns = 256, rows = 40;

    ProbeTerminal() {
        vterm_set_utf8(vt.get(), 1);
        screen = vterm_obtain_screen(vt.get());
        clear();
    }
    void clear() { vterm_screen_reset(screen, 1); }
    void feed(const QString &chunk) {
        const auto bytes = chunk.toUtf8();
        vterm_input_write(vt.get(), bytes.constData(), bytes.size());
        vterm_screen_flush_damage(screen);
    }
    QString text() const {
        const VTermRect area{0, rows, 0, columns};
        const auto size = vterm_screen_get_text(screen, nullptr, 0, area);
        QByteArray bytes(static_cast<qsizetype>(size), Qt::Uninitialized);
        vterm_screen_get_text(screen, bytes.data(), size, area);
        return QString::fromUtf8(bytes).trimmed();
    }
private:
    std::unique_ptr<VTerm, decltype(&vterm_free)> vt{vterm_new(rows, columns), vterm_free};
    VTermScreen *screen;
};

void terminalProbeRendering() {
    ProbeTerminal probe;
    probe.feed("scrcpy --version; 'FC_' + 'SUCCESS'\r\ns\x1b[?2");
    probe.feed("5lcrcpy\x1b[?25h \x1b[32m4.0\x1b[m\r\n");
    CHECK(probe.text().contains(QRegularExpression("scrcpy [0-9]")));
    CHECK(!probe.text().contains("FC_SUCCESS"));
    probe.feed("FC_SU\x1b[?25lCCESS\x1b[?25h");
    CHECK(probe.text().contains("FC_SUCCESS"));
    probe.clear();
    CHECK(probe.text().isEmpty());
    probe.feed("\x1b]0;FC_SUCCESS\a" "scrcpy 4.0\r\x1b[2Kcommand failed");
    CHECK(probe.text() == "command failed");
}

void terminalInterrupt() {
    Workspace w;
    DeveloperConsoleController console(&w.bridge, w.directory.path());
    console.ensureStarted();
    WAIT(console.running());
    const auto tab = console.activeTerminalTabId();
    ProbeTerminal probe;
    QObject listener;
    QObject::connect(&console, &DeveloperConsoleController::terminalData, &listener,
        [&](const QString &id, const QString &text) { if (id == tab) probe.feed(text); });

    QQmlEngine engine;
    QQuickWindow window;
    window.resize(960, 540);
    QQmlComponent component(&engine, QUrl::fromLocalFile(
        QStringLiteral(FASTCMD_QML_DIR "/components/DeveloperConsole.qml")));
    std::unique_ptr<QQuickItem> page(qobject_cast<QQuickItem *>(component.createWithInitialProperties({
        {"parent", QVariant::fromValue(window.contentItem())},
        {"parentWindow", QVariant::fromValue(&window)},
        {"controller", QVariant::fromValue(&console)}})));
    CHECK_INFO(page, component.errorString());
    page->setSize(window.size());
    auto *view = page->findChild<TerminalItem *>("terminalView");
    CHECK(view);
    window.show();
    window.requestActivate();
    view->forceActiveFocus();
    WAIT(view->hasActiveFocus());
    const auto ctrlC = [&](bool repeat = false) {
        QKeyEvent press(QEvent::KeyPress, Qt::Key_C, Qt::ControlModifier, QString(QChar(3)), repeat);
        QCoreApplication::sendEvent(&window, &press);
        QKeyEvent release(QEvent::KeyRelease, Qt::Key_C, Qt::ControlModifier, {}, repeat);
        QCoreApplication::sendEvent(&window, &release);
    };

    // Split the markers so echoed input can't satisfy the output checks. The
    // variable survives Ctrl+C only if the same PowerShell session is reused.
    CHECK(console.writeInput("function global:prompt { 'FC_' + 'READY> ' }; "
        "$tag = 'FC_'; $tag + 'BUSY'; Start-Sleep 60; $tag + 'FINISHED'\r"));
    WAIT(probe.text().contains("FC_BUSY"));
    view->selectAll();
    const auto selection = view->selectionText();
    CHECK(selection.contains("FC_BUSY"));
    ctrlC();
    CHECK(!view->hasSelection());
    CHECK(QApplication::clipboard()->text() == selection);
    ctrlC(true);
    CHECK(!waitFor([&] { return probe.text().contains("FC_READY>"); }, 300));
    ctrlC();
    WAIT(probe.text().contains("FC_READY>"));
    CHECK(!probe.text().contains("FC_FINISHED"));
    CHECK(console.activeTerminalTabId() == tab && console.running());
    CHECK(console.writeInput("$tag + 'RESUMED'\r"));
    WAIT(probe.text().contains("FC_RESUMED"));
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

    ProbeTerminal probe;
    console.ensureStarted();
    WAIT(console.running());
    tab = console.activeTerminalTabId();
    QObject listener;
    QObject::connect(&console, &DeveloperConsoleController::terminalData, &listener,
        [&](const QString &id, const QString &text) { if (id == tab) probe.feed(text); });
    console.resizeTerminal(ProbeTerminal::columns, ProbeTerminal::rows);
    console.terminalReady();
    const auto waitForMarker = [&](const QString &marker, int timeout) {
        const bool found = waitFor([&] { return probe.text().contains(marker); }, timeout);
        CHECK_INFO(found, "Missing " + marker + "\n" + probe.text());
    };
    CHECK(console.writeInputToTab(tab, "'FC_' + 'READY'\r"));
    waitForMarker("FC_READY", 30000);
    int sequence = 0;
    for (const auto &[command, expected] : probes) {
        probe.clear();
        // Neither echoed input nor a redraw of a previous result can complete this probe.
        const auto suffix = QStringLiteral("SUCCESS_%1").arg(++sequence);
        const auto input = command + "; if ($? -and $LASTEXITCODE -eq 0) { 'FC_' + '" + suffix + "' }\r";
        CHECK(console.writeInputToTab(tab, input));
        waitForMarker("FC_" + suffix, 20000);
        const auto visible = probe.text();
        CHECK_INFO(visible.contains(QRegularExpression(expected)), command + "\n" + visible);
    }
    probe.clear();
    CHECK(console.writeInputToTab(tab,
        "python3 -c 'import sys; sys.exit(12)' && 'FC_' + 'WRONG'; "
        "if (!$? -and $LASTEXITCODE -eq 12) { 'FC_' + 'FAILED_AS_EXPECTED' }\r"));
    waitForMarker("FC_FAILED_AS_EXPECTED", 20000);
    CHECK_INFO(!probe.text().contains("FC_WRONG"), probe.text());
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
    const auto verifyVideoOpened = [&](const QString &stage) {
        const auto details = [&] {
            return QStringLiteral("%1 file=%2 loaded=%3 busy=%4 available=%5 installing=%6 message=%7")
                .arg(stage, controller.fileName()).arg(controller.loaded()).arg(controller.busy())
                .arg(controller.mediaAvailable()).arg(controller.mediaInstalling()).arg(controller.message());
        };
        // FFprobe has its own 30 s deadline. The first frame decoder starts
        // only after it succeeds and has a separate 15 s deadline.
        CHECK_INFO(waitFor([&] { return controller.loaded(); }, 30000), details());
        CHECK_INFO(waitFor([&] { return !controller.busy(); }), details());
        CHECK_INFO(controller.loaded() && !controller.frameSource().isEmpty()
            && controller.message().isEmpty(), details());
    };
    verifyVideoOpened(QStringLiteral("initial open"));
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
    // Queue two superseding ranges before Qt can deliver the first reply.
    // The initial busy notifications have no images and must never expose
    // either stale batch, even transiently while starting its successor.
    bool staleRange = false;
    const auto rangeObserver = QObject::connect(&controller, &VideoPreviewController::thumbnailsChanged,
        &controller, [&] {
            const auto frames = controller.thumbnails();
            if (!frames.isEmpty() && frames.first().toMap().value("start").toDouble() > 0)
                staleRange = true;
        });
    controller.requestThumbnails(1.5, 2.5, 100);
    controller.requestThumbnails(.5, 1.5, 100);
    controller.requestThumbnails(0, 3, 100);
    WAIT(!controller.thumbnailBusy() && !controller.thumbnails().isEmpty());
    QObject::disconnect(rangeObserver);
    CHECK(!staleRange && controller.thumbnails().first().toMap().value("start").toDouble() == 0);
    const auto thumbnailId = controller.thumbnails().first().toMap().value("source").toString().section('/', -1);
    const auto thumbnail = provider->requestImage(thumbnailId, nullptr, {});
    CHECK(!thumbnail.isNull());
    // Superseding a hover cancels work before the original reply is delivered.
    // Invalidate its failure path too, even when extraction has already finished.
    controller.requestPreview(.25);
    const auto original = VideoPreviewControllerTestAccess::previewCancel(controller);
    const auto initialGeneration = VideoPreviewControllerTestAccess::previewGeneration(controller);
    controller.requestPreview(.25);
    CHECK(original && !original->load());
    controller.requestPreview(.75);
    CHECK(original->load());
    CHECK(VideoPreviewControllerTestAccess::previewGeneration(controller) > initialGeneration);
    controller.requestPreview(1.25);
    WAIT(!controller.previewBusy());
    CHECK(!controller.previewSource().isEmpty() && controller.previewTime() == 1.25);
    CHECK(controller.mediaAvailable() && controller.message().isEmpty());
    controller.clearPreview();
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
    WAIT(!controller.loaded() && controller.playlist().isEmpty());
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
        verifyVideoOpened(QStringLiteral("reinstall"));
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
    verifyVideoOpened(QStringLiteral("repair"));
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
    {
        // A saturated general pool must not delay a pause/seek barrier, the
        // next selection or final shutdown. No nested event loop is allowed.
        auto &pool = RustBridgeTestAccess::rpc(w.bridge);
        const int workers = pool.maxThreadCount();
        QSemaphore held, resume;
        std::atomic_bool timedOut = false;
        const auto unblock = qScopeGuard([&] { resume.release(workers); pool.waitForDone(); });
        for (int i = 0; i < workers; ++i) {
            pool.start([&] {
                held.release();
                if (!resume.tryAcquire(1, 15000)) timedOut = true;
            });
        }
        CHECK(held.tryAcquire(workers, 5000));
        QObject sentinel;
        bool reentered = false;
        QMetaObject::invokeMethod(&sentinel, [&] { reentered = true; }, Qt::QueuedConnection);
        const auto oldPosition = controller.position();
        controller.setVolume(.37);
        controller.selectVideo(1);
        CHECK(!reentered);
        verifyFirstFrame(QStringLiteral(""));
        CHECK(controller.fileName() == "ordinary.mp4");
        const auto entries = w.call("video_get_state").toObject().value("playlist").toObject().value("playlist").toArray();
        CHECK(std::abs(entries.at(0).toObject().value("position").toDouble() - oldPosition) < .002);
        CHECK(entries.at(1).toObject().value("position").toDouble() == 0);
        CHECK(std::abs(controller.volume() - .37) < .001);
        controller.setVolume(.5);
        controller.setVolume(.6);
        controller.shutdown();
        CHECK(!timedOut);
        CHECK(std::abs(w.call("video_get_state").toObject().value("playback").toObject().value("volume").toDouble() - .6) < .001);
    }
    plugins.shutdown();
}
void globalHotkeys() {
    // Static parsing and formatting helpers, independent of any workspace.
    unsigned int modifiers = 0, vk = 0;
    CHECK(GlobalHotkeyManager::parseHotkey(QStringLiteral("Ctrl+Alt+K"), &modifiers, &vk));
    CHECK(vk == 'K');
    CHECK(modifiers == (0x0002u | 0x0001u));
    CHECK(GlobalHotkeyManager::parseHotkey(QStringLiteral("Alt+Space"), &modifiers, &vk));
    CHECK(vk == 0x20 && modifiers == 0x0001u);
    CHECK(GlobalHotkeyManager::parseHotkey(QStringLiteral("Ctrl+Shift+F12"), &modifiers, &vk));
    CHECK(vk == 0x7B && modifiers == (0x0002u | 0x0004u));
    CHECK(GlobalHotkeyManager::parseHotkey(QStringLiteral("Win+BracketLeft"), &modifiers, &vk));
    CHECK(vk == 0xDB && modifiers == 0x0008u);
    CHECK(GlobalHotkeyManager::parseHotkey(QStringLiteral("ctrl+alt+shift+win+PageDown"), &modifiers, &vk));
    CHECK(vk == 0x22 && modifiers == (0x0001u | 0x0002u | 0x0004u | 0x0008u));
    CHECK(!GlobalHotkeyManager::parseHotkey(QStringLiteral("Ctrl+Alt"), &modifiers, &vk)); // modifier-only
    CHECK(!GlobalHotkeyManager::parseHotkey(QStringLiteral("Ctrl"), &modifiers, &vk));
    CHECK(!GlobalHotkeyManager::parseHotkey(QStringLiteral("Ctrl+K+J"), &modifiers, &vk)); // two primaries
    CHECK(!GlobalHotkeyManager::parseHotkey(QStringLiteral("Ctrl+"), &modifiers, &vk));
    CHECK(!GlobalHotkeyManager::parseHotkey(QString(), &modifiers, &vk));
    CHECK(!GlobalHotkeyManager::parseHotkey(QStringLiteral("Ctrl+F25"), &modifiers, &vk));
    CHECK(!GlobalHotkeyManager::parseHotkey(QStringLiteral("Ctrl+Paragraph"), &modifiers, &vk));

    CHECK(GlobalHotkeyManager::formatKeyEvent(Qt::Key_K, Qt::ControlModifier | Qt::AltModifier)
        == QStringLiteral("Ctrl+Alt+K"));
    CHECK(GlobalHotkeyManager::formatKeyEvent(Qt::Key_Space, Qt::AltModifier) == QStringLiteral("Alt+Space"));
    CHECK(GlobalHotkeyManager::formatKeyEvent(Qt::Key_F12, Qt::ShiftModifier | Qt::ControlModifier)
        == QStringLiteral("Ctrl+Shift+F12"));
    CHECK(GlobalHotkeyManager::formatKeyEvent(Qt::Key_F13, Qt::ControlModifier) == QStringLiteral("Ctrl+F13"));
    CHECK(GlobalHotkeyManager::formatKeyEvent(Qt::Key_L, Qt::MetaModifier) == QStringLiteral("Win+L"));
    CHECK(GlobalHotkeyManager::formatKeyEvent(Qt::Key_BracketLeft, Qt::MetaModifier) == QStringLiteral("Win+BracketLeft"));
    CHECK(GlobalHotkeyManager::formatKeyEvent(Qt::Key_Z,
        Qt::ControlModifier | Qt::MetaModifier | Qt::AltModifier | Qt::ShiftModifier)
        == QStringLiteral("Ctrl+Alt+Shift+Win+Z"));
    CHECK(GlobalHotkeyManager::formatKeyEvent(Qt::Key_A, Qt::NoModifier).isEmpty());
    CHECK(GlobalHotkeyManager::formatKeyEvent(Qt::Key_Control, Qt::ControlModifier).isEmpty());
    CHECK(GlobalHotkeyManager::formatKeyEvent(Qt::Key_Shift, Qt::ShiftModifier).isEmpty());
    CHECK(GlobalHotkeyManager::formatKeyEvent(Qt::Key_Alt, Qt::AltModifier).isEmpty());
    CHECK(GlobalHotkeyManager::formatKeyEvent(Qt::Key_Meta, Qt::MetaModifier).isEmpty());
    CHECK(GlobalHotkeyManager::formatKeyEvent(Qt::Key_Escape, Qt::ControlModifier).isEmpty());
    CHECK(GlobalHotkeyManager::formatKeyEvent(Qt::Key_unknown, Qt::ControlModifier).isEmpty());

    // Offscreen registration is simulated: tests never collide with a running
    // FastCmd instance that owns the same hotkey on the developer's desktop.
    Workspace w;
    PluginController plugins(&w.bridge);
    SettingsController settings(&w.bridge, &plugins);
    CHECK(settings.globalHotkeyEnabled());
    CHECK(settings.globalHotkey() == QStringLiteral("Ctrl+Alt+K"));
    GlobalHotkeyManager manager;
    settings.setGlobalHotkeyManager(&manager);
    CHECK(manager.enabled() && manager.registered() && !manager.conflict());
    CHECK(manager.statusText() == QStringLiteral("已生效"));
    CHECK(manager.hotkey() == QStringLiteral("Ctrl+Alt+K"));
    CHECK(settings.globalHotkeyRegistered() && !settings.globalHotkeyConflict());
    CHECK(settings.globalHotkeyStatus() == QStringLiteral("已生效"));
    CHECK(settings.formatRecordedHotkey(static_cast<int>(Qt::Key_J), static_cast<int>(Qt::ControlModifier))
        == QStringLiteral("Ctrl+J"));

    CHECK(settings.saveGlobalHotkey(QStringLiteral(" ctrl+alt+p ")));
    CHECK(settings.globalHotkey() == QStringLiteral("Ctrl+Alt+P"));
    CHECK(manager.hotkey() == QStringLiteral("Ctrl+Alt+P") && manager.registered());
    // Invalid and reserved chords are rejected without touching the config.
    CHECK(!settings.saveGlobalHotkey(QStringLiteral("Alt+Tab")));
    CHECK(!settings.saveGlobalHotkey(QStringLiteral("Alt+F4")));
    CHECK(!settings.saveGlobalHotkey(QStringLiteral("Ctrl+Alt+Delete")));
    CHECK(!settings.saveGlobalHotkey(QStringLiteral("Win+L")));
    CHECK(!settings.saveGlobalHotkey(QStringLiteral("Ctrl+C")));
    CHECK(!settings.saveGlobalHotkey(QStringLiteral("P")));
    CHECK(!settings.saveGlobalHotkey(QStringLiteral("Ctrl+F25")));
    CHECK(settings.globalHotkey() == QStringLiteral("Ctrl+Alt+P"));
    CHECK(!settings.configurationStatus().isEmpty());
    CHECK(settings.saveGlobalHotkeyEnabled(false));
    CHECK(!settings.globalHotkeyEnabled());
    CHECK(!manager.enabled());
    CHECK(manager.statusText() == QStringLiteral("已关闭"));
    CHECK(settings.saveGlobalHotkeyEnabled(true));
    CHECK(manager.enabled() && manager.registered());
    CHECK(settings.resetGlobalHotkey());
    CHECK(settings.globalHotkey() == QStringLiteral("Ctrl+Alt+K"));
    CHECK(manager.hotkey() == QStringLiteral("Ctrl+Alt+K") && manager.registered());
    CHECK(w.call("get_config").toObject()["floating_launcher"].toObject()["global_hotkey"].toString()
        == QStringLiteral("Ctrl+Alt+K"));

    // Audit #7: a failed registration rolls back atomically. The persisted
    // config keeps the previous chord and the old binding stays registered.
    manager.setSimulatedConflictForTesting(true);
    CHECK(!settings.saveGlobalHotkey(QStringLiteral("Alt+F9")));
    CHECK(settings.globalHotkey() == QStringLiteral("Ctrl+Alt+K"));
    CHECK(w.call("get_config").toObject()["floating_launcher"].toObject()["global_hotkey"].toString()
        == QStringLiteral("Ctrl+Alt+K"));
    CHECK(manager.registered());
    CHECK(manager.hotkey() == QStringLiteral("Ctrl+Alt+K"));
    CHECK(manager.statusText() == QStringLiteral("已生效"));
    CHECK(settings.configurationStatus().contains(QStringLiteral("占用")));
    manager.setSimulatedConflictForTesting(false);
    CHECK(settings.saveGlobalHotkey(QStringLiteral("Alt+F9")));
    CHECK(settings.globalHotkey() == QStringLiteral("Alt+F9"));
    CHECK(manager.hotkey() == QStringLiteral("Alt+F9") && manager.registered());

#ifdef Q_OS_WIN
    // Deny replacement of this isolated config file, while allowing reads.
    // Both changing an active chord and enabling a disabled chord must be atomic.
    const auto denyConfigReplacement = [&](auto save) {
        const auto config = w.directory.filePath(QStringLiteral("config.json"));
        const auto file = CreateFileW(reinterpret_cast<LPCWSTR>(config.utf16()), GENERIC_READ,
            FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
        CHECK(file != INVALID_HANDLE_VALUE);
        const auto release = qScopeGuard([file] { CloseHandle(file); });
        CHECK(!save());
        CHECK(!settings.configurationStatus().isEmpty());
    };
    denyConfigReplacement([&] { return settings.saveGlobalHotkey(QStringLiteral("Ctrl+Alt+U")); });
    CHECK(manager.hotkey() == QStringLiteral("Alt+F9") && manager.registered());
    CHECK(settings.globalHotkey() == manager.hotkey());
    CHECK(w.call("get_config")["floating_launcher"]["global_hotkey"].toString() == manager.hotkey());
    CHECK(settings.saveGlobalHotkeyEnabled(false));
    denyConfigReplacement([&] { return settings.saveGlobalHotkeyEnabled(true); });
    CHECK(!manager.registered() && !manager.enabled() && !settings.globalHotkeyEnabled());
    CHECK(!w.call("get_config")["floating_launcher"]["hotkey_enabled"].toBool());
#endif
    CHECK(settings.saveGlobalHotkeyEnabled(false));
    manager.setSimulatedConflictForTesting(true);
    CHECK(!settings.saveGlobalHotkeyEnabled(true));
    CHECK(!settings.globalHotkeyEnabled() && !manager.enabled() && !manager.registered());
    CHECK(settings.configurationStatus().contains(QStringLiteral("占用")));
    manager.setSimulatedConflictForTesting(false);
    CHECK(settings.saveGlobalHotkey(QStringLiteral("Alt+F9")));
    settings.setGlobalHotkeyRecording(true);
    CHECK(!manager.registered());
    manager.setSimulatedConflictForTesting(true);
    CHECK(!settings.saveGlobalHotkey(QStringLiteral("Alt+F10")));
    CHECK(!manager.registered() && manager.hotkey() == QStringLiteral("Alt+F9"));
    manager.setSimulatedConflictForTesting(false);
    settings.setGlobalHotkeyRecording(false);
    CHECK(manager.registered() && manager.hotkey() == QStringLiteral("Alt+F9"));

    // Chords persist across a settings reload.
    CHECK(settings.saveGlobalHotkey(QStringLiteral("Alt+Space")));
    SettingsController reloaded(&w.bridge, &plugins);
    CHECK(reloaded.globalHotkey() == QStringLiteral("Alt+Space"));
    CHECK(reloaded.globalHotkeyEnabled());
    manager.shutdown();
    CHECK(!manager.enabled() && !manager.registered());
    plugins.shutdown();
}
void commandPalette() {
    Workspace w;
    AndroidController android(&w.bridge);
    android.stopAutoRefresh();
    ScrcpyDisplayController displays(&w.bridge, &android);
    AppController app(&w.bridge, &android, &displays);
    app.navigate("custom");
    CHECK(app.createCommand("Palette alpha", "", "batch", "echo alpha ${name:one}"));
    const auto alpha = selectedId(app);
    CHECK(app.createCommand("Palette beta", "", "batch", "echo beta"));
    const auto beta = selectedId(app);
    CHECK(app.createCommand(QStringLiteral("测试脚本"), QString(), QStringLiteral("batch"),
        QStringLiteral("echo chinese")));
    const auto chinese = selectedId(app);
    // Move the main window selection away from the custom section.
    app.navigate("preset");
    app.selectTool("preset.colors");
    const auto appSelection = selectedId(app);
    CHECK(app.section() == QStringLiteral("preset"));

    CommandPaletteController palette(&w.bridge, &app);
    QWindow window;
    palette.attachWindow(&window);
    CHECK(!palette.visible());
    CHECK(palette.toolsModel()->count() == 3);
    // The palette auto-selects the first custom script on construction and
    // never leaks that selection into the main app controller.
    CHECK(!palette.selectedToolId().isEmpty());
    CHECK(palette.selectedToolId()
        == palette.toolsModel()->data(palette.toolsModel()->index(0), ToolListModel::IdRole).toString());
    CHECK(palette.selectedTool().value("id").toString() == palette.selectedToolId());
    CHECK(selectedId(app) == appSelection);

    // Decoupled selection: never touches AppController's section or selection.
    palette.selectTool(beta);
    CHECK(palette.selectedToolId() == beta);
    CHECK(palette.selectedTool().value("id").toString() == beta);
    CHECK(palette.selectedTool().value("title").toString().contains(QStringLiteral("beta")));
    CHECK(selectedId(app) == appSelection);
    CHECK(app.section() == QStringLiteral("preset"));
    CHECK(!palette.running());
    CHECK(palette.statusText() == QStringLiteral("就绪"));
    CHECK(!palette.isCustomScript(QStringLiteral("preset.colors")));
    CHECK(palette.isCustomScript(beta));

    // Decoupled search filtering.
    palette.setToolSearchQuery(QStringLiteral("alpha"));
    CHECK(palette.customScriptSearchQuery() == QStringLiteral("alpha"));
    CHECK(palette.toolsModel()->count() == 1);
    CHECK(palette.toolsModel()->data(palette.toolsModel()->index(0), ToolListModel::IdRole) == alpha);
    CHECK(app.customScriptSearchQuery().isEmpty());
    palette.setToolSearchQuery(QStringLiteral("no_such_palette_tool"));
    CHECK(palette.toolsModel()->count() == 0);
    palette.setToolSearchQuery(QString());
    CHECK(palette.toolsModel()->count() == 3);

    // Audit #6: the palette delegates matching to the Rust list_tools query,
    // so pinyin initials and full pinyin spellings match Chinese titles and
    // executor kinds match exactly like the main window search.
    palette.setToolSearchQuery(QStringLiteral("csjb"));
    CHECK(palette.toolsModel()->count() == 1);
    CHECK(palette.toolsModel()->data(palette.toolsModel()->index(0), ToolListModel::IdRole) == chinese);
    palette.setToolSearchQuery(QStringLiteral("ceshijiaoben"));
    CHECK(palette.toolsModel()->count() == 1);
    CHECK(palette.toolsModel()->data(palette.toolsModel()->index(0), ToolListModel::IdRole) == chinese);
    palette.setToolSearchQuery(QStringLiteral("batch"));
    const auto rustBatch = w.call("list_tools", {{QStringLiteral("query"), QStringLiteral("batch")},
        {QStringLiteral("mode"), app.toolSortMode()}, {QStringLiteral("section"), QStringLiteral("custom")}}).toArray();
    CHECK(rustBatch.size() == 3);
    CHECK(palette.toolsModel()->count() == rustBatch.size());
    palette.setToolSearchQuery(QStringLiteral("nonexistent_xyz_123"));
    CHECK(palette.toolsModel()->count() == 0);
    CHECK(palette.selectedToolId().isEmpty());
    palette.setToolSearchQuery(QString());
    CHECK(palette.toolsModel()->count() == 3);

    // Decoupled parameter editing shares the per-tool value cache.
    palette.selectTool(alpha);
    CHECK(palette.selectedParameterValues().value("name").toString() == QStringLiteral("one"));
    palette.updateParameterValue("name", "two", true);
    CHECK(palette.parameterValuesFor(alpha).value("name").toString() == QStringLiteral("two"));
    CHECK(app.parameterValuesFor(alpha).value("name").toString() == QStringLiteral("two"));
    CHECK(selectedId(app) == appSelection);
    CHECK(palette.resetParameterValue("name"));
    CHECK(palette.parameterValuesFor(alpha).value("name").toString() == QStringLiteral("one"));
    CHECK(palette.renderToolCommand(alpha, {}) == QStringLiteral("echo alpha one"));

    // Decoupled execution and console output.
    CHECK(palette.runSelected({}));
    WAIT(!palette.running());
    WAIT(palette.consoleText().contains(QStringLiteral("alpha")));
    CHECK(selectedId(app) == appSelection);
    CHECK(app.consoleText() != palette.consoleText());
    palette.clearConsole();
    WAIT(palette.consoleText().isEmpty());
    CHECK(!palette.runningFor(alpha));
    CHECK(!palette.statusFor(alpha).isEmpty());

    // Window state machine (offscreen focus handling is simulated).
    palette.openFromBackground();
    CHECK(palette.visible() && palette.backgroundMode());
    palette.togglePinned();
    CHECK(palette.pinned());
    palette.togglePinned();
    CHECK(!palette.pinned());
    palette.closePalette(false);
    CHECK(!palette.visible());
    palette.toggleFromMainWindow();
    CHECK(palette.visible() && !palette.backgroundMode());
    palette.closePalette(true);
    CHECK(!palette.visible());
    palette.toggleFromGlobal();
    CHECK(palette.visible());
    palette.closePalette(true);
    CHECK(!palette.visible());

    // Panel floating icon click toggles: while visible but not yet focused it
    // raises the window back; once focused the next click dismisses.
    palette.openFromBackground();
    CHECK(palette.visible() && palette.backgroundMode());
    palette.openFromBackground();
    CHECK(palette.visible());
    WAIT(window.isActive());
    palette.openFromBackground();
    CHECK(!palette.visible());

    // Opening with a preselected tool clears a hiding search filter.
    palette.setToolSearchQuery(QStringLiteral("beta"));
    palette.openFromBackground(alpha);
    CHECK(palette.visible());
    CHECK(palette.selectedToolId() == alpha);
    CHECK(palette.customScriptSearchQuery().isEmpty());
    palette.closePalette(false);

    // openMainWindow syncs the selection into the main AppController.
    palette.selectTool(alpha);
    int mainRequests = 0;
    QString requestedTool;
    QObject::connect(&palette, &CommandPaletteController::showMainWindowRequested, &palette,
        [&](const QString &toolId) { ++mainRequests; requestedTool = toolId; });
    palette.openMainWindow();
    CHECK(mainRequests == 1 && requestedTool == alpha);
    CHECK(!palette.visible());
    CHECK(selectedId(app) == alpha);
    CHECK(app.section() == QStringLiteral("custom"));

    // Export delegates per-tool, independent of the app selection.
    CHECK(palette.exportSelectedScriptToClipboard());
    const auto exported = QGuiApplication::clipboard()->text();
    CHECK(w.call("inspect_clipboard_import", {{"text", exported}})["tool"]["id"] == alpha);
    // Tray actions route preset tools and recent custom scripts separately.
    int presetRequests = 0, paletteToolRequests = 0;
    QString presetTool, paletteTool;
    QObject::connect(&app, &AppController::presetToolFromTrayRequested, &app,
        [&](const QString &toolId) { ++presetRequests; presetTool = toolId; });
    QObject::connect(&app, &AppController::paletteToolRequested, &app,
        [&](const QString &toolId) { ++paletteToolRequests; paletteTool = toolId; });
    app.openPresetToolFromTray("preset.colors");
    CHECK(presetRequests == 1 && presetTool == "preset.colors");
    app.openPresetToolFromTray("missing.preset");
    CHECK(presetRequests == 1);
    app.openRecentToolFromTray(alpha);
    CHECK(paletteToolRequests == 1 && paletteTool == alpha);
    app.openRecentToolFromTray("preset.colors");
    CHECK(paletteToolRequests == 1);

    // ── Joint C++/QML regression: load the REAL CommandPaletteWindow.qml on a
    // fresh engine, bound to these real controllers (Audit #3, #6, #9). The QML
    // window's bindings must reactively follow controller state transitions.
    {
        qputenv("QT_QUICK_CONTROLS_STYLE", "Basic");
        QQmlEngine engine;
        QQmlComponent component(&engine, QUrl::fromLocalFile(
            QStringLiteral(FASTCMD_QML_DIR) + QStringLiteral("/components/CommandPaletteWindow.qml")));
        if (component.status() != QQmlComponent::Ready) {
            QString details;
            for (const auto &error : component.errors())
                details += error.toString() + QLatin1Char('\n');
            CHECK_INFO(component.status() == QQmlComponent::Ready, details);
        }
        std::unique_ptr<QQuickWindow> paletteWindow(qobject_cast<QQuickWindow *>(
            component.createWithInitialProperties({
                {"controller", QVariant::fromValue(&palette)},
                {"terminalPluginInstalled", false}})));
        CHECK(paletteWindow);
        QWindow mainWindow;
        palette.setMainWindow(&mainWindow);
        mainWindow.show();
        mainWindow.requestActivate();
        WAIT(mainWindow.isActive());
        CHECK(paletteWindow->setProperty("secondaryDialogOpen", true));
        CHECK(palette.mainDialogOpen());
        palette.toggleFromGlobal();
        CHECK(!palette.visible());
        palette.toggleFromMainWindow();
        CHECK(!palette.visible() && !palette.prepareManagement());
        CHECK(paletteWindow->setProperty("secondaryDialogOpen", false));
        palette.toggleFromMainWindow();
        palette.togglePinned();
        mainWindow.hide();
        CHECK(palette.visible() && palette.pinned() && !mainWindow.isVisible());
        CHECK(palette.prepareManagement());
        CHECK(!palette.visible() && mainWindow.isVisible());
        CHECK(selectedId(app) == alpha);
        const auto qmlSelectedRunning = [&] {
            return paletteWindow->property("selectedRunning").toBool();
        };
        // A long-running tool makes the running transitions observable: the
        // Rust execution events only arrive through the event loop.
        CHECK(app.createCommand("Palette longrun", "", "batch",
            "ping -n 30 127.0.0.1"));
        const auto longrun = selectedId(app);
        SettingsController settings(&w.bridge, nullptr);
        CHECK(settings.saveCustomScriptConcurrency(1));
        // Audit #3: the reactive binding observes CommandPaletteController::
        // running (NOTIFY runningChanged) instead of a one-shot
        // runningFor(selectedToolId) snapshot.
        palette.selectTool(longrun);
        CHECK(!qmlSelectedRunning());
        CHECK(palette.runSelected({}));
        WAIT(qmlSelectedRunning());
        // Hide the window with an outstanding replacement, then run again.
        // The backend should offer a fresh replacement instead of blocking.
        auto *capacity = paletteWindow->findChild<QObject *>("paletteExecutionCapacityDialog");
        CHECK(capacity);
        palette.openFromBackground(beta);
        WAIT(paletteWindow->isActive());
        CHECK(palette.runSelected({}));
        WAIT(capacity->property("pending").toBool());
        palette.toggleFromGlobal();
        CHECK(!palette.visible() && !capacity->property("pending").toBool());
        WAIT(!capacity->property("visible").toBool());
        palette.openFromBackground(beta);
        CHECK(palette.runSelected({}));
        WAIT(capacity->property("pending").toBool());
        palette.closePalette(false);
        CHECK(!capacity->property("pending").toBool());
        WAIT(!capacity->property("visible").toBool());

        // An edit during a capacity prompt must leave the victim and its status intact.
        palette.openFromBackground(beta);
        CHECK(palette.runSelected({}));
        WAIT(capacity->property("opened").toBool());
        CHECK(app.saveTool(beta, "Palette beta", "", "batch", "echo changed"));
        app.selectTool(longrun);
        const auto originalStatus = app.statusFor(longrun);
        QString replacementError;
        const auto connection = QObject::connect(&palette, &CommandPaletteController::toastRequested,
            &palette, [&](const QString &message, bool error) { if (error) replacementError = message; });
        auto *replace = capacity->findChild<QObject *>("confirmReplacementButton");
        CHECK(replace && QMetaObject::invokeMethod(replace, "clicked"));
        QObject::disconnect(connection);
        CHECK(replacementError.contains(QStringLiteral("重新确认")));
        CHECK(app.statusFor(beta) == replacementError && app.statusFor(longrun) == originalStatus);
        WAIT(!capacity->property("visible").toBool());
        CHECK(app.runningFor(longrun) && !app.runningFor(beta));
        palette.closePalette(false);
        palette.selectTool(longrun);
        palette.stopExecution();
        WAIT(!qmlSelectedRunning());

        // Audit #6 & #9: the real ScriptCollectionView visibleCount tracks
        // ToolListModel::count (NOTIFY countChanged) — pinyin-initial search
        // narrows it to the Chinese tool, a dead query empties the list and
        // clears the QML selection exactly like the controller.
        auto *collectionView = paletteWindow->findChild<QObject *>(QStringLiteral("sharedScriptList"));
        CHECK(collectionView);
        WAIT(collectionView->property("visibleCount").toInt() == 4);
        palette.setToolSearchQuery(QStringLiteral("csjb"));
        WAIT(collectionView->property("visibleCount").toInt() == 1);
        CHECK(collectionView->property("visibleCount").toInt() == 1);
        palette.setToolSearchQuery(QStringLiteral("no_match_zzz"));
        WAIT(collectionView->property("visibleCount").toInt() == 0);
        CHECK(paletteWindow->property("selectedToolId").toString().isEmpty());
        palette.setToolSearchQuery(QString());
        WAIT(collectionView->property("visibleCount").toInt() == 4);

        // Exercise Qt's actual key events and the controller's separate
        // selection and data notifications for a same-ID command edit.
        QJsonObject confirmedTool;
        for (const auto &entry : w.call("list_tools").toArray()) {
            if (entry.toObject()["id"].toString() == beta) confirmedTool = entry.toObject();
        }
        CHECK(!confirmedTool.isEmpty());
        auto presentation = confirmedTool["presentation"].toObject();
        presentation["confirm_before_run"] = true;
        confirmedTool["presentation"] = presentation;
        w.call("update_custom_tool", {{"tool", confirmedTool}});
        app.reloadTools();
        palette.openFromBackground(beta);
        auto *search = paletteWindow->findChild<QObject *>("scriptListSearch");
        auto *confirmation = paletteWindow->findChild<QObject *>("paletteConfirmRunDialog");
        CHECK(search && confirmation);
        WAIT(search->property("activeFocus").toBool());
        QKeyEvent repeat(QEvent::KeyPress, Qt::Key_Return, Qt::NoModifier, QStringLiteral("\r"), true);
        QCoreApplication::sendEvent(paletteWindow.get(), &repeat);
        CHECK(!confirmation->property("visible").toBool());
        QKeyEvent enter(QEvent::KeyPress, Qt::Key_Return, Qt::NoModifier, QStringLiteral("\r"));
        QCoreApplication::sendEvent(paletteWindow.get(), &enter);
        WAIT(confirmation->property("opened").toBool());
        const auto revision = app.toolData(beta).value("revision").toUInt();
        CHECK(revision && confirmation->property("targetRevision").toUInt() == revision);
        palette.setToolSearchQuery(QStringLiteral("beta"));
        CHECK(confirmation->property("opened").toBool() && !confirmation->property("closing").toBool());
        CHECK(app.saveTool(beta, "Palette beta", "", "batch", "echo updated"));
        WAIT(!confirmation->property("visible").toBool());
        CHECK(palette.selectedToolId() == beta && !palette.running());
        CHECK(!palette.runTool(beta, {}, revision));
        CHECK(!palette.running());
        auto *run = paletteWindow->findChild<QObject *>("paletteRunScriptButton");
        auto *proceed = confirmation->findChild<QObject *>("confirmRunContinueButton");
        CHECK(run && proceed && QMetaObject::invokeMethod(run, "clicked"));
        WAIT(confirmation->property("opened").toBool());
        CHECK(confirmation->property("targetRevision").toUInt() > revision);
        CHECK(QMetaObject::invokeMethod(proceed, "clicked"));
        WAIT(!palette.running() && palette.consoleText().contains("updated"));
        palette.closePalette(false);
    }
    palette.shutdown();
    CHECK(!palette.visible());
}
void floatingLauncher() {
    Workspace w;
    PluginController plugins(&w.bridge);
    SettingsController settings(&w.bridge, &plugins);
    AndroidController android(&w.bridge);
    android.stopAutoRefresh();
    ScrcpyDisplayController displays(&w.bridge, &android);
    AppController app(&w.bridge, &android, &displays);
    QWindow main, notch, panel;
    FloatingLauncherController launcher(&w.bridge, &app, &settings);
    launcher.setMainWindow(&main);
    launcher.attachWindows(&notch, &panel, 44, 108, 360, 480);

    // The floating edge icon is visible in BOTH modes whenever the launcher
    // is enabled and the main window is hidden/inactive — the pre-refactor
    // rule that must survive desktop notification states like QUNS_BUSY.
    CHECK(settings.saveFloatingLauncherStyle(QStringLiteral("panel")));
    launcher.reconcile();
    CHECK(launcher.visible());
    CHECK(!launcher.isMainWindowActive());
    CHECK(settings.saveFloatingLauncherStyle(QStringLiteral("card")));
    launcher.reconcile();
    CHECK(launcher.visible());

    int searchFocusRequests = 0;
    QObject::connect(&launcher, &FloatingLauncherController::searchFocusRequested,
        &launcher, [&] { ++searchFocusRequests; });

    // Global hotkey in panel mode is a no-op: the palette handles it instead.
    CHECK(settings.saveFloatingLauncherStyle(QStringLiteral("panel")));
    launcher.toggleFromGlobal();
    CHECK(searchFocusRequests == 0);
    CHECK(!launcher.expanded());
    CHECK(launcher.visible());

    // Card mode: the hotkey expands the drawer and focuses its search input.
    // The main window is shown to approximate pressing the hotkey while the
    // main window is the active window (e.g. right after first launch).
    CHECK(settings.saveFloatingLauncherStyle(QStringLiteral("card")));
    main.show();
    launcher.toggleFromGlobal();
    CHECK(launcher.visible());
    CHECK(launcher.expanded());
    CHECK(searchFocusRequests == 1);
    // Reconcile must not collapse or hide the freshly raised drawer while
    // m_hotkeyActivating shields the SetForegroundWindow focus transfer —
    // even when the main window is currently active.
    launcher.reconcile();
    CHECK(launcher.visible());
    CHECK(launcher.expanded());
    // The next hotkey press collapses it while the icon stays visible.
    launcher.toggleFromGlobal();
    CHECK(!launcher.expanded());
    CHECK(launcher.visible());
    CHECK(searchFocusRequests == 1);

    // A disabled launcher never responds to the global hotkey.
    CHECK(settings.saveFloatingLauncherEnabled(false));
    CHECK(!launcher.visible());
    launcher.toggleFromGlobal();
    CHECK(!launcher.expanded());
    CHECK(searchFocusRequests == 1);
    launcher.shutdown();
    CHECK(!launcher.visible());
}
void videoBridgeShutdown() {
    Workspace w;
    QSemaphore ready;
    bool stopped = false;
    std::jthread reader([&] { stopped = RustBridgeTestAccess::observeVideoShutdown(w.bridge, ready); });
    CHECK(ready.tryAcquire(1, 2000));
    w.bridge.shutdown();
    reader.join();
    CHECK(stopped);
    CHECK(!w.bridge.isReady());
}

void cancellationHandoff() {
    Workspace w;
    auto &rpc = RustBridgeTestAccess::rpc(w.bridge);
    {
        // Cancel between the initial check and the handle becoming available.
        QSemaphore ready, resume;
        std::jthread holder([&] { RustBridgeTestAccess::holdHandle(w.bridge, ready, resume); });
        const auto unblock = qScopeGuard([&] { resume.release(); });
        CHECK(ready.tryAcquire(1, 2000));
        auto cancelled = std::make_shared<std::atomic_bool>(false);
        std::optional<QString> error;
        QObject context;
        w.bridge.requestFilmstripAsync({0.0}, 80, &context,
            [&](bool ok, const QVector<RustFilmstripFrame> &frames, const QString &message) {
                error = ok || !frames.isEmpty() ? QStringLiteral("unexpected result") : message;
            }, cancelled);
        CHECK(!RustBridgeTestAccess::media(w.bridge).waitForDone(100));
        cancelled->store(true, std::memory_order_release);
        resume.release();
        WAIT(error.has_value());
        CHECK(*error == "Cancelled");
    }
    const QByteArray archive = QByteArray::fromHex("504b0506000000000000000000000000000000000000");
    const auto source = w.directory.filePath("source.zip");
    writeFile(source, archive);
    const auto url = QUrl::fromLocalFile(source).toString(QUrl::FullyEncoded);
    const QJsonObject release{{"version", "99.0.0"}, {"name", "handoff.zip"}, {"url", url},
        {"size", archive.size()}, {"sha256", QString::fromLatin1(
            QCryptographicHash::hash(archive, QCryptographicHash::Sha256).toHex())}};
    const QJsonObject download{{"release", release}};
    const auto checkHandoff = [&](const QString &start, const QJsonObject &args,
                                  const QString &stop, const QJsonObject &target, bool sync) {
        // Hold the handle between the worker's initial cancellation check and
        // FFI entry, including for longer than the former 10 x 5 ms retry loop.
        QSemaphore ready, resume;
        std::jthread holder([&] { RustBridgeTestAccess::holdHandle(w.bridge, ready, resume); });
        const auto unblock = qScopeGuard([&] { resume.release(); });
        CHECK(ready.tryAcquire(1, 2000));
        std::optional<RustResult> result, ack;
        QObject context;
        w.bridge.invokeAsync(start, args, &context, [&](const RustResult &r) { result = r; });
        CHECK(!rpc.waitForDone(100));
        if (sync)
            ack = w.bridge.invoke(stop, target);
        else
            w.bridge.invokeAsync(stop, target, &context, [&](const RustResult &r) { ack = r; });
        CHECK(waitFor([&] { return ack.has_value(); }, 2000));
        CHECK(ack->ok && ack->boolValue());
        CHECK(!rpc.waitForDone(100));
        resume.release();
        WAIT(result.has_value());
        CHECK_INFO(!result->ok && result->errorMessage.contains(QStringLiteral("取消")),
                   start + " " + result->errorMessage);
        CHECK(w.call(stop, target) == false);
    };
    checkHandoff("update_download", download, "update_cancel_download", {}, false);
    CHECK(w.call("update_get_pending").isNull());
    CHECK(!QFile::exists(w.directory.filePath("updates/handoff.zip")));
    // Keep even the failure paths offline, with no valid package to install.
    const QJsonObject package{{"version", "1.0"}, {"url", url}, {"digest", QString(64, '0')}};
    checkHandoff("install_plugin", {{"kind", "ffmpeg"}, {"package", package}, {"archive", source}},
                 "plugin_cancel_install", {{"kind", "ffmpeg"}}, false);
    checkHandoff("python_install_dependencies", {{"packages", QJsonArray{}}},
                 "python_cancel_install", {}, true);

    {
        // Exercise both directions without downloading a package. Hold the
        // worker at FFI entry and feed the same events Rust emits while busy.
        PluginController plugins(&w.bridge);
        DeveloperConsoleController terminal(&w.bridge);
        const auto pluginStatus = [&] {
            return row(plugins.plugins(), "id", "powershell").value("status").toString();
        };
        const auto progress = [&](const QString &status, bool busy = true) {
            w.bridge.appEventReceived("plugin_state_changed", QJsonObject{
                {"plugin", "powershell"}, {"status", status}, {"busy", busy}});
        };
        for (const auto fromSettings : {true, false}) {
            QSemaphore ready, resume;
            std::jthread holder([&] { RustBridgeTestAccess::holdHandle(w.bridge, ready, resume); });
            const auto unblock = qScopeGuard([&] { resume.release(); });
            CHECK(ready.tryAcquire(1, 2000));
            std::optional<RustResult> result;
            QObject context;
            w.bridge.invokeAsync("install_plugin", {{"kind", "powershell"}, {"package", false}},
                &context, [&](const RustResult &r) { result = r; });
            CHECK(waitFor([&] { return RustBridgeTestAccess::workerClaimed(w.bridge, "install_plugin:powershell"); }, 2000));
            progress("discovering");
            CHECK(terminal.pluginInstalling() && pluginStatus() == QStringLiteral("正在查找发行包…"));
            if (fromSettings) plugins.cancel("powershell");
            else CHECK(terminal.cancelPowerShellPluginInstall());
            CHECK(pluginStatus() == QStringLiteral("正在取消…"));
            CHECK(terminal.pluginInstallStatus() == pluginStatus());
            progress("downloading:75");
            CHECK(pluginStatus() == QStringLiteral("正在取消…"));
            CHECK(terminal.pluginInstallStatus() == pluginStatus());
            resume.release();
            WAIT(result.has_value());
            CHECK(!result->ok);
            progress("cancelled", false);
            CHECK(!terminal.pluginInstalling() && !plugins.mutating());
            QCoreApplication::processEvents();
        }
    }

    // A direct status listener can synchronously cancel even an offline
    // download that would otherwise finish immediately.
    UpdateController updater(&w.bridge);
    bool attempted = false, accepted = false;
    const auto listener = QObject::connect(&updater, &UpdateController::stateChanged, &updater, [&] {
        if (attempted || updater.state() != "downloading") return;
        attempted = true;
        accepted = updater.cancelDownload();
    }, Qt::DirectConnection);
    CHECK(updater.downloadUpdate(release));
    QObject::disconnect(listener);
    CHECK(attempted && accepted);
    WAIT(updater.state() != "downloading");
    CHECK(updater.state() == "available" && updater.downloadPath().isEmpty());
    CHECK(w.call("update_get_pending").isNull());
    CHECK(!QFile::exists(w.directory.filePath("updates/handoff.zip")));

    // A cancel submitted while the control pool is full must not find B by
    // name when that pool drains. Hold each request in the ordinary queue.
    auto &control = RustBridgeTestAccess::control(w.bridge);
    rpc.setMaxThreadCount(1);
    control.setMaxThreadCount(1);
    QSemaphore held, resumeControl, resumeRpc;
    const auto releaseWorkers = qScopeGuard([&] {
        resumeControl.release();
        resumeRpc.release(2);
        w.bridge.shutdown();
    });
    const auto blockRpc = [&] { held.release(); resumeRpc.acquire(); };
    // The controller must become usable again while every ordinary worker
    // is still blocked, including for a second attempt with the same key.
    rpc.start(blockRpc);
    CHECK(held.tryAcquire(1, 5000));
    std::optional<RustResult> invalidInstall;
    QObject invalidContext;
    w.bridge.invokeAsync("install_plugin", {}, &invalidContext, [&](const RustResult &r) { invalidInstall = r; });
    for (const auto &kind : QJsonArray{QJsonValue::Null, 42, "", "unknown"}) {
        CHECK(w.bridge.invoke("install_plugin", {{"kind", kind}}).errorCode == "invalid");
        CHECK(w.bridge.invoke("plugin_cancel_install", {{"kind", kind}}).errorCode == "invalid");
    }
    CHECK(w.bridge.invoke("plugin_cancel_install").errorCode == "invalid");
    // The first Python job is still queued, so Rust has not announced a busy
    // plugin yet. The other view must neither start nor cancel the wrong job.
    const QJsonObject pythonTarget{{"kind", "python"}};
    const QJsonObject pythonRuntime{{"kind", "python"}, {"package", false}};
    const QJsonObject pythonDependencies{{"packages", false}};
    for (const bool runtimeFirst : {true, false}) {
        std::optional<RustResult> first, second;
        QObject context;
        w.bridge.invokeAsync(runtimeFirst ? "install_plugin" : "python_install_dependencies",
            runtimeFirst ? pythonRuntime : pythonDependencies, &context,
            [&](const RustResult &r) { first = r; });
        w.bridge.invokeAsync(runtimeFirst ? "python_install_dependencies" : "install_plugin",
            runtimeFirst ? pythonDependencies : pythonRuntime, &context,
            [&](const RustResult &r) { second = r; });
        CHECK(waitFor([&] { return second.has_value(); }, 2000));
        CHECK(!second->ok && second->errorCode == "busy" && !first.has_value());
        CHECK(w.call(runtimeFirst ? "python_cancel_install" : "plugin_cancel_install",
                     runtimeFirst ? QJsonObject{} : pythonTarget) == false);
        CHECK(w.call(runtimeFirst ? "plugin_cancel_install" : "python_cancel_install",
                     runtimeFirst ? pythonTarget : QJsonObject{}) == true);
        CHECK(waitFor([&] { return first.has_value(); }, 2000));
        CHECK(!first->ok && first->errorCode == "cancelled");
    }
    for (int attempt = 0; attempt < 2; ++attempt) {
        CHECK(updater.downloadUpdate());
        CHECK(w.bridge.invoke("update_download", download).errorCode == "busy");
        CHECK(updater.cancelDownload());
        CHECK(!updater.cancelDownload()); // The key is gone, but the UI reply is still queued.
        CHECK(waitFor([&] { return updater.state() == "available"; }, 2000));
        CHECK(updater.canChangeUpdateChannel());
    }
    resumeRpc.release();
    CHECK(rpc.waitForDone(5000));
    WAIT(invalidInstall.has_value());
    CHECK(invalidInstall->errorCode == "invalid");
    CHECK(w.call("update_get_pending").isNull());
    updater.shutdown();

    const auto checkSuccessor = [&](const QString &start, const QJsonObject &args,
                                    const QString &stop, const QJsonObject &target) {
        control.start([&] { held.release(); resumeControl.acquire(); });
        rpc.start(blockRpc);
        CHECK(held.tryAcquire(2, 5000));
        std::optional<RustResult> a, b, cancelA;
        QObject context;
        int completions = 0;
        w.bridge.invokeAsync(start, args, &context, [&](const RustResult &r) { a = r; ++completions; });
        // A duplicate must not replace A's token before the cancellation.
        CHECK(w.bridge.invoke(start, args).errorCode == "busy");
        w.bridge.invokeAsync(stop, target, &context, [&](const RustResult &r) { cancelA = r; });
        CHECK(waitFor([&] { return a.has_value(); }, 2000));
        CHECK(w.call(stop, target) == false);
        w.bridge.invokeAsync(start, args, &context, [&](const RustResult &r) { b = r; });
        resumeControl.release();
        CHECK(control.waitForDone(5000));
        WAIT(cancelA.has_value());
        CHECK(cancelA->ok && cancelA->boolValue());
        resumeRpc.release();
        WAIT(b.has_value());
        CHECK(completions == 1);
        CHECK(!a->ok && a->errorCode == "cancelled");
        return *b;
    };
    const auto b = checkSuccessor("update_download", download, "update_cancel_download", {});
    CHECK_INFO(b.ok, b.errorMessage);
    CHECK(readFile(b.stringValue()) == archive);
    // Invalid payloads prove B reached Rust validation without starting an installer.
    CHECK(checkSuccessor("install_plugin", {{"kind", "ffmpeg"}, {"package", false}},
                         "plugin_cancel_install", {{"kind", "ffmpeg"}}).errorCode == "invalid");
    CHECK(checkSuccessor("python_install_dependencies", {{"packages", false}},
                         "python_cancel_install", {}).errorCode == "invalid");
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
    // Only "panel" and "card" remain visible styles; "off" disables the launcher.
    CHECK(settings.saveFloatingLauncherStyle(QStringLiteral("card")));
    CHECK(settings.floatingLauncherStyle() == QStringLiteral("card"));
    CHECK(launcher.style() == QStringLiteral("card"));
    CHECK(settings.saveFloatingLauncherStyle(QStringLiteral("panel")));
    CHECK(settings.floatingLauncherStyle() == QStringLiteral("panel"));
    CHECK(launcher.style() == QStringLiteral("panel"));
    CHECK(settings.saveFloatingLauncherStyle(QStringLiteral("default"))); // legacy alias
    CHECK(settings.floatingLauncherStyle() == QStringLiteral("card"));
    CHECK(launcher.style() == QStringLiteral("card"));
    CHECK(!settings.saveFloatingLauncherStyle(QStringLiteral("decade")));
    CHECK(!settings.saveFloatingLauncherStyle(QStringLiteral("zio")));
    CHECK(!settings.saveFloatingLauncherStyle(QStringLiteral("bogus")));
    CHECK(settings.saveFloatingLauncherStyle(QStringLiteral("off")));
    CHECK(!settings.floatingLauncherEnabled());
    CHECK(settings.saveFloatingLauncherStyle(QStringLiteral("panel")));
    CHECK(settings.floatingLauncherEnabled());
    launcher.reconcile();
    CHECK(launcher.visible());

    int paletteRequests = 0, recalls = 0, mainWindowRequests = 0;
    QObject::connect(&launcher, &FloatingLauncherController::paletteRequested, &launcher,
        [&] { ++paletteRequests; });
    QObject::connect(&launcher, &FloatingLauncherController::recallAllCardsRequested, &launcher,
        [&] { ++recalls; });
    QObject::connect(&launcher, &FloatingLauncherController::showMainWindowRequested, &launcher,
        [&] { ++mainWindowRequests; });
    // Panel mode: the notch only toggles the command palette.
    launcher.toggleExpanded();
    CHECK(paletteRequests == 1);
    CHECK(!launcher.expanded());
    launcher.openPalette();
    CHECK(paletteRequests == 2);
    launcher.showMainWindow();
    CHECK(mainWindowRequests == 1);
    CHECK(launcher.runningScriptCount() == 0);
    launcher.hideFloatingLauncher();
    CHECK(!settings.floatingLauncherEnabled());
    CHECK(!launcher.visible());

    // Card mode keeps the classic drawer and card tracking.
    CHECK(settings.saveFloatingLauncherStyle(QStringLiteral("card")));
    CHECK(launcher.style() == QStringLiteral("card"));
    launcher.reconcile();
    CHECK(launcher.visible());
    const bool pinned = launcher.pinned();
    launcher.togglePinned();
    CHECK(launcher.pinned() != pinned);
    launcher.toggleExpanded();
    CHECK(launcher.expanded());
    launcher.collapse();
    CHECK(!launcher.expanded());
    launcher.setCardOpen(id, true);
    CHECK(launcher.isCardOpen(id));
    launcher.setCardOpen(id, false);
    CHECK(!launcher.isCardOpen(id));
    launcher.recallAllCards();
    CHECK(recalls == 1);
    // Leaving card mode recalls every open script card.
    launcher.setCardOpen(id, true);
    CHECK(launcher.isCardOpen(id));
    CHECK(settings.saveFloatingLauncherStyle(QStringLiteral("panel")));
    CHECK(launcher.style() == QStringLiteral("panel"));
    CHECK(recalls == 2);
    CHECK(!launcher.expanded());
    // Disabling the launcher while cards are open also recalls them.
    CHECK(settings.saveFloatingLauncherStyle(QStringLiteral("card")));
    CHECK(launcher.style() == QStringLiteral("card"));
    launcher.setCardOpen(id, true);
    CHECK(launcher.isCardOpen(id));
    CHECK(settings.saveFloatingLauncherEnabled(false));
    CHECK(!settings.floatingLauncherEnabled());
    CHECK(recalls == 3);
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
    // A local file may finish before the cancel request reaches the bridge.
    CHECK(updater.downloadUpdate(release));
    const bool cancelAccepted = updater.cancelDownload();
    WAIT(updater.state() == "available" || updater.state() == "downloaded");
    CHECK(cancelAccepted || updater.state() == "downloaded");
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

    // Queued cancel race: cancel must stop a cancellable RPC that is still
    // waiting in a saturated RPC pool before it ever enters Rust.
    {
        Workspace slow;
        const auto startsDir = slow.directory.filePath("probe-starts");
#ifdef Q_OS_WIN
        const auto scriptPath = slow.directory.filePath("slow-adb.cmd");
        const auto startsNative = QDir::toNativeSeparators(startsDir);
        writeFile(scriptPath, QStringLiteral(
            "@echo off\r\n"
            "if not exist \"%1\" mkdir \"%1\" 2>nul\r\n"
            ":mark\r\n"
            "mkdir \"%1\\%random%_%time:~9,2%\" 2>nul\r\n"
            "if errorlevel 1 goto mark\r\n"
            "ping -n 2 127.0.0.1 >nul\r\n"
            "echo Android Debug Bridge version 1.0.41\r\n").arg(startsNative).toUtf8());
#else
        const auto scriptPath = slow.directory.filePath("slow-adb");
        writeFile(scriptPath, QStringLiteral(
            "#!/bin/sh\n"
            "mkdir -p '%1' 2>/dev/null\n"
            "mkdir \"%1/$$\"\n"
            "sleep 1\n"
            "printf 'Android Debug Bridge version 1.0.41\\n'\n").arg(startsDir).toUtf8());
        QFile scriptFile(scriptPath);
        CHECK(scriptFile.setPermissions(
            QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner));
#endif
        auto slowConfig = slow.call("get_config").toObject();
        auto slowAndroid = slowConfig["android"].toObject();
        slowAndroid["provider"] = "custom";
        slowAndroid["custom_executable"] = scriptPath;
        slowConfig["android"] = slowAndroid;
        slow.call("save_config", {{"config", slowConfig}});

        UpdateController racing(&slow.bridge);
        const QByteArray archive = QByteArray::fromHex("504b0506000000000000000000000000000000000000");
        const auto source = slow.directory.filePath("source.zip");
        writeFile(source, archive);
        QJsonObject release{{"version", "99.0.0"}, {"name", "parity.zip"},
            {"url", QUrl::fromLocalFile(source).toString(QUrl::FullyEncoded)},
            {"size", archive.size()},
            {"sha256", QString::fromLatin1(
                QCryptographicHash::hash(archive, QCryptographicHash::Sha256).toHex())}};

        QObject probeContext;
        int probesDone = 0;
        for (int i = 0; i < 8; ++i) {
            slow.bridge.invokeAsync(QStringLiteral("probe_runtime"),
                {{QStringLiteral("kind"), QStringLiteral("adb")}}, &probeContext,
                [&](const RustResult &r) {
                    CHECK(r.ok);
                    ++probesDone;
                });
        }
        // Each probe creates a unique marker before sleeping, so once all eight
        // exist every RPC worker is inside its slow probe.
        const auto probeMarkers = [&] {
            return QDir(startsDir).entryList(QDir::Dirs | QDir::NoDotAndDotDot).size();
        };
        CHECK(waitFor([&] { return probeMarkers() >= 8; }, 5000));
        CHECK(racing.downloadUpdate(release));
        CHECK(racing.cancelDownload());
        WAIT(racing.state() == QStringLiteral("available"));
        CHECK(racing.state() == QStringLiteral("available"));
        CHECK(racing.downloadPath().isEmpty());
        CHECK(QDir(slow.directory.filePath("updates"))
            .entryList(QDir::Files | QDir::Hidden | QDir::System).isEmpty());
        CHECK(slow.call("update_get_pending").isNull());
        WAIT(probesDone == 8);
        racing.shutdown();
        slow.bridge.shutdown();
    }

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
    fastcmd_register_terminal_type();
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
        {"terminalProbeRendering", terminalProbeRendering},
        {"terminalInterrupt", terminalInterrupt},
        {"terminalPersistence", terminalPersistence},
        {"scripts", scripts}, {"rememberedParameters", rememberedParameters}, {"settingsAndPlugins", settingsAndPlugins},
        {"consoleDeltaParity", consoleDeltaParity}, {"toolCatalogSharedState", toolCatalogSharedState},
        {"pythonDoctor", pythonDoctor},
        {"videoMissingPlugin", videoMissingPlugin}, {"video", video}, {"videoYcgco", videoYcgco},
        {"globalHotkeys", globalHotkeys}, {"commandPalette", commandPalette},
        {"floatingLauncher", floatingLauncher},
        {"videoBridgeShutdown", videoBridgeShutdown}, {"cancellationHandoff", cancellationHandoff},
        {"presetsLauncherUpdate", presetsLauncherUpdate}}) {
        if (argc > 1 && QString::fromLocal8Bit(argv[1]) != QString::fromLatin1(name)) continue;
        ran = true;
        try { test(); std::fprintf(stderr, "PASS %s\n", name); }
        catch (const std::exception &error) { std::fprintf(stderr, "FAIL %s: %s\n", name, error.what()); ++failures; }
    }
    return failures || !ran ? 1 : 0;
}


