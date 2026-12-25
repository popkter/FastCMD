#pragma once
#include "tool_list_model.h"
#include "scrcpy_display_controller.h"
#include <QHash>
#include <QJsonObject>
#include <QPointer>
#include <QRectF>
#include <QSet>
#include <QSize>
#include <QStringList>
#include <QVector>
#include <deque>
#include <memory>
#include <optional>

class RustBridge;
struct RustResult;
struct RustConsoleLine;
class AndroidController;
class ScrcpyWindowHost;
class QQuickImageProvider;
class QWindow;
class QTimer;
struct ScrcpyFrameStore;

class AppController : public QObject {
    Q_OBJECT
    Q_PROPERTY(ToolListModel* toolsModel READ toolsModel CONSTANT)
    Q_PROPERTY(QVariantList presetNavigationItems READ presetNavigationItems NOTIFY toolsChanged)
    Q_PROPERTY(bool toolsReady READ toolsReady CONSTANT)
    Q_PROPERTY(QString section READ section NOTIFY sectionChanged)
    Q_PROPERTY(QString sectionTitle READ sectionTitle NOTIFY sectionTitleChanged)
    Q_PROPERTY(QVariantMap selectedTool READ selectedTool NOTIFY selectedToolDataChanged)
    Q_PROPERTY(QString consoleText READ consoleText NOTIFY consoleTextChanged)
    Q_PROPERTY(bool running READ running NOTIFY runningChanged)
    Q_PROPERTY(QString statusText READ statusText NOTIFY statusTextChanged)
    Q_PROPERTY(QString pythonEnvironmentDirectory READ pythonEnvironmentDirectory NOTIFY pythonDoctorStateChanged)
    Q_PROPERTY(bool pythonDependencyInstalling READ pythonDependencyInstalling NOTIFY pythonDoctorStateChanged)
    Q_PROPERTY(bool pythonDoctorChecking READ pythonDoctorChecking NOTIFY pythonDoctorStateChanged)
    Q_PROPERTY(bool pythonRuntimeBusy READ pythonRuntimeBusy NOTIFY pythonDoctorStateChanged)
    Q_PROPERTY(QString toolSortMode READ toolSortMode NOTIFY toolSortModeChanged)
    Q_PROPERTY(QString toolSortModeLabel READ toolSortModeLabel NOTIFY toolSortModeChanged)
    Q_PROPERTY(QVariantList recentTools READ recentTools NOTIFY recentToolsChanged)
    Q_PROPERTY(QString customScriptSearchQuery READ customScriptSearchQuery NOTIFY toolSearchQueryChanged)
    Q_PROPERTY(QString presetSearchQuery READ presetSearchQuery NOTIFY toolSearchQueryChanged)
    Q_PROPERTY(QObject* scrcpyDisplays READ scrcpyDisplays CONSTANT)
    Q_PROPERTY(bool scrcpyRunning READ scrcpyRunning NOTIFY scrcpyRunningChanged)
    Q_PROPERTY(QSize scrcpyVideoSize READ scrcpyVideoSize NOTIFY scrcpyVideoSizeChanged)
    Q_PROPERTY(bool scrcpyBackingActive READ scrcpyBackingActive NOTIFY scrcpyBackingChanged)
    Q_PROPERTY(QString scrcpyBackingImageUrl READ scrcpyBackingImageUrl NOTIFY scrcpyBackingChanged)
    Q_PROPERTY(QRectF scrcpyBackingRect READ scrcpyBackingRect NOTIFY scrcpyBackingChanged)
    Q_PROPERTY(QStringList openCardIds READ openCardIds NOTIFY openCardIdsChanged)
public:
    explicit AppController(RustBridge *bridge, AndroidController *androidController,
        ScrcpyDisplayController *scrcpyDisplayController, QObject *parent = nullptr);
    ~AppController() override;
    ToolListModel *toolsModel() const { return m_model; }
    QVariantList presetNavigationItems() const;
    bool toolsReady() const { return m_ready; }
    QString section() const { return m_section; }
    QString sectionTitle() const;
    QVariantMap selectedTool() const { return toolData(m_selected); }
    QString consoleText() const { return m_selected.isEmpty() ? QString() : consoleFor(m_selected); }
    bool running() const { return runningFor(m_selected); }
    QString statusText() const { return statusFor(m_selected); }
    QString pythonEnvironmentDirectory() const;
    bool pythonDependencyInstalling() const { return m_pythonInstalling; }
    bool pythonRuntimeBusy() const { return m_pythonInstalling || m_pythonBusy; }
    bool pythonDoctorChecking() const { return m_pythonChecking; }
    QString toolSortMode() const { return m_sort; }
    QString toolSortModeLabel() const;
    QVariantList recentTools() const { return recentMenuItems(); }
    QString customScriptSearchQuery() const { return m_queries.value(QStringLiteral("custom")); }
    QString presetSearchQuery() const { return m_queries.value(QStringLiteral("preset")); }
    QObject *scrcpyDisplays() const { return m_scrcpy; }
    QStringList openCardIds() const { return m_cards.values(); }
    bool scrcpyBackingActive() const;
    bool scrcpyRunning() const;
    QSize scrcpyVideoSize() const;
    QString scrcpyBackingImageUrl() const;
    QRectF scrcpyBackingRect() const;
    // Registered on the QML engine as "scrcpy"; the engine owns and deletes it.
    QQuickImageProvider *createScrcpyImageProvider() const;
    Q_INVOKABLE QVariantMap parameterValuesFor(const QString &toolId);
    Q_INVOKABLE QVariantMap selectedParameterValues() { return parameterValuesFor(m_selected); }
    Q_INVOKABLE void updateParameterValue(const QString &id, const QVariant &value, bool immediate = false) { setParameterValueFor(m_selected,id,value,immediate); }
    Q_INVOKABLE bool resetParameterValue(const QString &id) { return resetParameterValueFor(m_selected,id); }
    Q_INVOKABLE bool resetParameterValues() { return resetParameterValuesFor(m_selected); }
    void flushPendingParameterValues(const QString &toolId = {});
    void setParameterValueFor(const QString &toolId, const QString &id, const QVariant &value, bool immediate);
    bool resetParameterValueFor(const QString &toolId, const QString &id);
    bool resetParameterValuesFor(const QString &toolId);
    Q_INVOKABLE void navigate(const QString &section);
    Q_INVOKABLE void selectTool(const QString &toolId);
    Q_INVOKABLE void clearToolSelection();
    Q_INVOKABLE void reloadTools();
    Q_INVOKABLE void reloadImportedScripts() { reloadTools(); }
    Q_INVOKABLE QVariantList presetMenuItems() const;
    Q_INVOKABLE QVariantList recentMenuItems() const;
    Q_INVOKABLE void setCardOpen(const QString &toolId, bool open);
    Q_INVOKABLE bool isCustomScript(const QString &id) const;
    Q_INVOKABLE QObject *createToolSession(const QString &toolId);
    // Populates the per-tool console cache without changing the selection.
    void ensureToolConsoleLoaded(const QString &toolId);
    Q_INVOKABLE void openRecentToolFromTray(const QString &id);
    Q_INVOKABLE void openPresetToolFromTray(const QString &id);
    Q_INVOKABLE bool setToolSortMode(const QString &mode);
    Q_INVOKABLE void setToolSearchQuery(const QString &query) { setSectionSearchQuery(m_section, query); }
    Q_INVOKABLE void setSectionSearchQuery(const QString &section, const QString &query);
    Q_INVOKABLE bool moveTool(const QString &id, int index);
    Q_INVOKABLE bool moveToolRelative(const QString &id, const QString &anchor, bool after);
    Q_INVOKABLE bool runSelected(const QVariantMap &values) { return runTool(m_selected, values); }
    Q_INVOKABLE void stopExecution() { stopTool(m_selected); }
    Q_INVOKABLE void clearConsole() { if (!m_selected.isEmpty()) clearToolConsole(m_selected); }
    Q_INVOKABLE bool copyTextToClipboard(const QString &text) const;
    Q_INVOKABLE void appendConsoleMessage(const QString &text);
    Q_INVOKABLE void updateScrcpyGeometry(int x, int y, int width, int height, bool visible, bool inputBlocked = false);
    Q_INVOKABLE bool saveSelected(const QString &title, const QString &description, const QString &kind,
        const QString &command, const QString &icon = QString(), const QString &mode = QStringLiteral("auto"));
    Q_INVOKABLE bool saveTool(const QString &toolId, const QString &title, const QString &description, const QString &kind,
        const QString &command, const QString &icon = QString(), const QString &mode = QStringLiteral("auto"));
    Q_INVOKABLE bool createCommand(const QString &title, const QString &description, const QString &kind,
        const QString &command, const QString &icon = QString(), const QString &mode = QStringLiteral("auto"));
    Q_INVOKABLE bool setParameterDefault(const QString &id, const QString &value) { return updateDefault(m_selected,id,value); }
    Q_INVOKABLE bool saveParameterDefaults(const QVariantMap &values) { return saveDefaults(m_selected,values); }
    Q_INVOKABLE QVariantMap previewCommandTemplate(const QString &command) const;
    Q_INVOKABLE QString renderToolCommand(const QString &toolId, const QVariantMap &values);
    Q_INVOKABLE QString localPathFromUrl(const QString &url) const;
    Q_INVOKABLE QString chooseParameterFile(const QString &path) const;
    Q_INVOKABLE QString chooseParameterDirectory(const QString &path) const;
    Q_INVOKABLE bool exportSelectedScriptToClipboard();
    Q_INVOKABLE QVariantMap importScriptFromClipboard();
    Q_INVOKABLE QVariantMap confirmScriptImportReplacement();
    Q_INVOKABLE void cancelScriptImportReplacement();
    Q_INVOKABLE bool checkSelectedPythonDependencies();
    Q_INVOKABLE bool installPythonDependencies(const QString &packages);
    Q_INVOKABLE void cancelPythonDependencyInstall();
    Q_INVOKABLE bool deleteSelected();
    Q_INVOKABLE bool deleteTool(const QString &toolId);
    bool checkPythonDependenciesFor(const QString &toolId);
    Q_INVOKABLE QString previewAndroidDetection(const QString &kind, const QString &command, const QString &mode) const;
    Q_INVOKABLE void confirmExecutionReplacement();
    Q_INVOKABLE void cancelExecutionReplacement();
    Q_INVOKABLE QVariantMap toolData(const QString &id) const;
    QString consoleFor(const QString &id) const;
    Q_INVOKABLE QString statusFor(const QString &id) const;
    Q_INVOKABLE bool runningFor(const QString &id) const;
    // Shared read-only state for sibling controllers (command palette, floating
    // launcher): zero additional FFI calls, kept in sync by toolsChanged() and
    // runningToolsChanged(). The snapshot contains the processed tool maps
    // (including uses_android_device and the other derived ADB fields).
    QVariantList customToolsSnapshot() const;
    const QSet<QString> &runningToolIds() const { return m_running; }
    int usageFor(const QString &id) const;
    Q_INVOKABLE bool runTool(const QString &id, const QVariantMap &values, quint32 expectedRevision = 0);
    void setMainWindow(QWindow *window);
    Q_INVOKABLE void stopTool(const QString &id);
    void clearToolConsole(const QString &id);
    bool updateDefault(const QString &toolId, const QString &parameterId, const QString &value);
    bool saveDefaults(const QString &toolId, const QVariantMap &values);
signals:
    void toolsChanged();
    void recentToolsChanged();
    void selectedToolChanged();
    void selectedToolDataChanged();
    void sectionChanged();
    void sectionTitleChanged();
    void toolSearchQueryChanged();
    void consoleTextChanged();
    void runningChanged();
    void statusTextChanged();
    void toolSortModeChanged();
    void customToolsChanged();
    void openCardIdsChanged();
    void scrcpyBackingChanged();
    void scrcpyRunningChanged();
    void scrcpyVideoSizeChanged();
    void pythonDoctorStateChanged();
    void pythonDoctorWarning(const QString &message);
    void pythonDoctorInstallSuggestion(const QString &packages);
    void pythonDependencyInstallFinished(bool success, const QString &message);
    void pythonDependencyInstallStatus(const QString &message);
    void executionCapacityRequested(const QString &victimTitle, const QString &requestedTitle);
    void executionReplacementFailed(const QString &message);
    void recentToolDialogRequested(const QString &toolId);
    void presetToolFromTrayRequested(const QString &toolId);
    void paletteToolRequested(const QString &toolId);
    void toolParameterValuesChanged(const QString &toolId);
    void toolConsoleChanged(const QString &toolId);
    // Structured console increment: `reset` replaces the text with
    // `appendedText`; otherwise `trimmedLines` lines leave the head of the
    // current text and `appendedText` is appended at the tail. Replaying these
    // deltas reproduces consoleFor(toolId) byte for byte.
    void toolConsoleDelta(const QString &toolId, bool reset, int trimmedLines, const QString &appendedText);
    // Selected-tool projection of toolConsoleDelta (emitted when toolId == m_selected).
    void consoleDelta(bool reset, int trimmedLines, const QString &appendedText);
    // Emitted whenever the running tool id set changes (reload or execution events).
    void runningToolsChanged();
    void toolStatusChanged(const QString &toolId);
    void toolUsageChanged(const QString &toolId);
    void commandSaveFailed(const QString &message);
private:
    friend struct AppControllerTestAccess;
    void finishPythonDoctorCheck(const RustResult &result);
    struct Console {
        // A local message is ordered immediately after the last Rust sequence
        // visible when it was written. Rust rows have no local anchor.
        struct Line { QString text; std::optional<qint64> localAfter; };
        std::deque<Line> lines;
        qsizetype characters = 0;
        qint64 lastSeq = -1;
        qsizetype locallyEvicted = 0;
        // Incremental text cache: stays equal to the concatenation of `lines`
        // while clean; O(delta) appends while no head eviction has occurred.
        mutable QString cachedText;
        mutable bool cacheDirty = false;
    };
    void refreshParameterValues(const QString &toolId);
    void refreshModel();
    void reloadToolData(bool resetSelection);
    void loadConsole(const QString &id);
    void appendToolConsoleMessage(const QString &toolId, const QString &text);
    void applyConsoleDelta(const QJsonObject &delta);
    void applyConsoleDelta(const QString &id, bool reset, qsizetype trimmedCount, const QVector<RustConsoleLine> &lines);
    void replaceConsoleSnapshot(Console &console, const QVector<RustConsoleLine> &lines);
    bool appendLine(Console &console, const QString &line, std::optional<qint64> localAfter = std::nullopt);
    void publishConsoleDelta(const QString &id, bool reset, qsizetype previousCount, qsizetype accepted);
    void selectionChanged();
    void setToolStatus(const QString &id, const QString &status);
    QString fillAndroidDeviceParameters(const QString &toolId, QJsonObject &inputs) const;
    bool saveCommand(QJsonObject tool, const QString &title, const QString &description, const QString &kind,
        const QString &command, const QString &icon, const QString &mode, bool create);
    QVariantMap finishImport(const QString &text, const QString &replaceId = {});
    void refreshMetadata();
    void refreshCards();
    bool refreshScrcpyWindowSession();
    void handleProjectionFailure();
    struct ProjectionRequest {
        QString serial;  // Empty for an explicit stop.
        int displayId = 0;
    };
    void requestProjection(ProjectionRequest request, bool restoring = false);
    void dispatchProjection(ProjectionRequest request);
    void updateRunningIndicators();
    RustBridge *m_bridge;
    AndroidController *m_android;
    ScrcpyDisplayController *m_scrcpy;
    ScrcpyWindowHost *m_projection;
    std::shared_ptr<ScrcpyFrameStore> m_scrcpyStore;
    QString m_projectionError;
    ToolListModel *m_model;
    QVariantList m_tools;
    QHash<QString,QVariantMap> m_data, m_parameterValues, m_pendingParameterUpdates;
    QTimer *m_parameterFlushTimer;
    QHash<QString,QJsonObject> m_raw;
    QHash<QString,QString> m_queries, m_selections, m_status;
    QHash<QString,Console> m_console;
    QSet<QString> m_running, m_cards;
    QJsonObject m_metadata;
    QString m_section = QStringLiteral("custom"), m_selected, m_sort = QStringLiteral("added_time");
    QString m_importText, m_importId;
    QString m_pendingReplacementId;
    QJsonObject m_lastDoctorArgs;
    bool m_pythonInstalling = false, m_pythonBusy = false, m_pythonChecking = false;
    bool m_ready = false;
    bool m_applyingProjection = false;
    std::optional<ProjectionRequest> m_queuedProjection;
};

