#include "rust_bridge.h"
#include "controllers/android_controller.h"
#include "controllers/app_controller.h"
#include "controllers/command_palette_controller.h"
#include "controllers/developer_console_controller.h"
#include "controllers/floating_launcher_controller.h"
#include "controllers/plugin_controller.h"
#include "controllers/preset_controller.h"
#include "controllers/scrcpy_display_controller.h"
#include "controllers/script_editor_controller.h"
#include "controllers/settings_controller.h"
#include "controllers/update_controller.h"
#include "controllers/video_preview_controller.h"
#include "platform/desktop_backdrop.h"
#include "platform/global_hotkey.h"
#include "platform/single_instance.h"
#include "platform/system_tray.h"
#include "platform/ui_motion_preferences.h"
#include "platform/window_chrome.h"

#include <QApplication>
#include <QDir>
#include <QFileInfo>
#include <QFont>
#include <QFontDatabase>
#include <QMessageBox>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickImageProvider>
#include <QSessionManager>
#include <QStandardPaths>
#include <QUrl>
#include <QWindow>

#ifdef Q_OS_WIN
#include <windows.h>
#include <shobjidl.h>
#endif

extern "C" void fastcmd_register_terminal_type();

namespace {
struct BundlePaths {
    QString resources;
    QString mainQml;
};

BundlePaths findBundle() {
    QDir dir(QCoreApplication::applicationDirPath());
    do {
        const QString resources = dir.filePath(QStringLiteral("resources"));
        const QString qml = dir.filePath(QStringLiteral("qt-shell/qml/Main.qml"));
        if (QFileInfo(resources).isDir() && QFileInfo(qml).isFile())
            return {QDir::cleanPath(resources), QDir::cleanPath(qml)};
    } while (dir.cdUp());
    return {};
}

QString dataDirectory() {
    QString overridePath = qEnvironmentVariable("FASTCMD_DATA_DIR");
    if (overridePath.isEmpty()) overridePath = qEnvironmentVariable("POPTOOLS_DATA_DIR");
    if (!overridePath.isEmpty()) return QDir(overridePath).absolutePath();
#ifdef Q_OS_WIN
    const QString local = qEnvironmentVariable("LOCALAPPDATA");
    if (!local.isEmpty()) return QDir(local).filePath(QStringLiteral("FastCmd"));
#endif
    return QDir(QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation))
        .filePath(QStringLiteral("FastCmd"));
}

QString terminalDirectory(const QStringList &args) {
    if (!args.contains(QStringLiteral("--terminal"))) return {};
    const qsizetype index = args.indexOf(QStringLiteral("--cwd"));
    if (index >= 0 && index + 1 < args.size()) {
        const QFileInfo directory(args.at(index + 1));
        if (directory.isDir()) return directory.absoluteFilePath();
    }
    return QDir::homePath();
}
}

