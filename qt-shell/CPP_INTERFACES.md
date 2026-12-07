# Frozen C++ Header & Constructor Contracts (`qt-shell/src/`)

Every parallel Codex session MUST adhere strictly to these exact class names, header paths, constructor signatures, and cross-controller public methods so `src/main.cpp` links cleanly with zero mismatches.

## 1. `src/controllers/` (Owned by Codex Session 2)
- **`src/controllers/tool_list_model.h`** -> `class ToolListModel : public QAbstractListModel`
  - Constructor: `explicit ToolListModel(QObject *parent = nullptr);`
  - Public methods: `void setTools(const QVariantList &tools);`, `void setSelectedToolId(const QString &id);`, `void setRunningToolIds(const QSet<QString> &ids);`
- **`src/controllers/plugin_controller.h`** -> `class PluginController : public QObject`
  - Constructor: `explicit PluginController(RustBridge *bridge, QObject *parent = nullptr);`
- **`src/controllers/settings_controller.h`** -> `class SettingsController : public QObject`
  - Constructor: `explicit SettingsController(RustBridge *bridge, PluginController *pluginController, QObject *parent = nullptr);`
  - Public methods needed by `main.cpp` / `FloatingLauncherController`:
    - `bool darkTheme() const;`
    - `QString themeStyle() const;`
    - `bool floatingLauncherEnabled() const;`
    - `QString floatingLauncherStyle() const;`
    - `bool terminalEnabled() const;`
    - `void setStatus(const QString &status);`
  - Signals: `void darkThemeChanged();`, `void themeStyleChanged();`, `void floatingLauncherEnabledChanged();`, `void floatingLauncherStyleChanged();`, `void terminalEnabledChanged();`
- **`src/controllers/update_controller.h`** -> `class UpdateController : public QObject`
  - Constructor: `explicit UpdateController(RustBridge *bridge, QObject *parent = nullptr);`
  - Public method: `Q_INVOKABLE void shutdown();`
  - Read-only QML properties: `currentEdition`, `currentEditionLabel`, `releaseAssetName`, `releaseEditionLabel`; `releaseName` displays the release title and `releaseNotes` contains its Markdown notes.
  - Pending downloads are restored through `update_get_pending` with Rust SemVer, size and SHA-256 validation. Check replies own release metadata and retain a validated downloaded update when checking fails or returns the same version.
- **`src/controllers/app_controller.h`** -> `class AppController : public QObject`
  - Constructor: `explicit AppController(RustBridge *bridge, AndroidController *androidController, ScrcpyDisplayController *scrcpyDisplayController, QObject *parent = nullptr);`
  - Public methods needed by `main.cpp` / `SystemTrayController` / `FloatingLauncherController`:
    - `void setMainWindow(QWindow *window);` supplies the native parent for the Windows projection area.
    - `parameterValuesFor(toolId)`, `selectedParameterValues()`, `updateParameterValue(id, value, immediate=false)`, `resetParameterValue(id)`, `resetParameterValues()`: shared working values; text edits flush after 300 ms and before navigation, execution, definition changes and shutdown.
    - `toolParameterValuesChanged(toolId)`: live updates for the selected tool and every open session. `ToolSessionController` exposes `parameterValues()` and the same update/reset invokables scoped to its tool, with `parameterValuesChanged()`.
    - `Q_INVOKABLE void navigate(const QString &section);`
    - `Q_INVOKABLE void selectTool(const QString &toolId);`
    - `Q_INVOKABLE void reloadTools();`
    - `Q_INVOKABLE QVariantList presetMenuItems() const;` (list of `{id, title}`)
    - `Q_INVOKABLE QVariantList recentMenuItems() const;` (list of `{id, title}`)
    - `Q_INVOKABLE void setCardOpen(const QString &toolId, bool open);`
    - `ToolListModel *toolsModel() const;`
    - `Q_INVOKABLE QObject *createToolSession(const QString &toolId);` (for `RecentToolDialog` standalone card windows!)
  - Signals: `void toolsChanged();`, `void recentToolsChanged();`, `void selectedToolChanged();`

