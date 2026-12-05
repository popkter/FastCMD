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

#include <QApplication>
#include <QCryptographicHash>
#include <QDirIterator>
#include <QElapsedTimer>
#include <QFile>
#include <QProcess>
#include <QQuickImageProvider>
#include <QScreen>
#include <QStandardPaths>
#include <QTemporaryDir>
#include <QThread>
#include <QUrl>
#include <QWindow>
#include <cmath>
#include <cstdio>
#include <stdexcept>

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
struct Workspace {
    QTemporaryDir directory;
    RustBridge bridge;
    Workspace() {
        CHECK(directory.isValid());
        QString error;
        CHECK_INFO(bridge.initialize(QStringLiteral(POPTOOLS_TEST_RESOURCES), directory.path(), &error), error);
        // Never stop or query a user's real ADB server/device, even if adb is on PATH.
        auto config = call("get_config").toObject();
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
void terminal() {
    Workspace w;
    DeveloperConsoleController console(&w.bridge, w.directory.path());
    CHECK(console.requestTerminalAccess());
    CHECK(!console.cancelPowerShellPluginInstall()); // Idle cancellation is a no-op.
    console.ensureStarted();
    WAIT(console.running());
    const auto first = console.activeTerminalTabId();
    CHECK(!first.isEmpty());
    CHECK(console.createTerminalTab());
    const auto second = console.activeTerminalTabId();
    CHECK(first != second);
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
    session->clearConsole();
    WAIT(session->consoleText().isEmpty());
    app.selectTool(id);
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
void settingsAndPlugins() {
    Workspace w;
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
    SettingsController reloaded(&w.bridge, &plugins);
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
    for (const auto &kind : {"powershell", "python", "ffmpeg", "ffprobe"})
        CHECK(!w.call("probe_runtime", {{"kind", kind}}).toString().isEmpty());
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
    const QString missing = "poptools_parity_nonexistent_7462";
    CHECK(plugins.pythonDoctorCheck("", "import os\nimport json\nimport " + missing));
    WAIT(!report.isEmpty());
    CHECK_INFO(report.value("error").toString().isEmpty(), report.value("error").toString());
    CHECK(report.value("missing").toStringList() == QStringList{missing});
    plugins.shutdown();
}
void video() {
    Workspace w;
    const QString input = w.directory.filePath("parity.mp4");
    QProcess ffmpeg;
    const auto ffmpegPath = QStandardPaths::findExecutable("ffmpeg");
    CHECK(!ffmpegPath.isEmpty());
    ffmpeg.start(ffmpegPath,
        {"-v", "error", "-f", "lavfi", "-i", "testsrc2=size=642x360:rate=30000/1001",
         "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=44100", "-t", "3",
         "-map", "0:v:0", "-map", "1:a:0", "-c:v", "libx264", "-pix_fmt", "yuv420p",
         "-c:a", "aac", "-y", input});
    CHECK_INFO(ffmpeg.waitForStarted(), ffmpeg.errorString());
    CHECK(ffmpeg.waitForFinished(30000));
    CHECK_INFO(ffmpeg.exitCode() == 0, QString::fromUtf8(ffmpeg.readAllStandardError()));
    VideoPreviewController controller(&w.bridge);
    std::unique_ptr<QQuickImageProvider> provider(controller.createImageProvider());
    controller.addFiles({input});
    WAIT(controller.loaded() && !controller.busy());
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
    controller.shutdown();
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
    const QByteArray archive = QByteArray::fromHex("504b0506000000000000000000000000000000000000");
    const auto source = w.directory.filePath("source.zip");
    writeFile(source, archive);
    QJsonObject release{{"version", "99.0.0"}, {"name", "parity.zip"},
        {"url", QUrl::fromLocalFile(source).toString(QUrl::FullyEncoded)},
        {"size", archive.size()}, {"sha256", QString::fromLatin1(QCryptographicHash::hash(archive, QCryptographicHash::Sha256).toHex())}};
    auto incorrect = release;
    incorrect["sha256"] = QString(64, '0');
    CHECK(updater.downloadUpdate(incorrect));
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
    UpdateController restored(&w.bridge);
    CHECK(restored.state() == "downloaded" && restored.downloadProgress() == 100);
    CHECK(QFileInfo(restored.downloadPath()).canonicalFilePath() == QFileInfo(downloaded).canonicalFilePath());
    CHECK(restored.installLater());
    CHECK(w.call("update_cancel_download") == false);
    updater.shutdown();
    restored.shutdown();
}
} // namespace

int main(int argc, char **argv) {
    QApplication application(argc, argv);
    application.setQuitOnLastWindowClosed(false);
    int failures = 0;
    for (const auto &[name, test] : QList<QPair<const char *, void(*)()>>{
        {"terminal", terminal}, {"scripts", scripts}, {"settingsAndPlugins", settingsAndPlugins},
        {"video", video}, {"presetsLauncherUpdate", presetsLauncherUpdate}}) {
        try { test(); std::fprintf(stderr, "PASS %s\n", name); }
        catch (const std::exception &error) { std::fprintf(stderr, "FAIL %s: %s\n", name, error.what()); ++failures; }
    }
    return failures ? 1 : 0;
}