int main(int argc, char *argv[]) {
    qputenv("QT_QUICK_CONTROLS_STYLE", "Basic");
    SystemBackdropController::prepareSystemBackdrops();
#ifdef Q_OS_WIN
    SetCurrentProcessExplicitAppUserModelID(L"FastCmd.Desktop");
#endif
    QApplication app(argc, argv);
    QCoreApplication::setOrganizationName(QStringLiteral("FastCmd"));
    QCoreApplication::setApplicationName(QStringLiteral("FastCmd"));
    app.setFont(QFont(QStringLiteral("Microsoft YaHei UI"), 10));
    const QString terminalCwd = terminalDirectory(app.arguments());
    const QString data = dataDirectory();
    SingleInstanceLock instance(QDir(data).filePath(QStringLiteral("fastcmd.lock")));
    if (!instance.tryAcquire()) {
        QJsonObject payload{{QStringLiteral("action"), QStringLiteral("activate")}};
        if (!terminalCwd.isEmpty()) {
            payload.insert(QStringLiteral("action"), QStringLiteral("open_terminal"));
            payload.insert(QStringLiteral("cwd"), terminalCwd);
        }
        if (instance.activateRunningInstance(payload)) return 0;
        QMessageBox::warning(nullptr, app.applicationName(), QStringLiteral("无法激活已运行的实例。"));
        return 1;
    }
    QList<QJsonObject> pendingActivations;
    const auto bufferActivation = QObject::connect(&instance, &SingleInstanceLock::activationReceived,
        &app, [&pendingActivations](const QJsonObject &payload) {
            if (pendingActivations.size() >= 32) pendingActivations.removeFirst();
            pendingActivations.append(payload);
        });
    if (!instance.startActivationServer()) {
        QMessageBox::critical(nullptr, app.applicationName(), QStringLiteral("无法启动单实例激活服务。"));
        return 1;
    }
    const auto bundle = findBundle();
    if (bundle.mainQml.isEmpty()) {
        QMessageBox::critical(nullptr, app.applicationName(), QStringLiteral("找不到 resources 或 qt-shell/qml/Main.qml。"));
        return 1;
    }
    const QString iconFont = QDir(bundle.resources).filePath(QStringLiteral("fonts/MaterialIconsRound-Regular.otf"));
    if (QFileInfo::exists(iconFont)) QFontDatabase::addApplicationFont(iconFont);

    RustBridge bridge;
    QString error;
    if (!bridge.initialize(bundle.resources, data, &error)) {
        QMessageBox::critical(nullptr, app.applicationName(), error);
        return 1;
    }
    QCoreApplication::setApplicationVersion(bridge.invoke(QStringLiteral("get_app_info"))
        .object().value(QStringLiteral("version")).toString());
    fastcmd_register_terminal_type();

    PluginController pluginController(&bridge);
    SettingsController settingsController(&bridge, &pluginController);
    AndroidController androidController(&bridge);
    ScrcpyDisplayController scrcpyDisplayController(&bridge, &androidController);
    AppController appController(&bridge, &androidController, &scrcpyDisplayController);
    PresetController presetController(&bridge, &androidController);
    DeveloperConsoleController developerConsoleController(&bridge, terminalCwd);
    QObject::connect(&pluginController, &PluginController::completed, &developerConsoleController,
        [&developerConsoleController](const QString &plugin, bool, const QString &) {
            if (plugin == QStringLiteral("powershell") || plugin == QStringLiteral("python"))
                developerConsoleController.refreshPlugin();
        });
    UpdateController updateController(&bridge);
    VideoPreviewController videoPreviewController(&bridge, &pluginController);
    ScriptEditorController scriptEditorController;
    SystemTrayController trayController(&app);
    FloatingLauncherController floatingController(&bridge, &appController, &settingsController);
    GlobalHotkeyManager globalHotkeyManager;
    app.installNativeEventFilter(&globalHotkeyManager);
    settingsController.setGlobalHotkeyManager(&globalHotkeyManager);
    CommandPaletteController commandPaletteController(&bridge, &appController);
    SystemBackdropController systemBackdropController;
    UiMotionPreferences uiMotionPreferences;
    app.installNativeEventFilter(&uiMotionPreferences);
    app.setWindowIcon(trayController.icon());
    trayController.setAppController(&appController);
    QObject::connect(&app, &QApplication::commitDataRequest, &trayController,
        [&trayController](QSessionManager &) { trayController.quitApplication(); });

    // The engine owns the provider and QML windows; every context controller
    // remains alive throughout engine destruction.
    QQmlApplicationEngine engine;
    engine.addImageProvider(QStringLiteral("video"), videoPreviewController.createImageProvider());
    engine.addImageProvider(QStringLiteral("scrcpy"), appController.createScrcpyImageProvider());
    auto *context = engine.rootContext();
    context->setContextProperty(QStringLiteral("systemBackdropController"), &systemBackdropController);
    context->setContextProperty(QStringLiteral("uiMotionPreferences"), &uiMotionPreferences);
    context->setContextProperty(QStringLiteral("videoPreviewController"), &videoPreviewController);
    context->setContextProperty(QStringLiteral("scriptEditorController"), &scriptEditorController);
    context->setContextProperty(QStringLiteral("appController"), &appController);
    context->setContextProperty(QStringLiteral("settingsController"), &settingsController);
    context->setContextProperty(QStringLiteral("presetController"), &presetController);
    context->setContextProperty(QStringLiteral("developerConsoleController"), &developerConsoleController);
    context->setContextProperty(QStringLiteral("androidController"), &androidController);
    context->setContextProperty(QStringLiteral("trayController"), &trayController);
    context->setContextProperty(QStringLiteral("updateController"), &updateController);
    context->setContextProperty(QStringLiteral("floatingController"), &floatingController);
    context->setContextProperty(QStringLiteral("commandPaletteController"), &commandPaletteController);

    bool shuttingDown = false;
    const auto shutdown = [&] {
        if (shuttingDown) return;
        shuttingDown = true;
        trayController.quitApplication();
        globalHotkeyManager.shutdown();
        commandPaletteController.shutdown();
        floatingController.shutdown();
        videoPreviewController.shutdown();
        scriptEditorController.stopExternalEdit();
        developerConsoleController.shutdown();
        pluginController.shutdown();
        updateController.shutdown();
        systemBackdropController.shutdown();
        appController.flushPendingParameterValues();
        bridge.shutdown();
    };
    QObject::connect(&app, &QCoreApplication::aboutToQuit, &bridge, shutdown);
    engine.load(QUrl::fromLocalFile(bundle.mainQml));
    auto *window = engine.rootObjects().isEmpty() ? nullptr : qobject_cast<QWindow *>(engine.rootObjects().first());
    if (!window) {
        shutdown();
        return 1;
    }
    WindowChromeController chrome(window);
    appController.setMainWindow(window);
    window->setIcon(trayController.icon());
    chrome.setDarkTheme(settingsController.darkTheme());
    QObject::connect(&settingsController, &SettingsController::darkThemeChanged, &chrome,
        [&] { chrome.setDarkTheme(settingsController.darkTheme()); });
    QObject::connect(window, SIGNAL(chromeBackgroundColorChanged()), &chrome, SLOT(syncTitleBarTheme()));
    QObject::connect(window, SIGNAL(chromeForegroundColorChanged()), &chrome, SLOT(syncTitleBarTheme()));
    QObject::connect(window, SIGNAL(drawWindowBorderChanged()), &chrome, SLOT(syncTitleBarTheme()));
    QObject::connect(window, SIGNAL(glassBackgroundReadyChanged()), &chrome, SLOT(syncTitleBarTheme()));

    trayController.setMainWindow(window);
    floatingController.setMainWindow(window);
    commandPaletteController.setMainWindow(window);
    // Ctrl+Alt+K and the tray palette entry share one dispatcher that always
    // follows the configured floating launcher mode: with the card drawer
    // enabled they toggle the drawer (even while the main window is active,
    // e.g. right after first launch); every other combination falls through
    // to the palette.
    const auto toggleConfiguredFloatingLauncher = [&] {
        if (settingsController.floatingLauncherEnabled()
                && settingsController.floatingLauncherStyle() == QStringLiteral("card")) {
            floatingController.toggleFromGlobal();
        } else {
            commandPaletteController.toggleFromGlobal();
        }
    };
    QObject::connect(&globalHotkeyManager, &GlobalHotkeyManager::triggered,
        &commandPaletteController, toggleConfiguredFloatingLauncher);
    QObject::connect(&floatingController, &FloatingLauncherController::paletteRequested,
        &commandPaletteController, [&commandPaletteController] { commandPaletteController.openFromBackground(); });
    QObject::connect(&floatingController, &FloatingLauncherController::showMainWindowRequested,
        &trayController, &SystemTrayController::show_window);
    QObject::connect(&trayController, &SystemTrayController::commandPaletteRequested,
        &commandPaletteController, toggleConfiguredFloatingLauncher);
    const auto syncPaletteShortcutHint = [&] {
        trayController.setPaletteShortcutHint(settingsController.globalHotkeyEnabled()
            ? settingsController.globalHotkey() : QString());
    };
    QObject::connect(&settingsController, &SettingsController::globalHotkeyChanged,
        &trayController, syncPaletteShortcutHint);
    syncPaletteShortcutHint();
    const auto activate = [&](const QJsonObject &payload) {
        trayController.show_window();
        if (payload.value(QStringLiteral("action")).toString() != QStringLiteral("open_terminal")) return;
        const QString cwd = payload.value(QStringLiteral("cwd")).toString();
        if (!QFileInfo(cwd).isDir()) return;
        window->setProperty("settingsSelected", false);
        window->setProperty("developerSelected", true);
        developerConsoleController.openTerminalInDirectory(cwd);
        if (!developerConsoleController.pluginInstalled()) developerConsoleController.requestTerminalAccess();
    };
    QObject::disconnect(bufferActivation);
    QObject::connect(&instance, &SingleInstanceLock::activationReceived, window, activate);
    window->show();
    if (!terminalCwd.isEmpty()) {
        window->setProperty("developerSelected", true);
        if (developerConsoleController.pluginInstalled()) developerConsoleController.ensureStarted();
        else developerConsoleController.requestTerminalAccess();
    }
    for (const auto &payload : pendingActivations) activate(payload);
    pendingActivations.clear();
    const int result = app.exec();
    shutdown();
    return result;
}