## 2. `src/controllers/` (Owned by Codex Session 3)
- **`src/controllers/developer_console_controller.h`** -> `class DeveloperConsoleController : public QObject`
  - Constructor: `explicit DeveloperConsoleController(RustBridge *bridge, const QString &initialWorkingDir = QString(), QObject *parent = nullptr);`
  - Public methods needed by `main.cpp`:
    - `Q_INVOKABLE void ensureStarted();`
    - `Q_INVOKABLE void openTerminalInDirectory(const QString &cwd);`
    - `Q_INVOKABLE void shutdown();`
- **`src/controllers/android_controller.h`** -> `class AndroidController : public QObject`
  - Constructor: `explicit AndroidController(RustBridge *bridge, QObject *parent = nullptr);`
  - Public methods: `Q_INVOKABLE void refreshDevices();`, `QString selectedSerial() const;`
- **`src/controllers/scrcpy_display_controller.h`** -> `class ScrcpyDisplayController : public QObject`
  - Constructor: `explicit ScrcpyDisplayController(RustBridge *bridge, AndroidController *androidController, QObject *parent = nullptr);`
  - Public methods: `Q_INVOKABLE void refreshDisplays();`, `int selectedDisplayId() const;`
- **`src/controllers/preset_controller.h`** -> `class PresetController : public QObject`
  - Constructor: `explicit PresetController(RustBridge *bridge, AndroidController *androidController, QObject *parent = nullptr);`
- **`src/controllers/video_preview_controller.h`** -> `class VideoPreviewController : public QObject`
  - Constructor: `explicit VideoPreviewController(RustBridge *bridge, PluginController *plugins, QObject *parent = nullptr);`
  - Public methods needed by `main.cpp`:
    - `QQuickImageProvider *createImageProvider() const;` (registered on `QQmlApplicationEngine` as `"video"`, returning a newly allocated `QQuickImageProvider*` sharing a thread-safe frame cache `std::shared_ptr` so Qt engine owns and deletes it safely!)
    - `Q_INVOKABLE void shutdown();`

## 3. `src/platform/` & `floating_launcher_controller` & `main.cpp` (Owned by Codex Session 4)
- **`src/platform/window_chrome.h`** -> `class WindowChromeController : public QObject`
  - Constructor: `explicit WindowChromeController(QWindow *window, QObject *parent = nullptr);`
  - Exposes `Q_INVOKABLE void captionCommand(int index);`, `signal systemMenuRequested(qreal x, qreal y);`, sets `window->setProperty("chromeController", QVariant::fromValue<QObject*>(this))`.
- **`src/platform/desktop_backdrop.h`** -> `class SystemBackdropController : public QObject`
  - Constructor: `explicit SystemBackdropController(QObject *parent = nullptr);`
  - Public methods: `static void prepareSystemBackdrops();`, `Q_INVOKABLE void shutdown();`
- **`src/platform/system_tray.h`** -> `class SystemTrayController : public QObject`
  - Constructor: `explicit SystemTrayController(QApplication *app, QObject *parent = nullptr);`
  - Public methods: `QIcon icon() const;`, `void setAppController(AppController *controller);`, `void setMainWindow(QWindow *window);`, `Q_INVOKABLE void quitApplication();`, `Q_INVOKABLE void notify_hidden();`
- **`src/platform/single_instance.h`** -> `class SingleInstanceLock : public QObject`
  - Constructor: `explicit SingleInstanceLock(const QString &lockPath, QObject *parent = nullptr);`
  - Methods: `bool tryAcquire();`, `bool startActivationServer();`, `bool activateRunningInstance(const QJsonObject &payload);`
  - Signal: `void activationReceived(const QJsonObject &payload);`
- **`src/controllers/floating_launcher_controller.h`** -> `class FloatingLauncherController : public QObject`
  - Constructor: `explicit FloatingLauncherController(RustBridge *bridge, AppController *appController, SettingsController *settingsController, QObject *parent = nullptr);`
  - Public methods: `void setMainWindow(QWindow *window);`, `Q_INVOKABLE void shutdown();`

## 4. QML Context Properties Registered in `src/main.cpp`
- `engine.addImageProvider(QStringLiteral("video"), videoPreviewController->createImageProvider());`
- `systemBackdropController`
- `videoPreviewController`
- `appController`
- `settingsController`
- `presetController`
- `developerConsoleController`
- `androidController`
- `trayController`
- `updateController`
- `floatingController`
- Register native terminal type via `extern "C" void fastcmd_register_terminal_type();` BEFORE `engine.load(...)`!