class ToolSessionController : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString toolId READ toolId CONSTANT)
    Q_PROPERTY(QVariantMap selectedTool READ selectedTool NOTIFY selectedToolDataChanged)
    Q_PROPERTY(bool running READ running NOTIFY runningChanged)
    Q_PROPERTY(QString statusText READ statusText NOTIFY statusTextChanged)
    Q_PROPERTY(QString consoleText READ consoleText NOTIFY consoleTextChanged)
    Q_PROPERTY(int usageCount READ usageCount NOTIFY usageCountChanged)
public:
    explicit ToolSessionController(AppController *backend, const QString &id);
    QString toolId() const { return m_id; }
    QVariantMap selectedTool() const { return m_backend->toolData(m_id); }
    bool running() const { return m_backend->runningFor(m_id); }
    QString statusText() const { return m_backend->statusFor(m_id); }
    QString consoleText() const { return m_backend->consoleFor(m_id); }
    int usageCount() const { return m_backend->usageFor(m_id); }
    Q_INVOKABLE QVariantMap parameterValues() { return m_backend->parameterValuesFor(m_id); }
    Q_INVOKABLE void updateParameterValue(const QString &id, const QVariant &value, bool immediate = false) { m_backend->setParameterValueFor(m_id,id,value,immediate); }
    Q_INVOKABLE bool resetParameterValue(const QString &id) { return m_backend->resetParameterValueFor(m_id,id); }
    Q_INVOKABLE bool resetParameterValues() { return m_backend->resetParameterValuesFor(m_id); }
    Q_INVOKABLE bool runSelected(const QVariantMap &values, quint32 expectedRevision = 0) {
        return m_backend->runTool(m_id, values, expectedRevision);
    }
    Q_INVOKABLE void stopExecution() { m_backend->stopTool(m_id); }
    Q_INVOKABLE bool copyTextToClipboard(const QString &text) const { return m_backend->copyTextToClipboard(text); }
    Q_INVOKABLE void clearConsole() { m_backend->clearToolConsole(m_id); }
    Q_INVOKABLE bool setParameterDefault(const QString &id,const QString &value) { return m_backend->updateDefault(m_id,id,value); }
    Q_INVOKABLE bool saveParameterDefaults(const QVariantMap &values) { return m_backend->saveDefaults(m_id,values); }
    Q_INVOKABLE QString localPathFromUrl(const QString &url) const { return m_backend->localPathFromUrl(url); }
    Q_INVOKABLE QString chooseParameterFile(const QString &path) const { return m_backend->chooseParameterFile(path); }
    Q_INVOKABLE QString chooseParameterDirectory(const QString &path) const { return m_backend->chooseParameterDirectory(path); }
    Q_INVOKABLE void updateScrcpyGeometry(int x,int y,int w,int h,bool visible,bool inputBlocked = false) {
        m_backend->updateScrcpyGeometry(x,y,w,h,visible,inputBlocked);
    }
    Q_INVOKABLE void attachWindow(QObject *window);
    Q_INVOKABLE void placeWindow(const QString &layout = QStringLiteral("standard"));
    Q_INVOKABLE void dispose() { deleteLater(); }
signals:
    void selectedToolChanged();
    void selectedToolDataChanged();
    void runningChanged();
    void statusTextChanged();
    void consoleTextChanged();
    // Selected-tool projection of AppController::toolConsoleDelta: replaying
    // these deltas reproduces consoleText() byte for byte.
    void consoleDelta(bool reset, int trimmedLines, const QString &appendedText);
    void usageCountChanged();
    void parameterValuesChanged();
private:
    AppController *m_backend;
    QString m_id;
    QPointer<QWindow> m_window;
};




