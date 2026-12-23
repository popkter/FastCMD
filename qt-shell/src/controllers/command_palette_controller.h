#pragma once

#include "tool_list_model.h"

#include <QObject>
#include <QPointer>
#include <QString>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>
#include <QWindow>

class RustBridge;
class AppController;

// Owns the independent Command Palette window and provides the decoupled
// custom-script list & detail proxy used by the palette QML. All tool data,
// parameters, execution and console state delegate to AppController's
// per-toolId APIs without mutating AppController's section or selection.
class CommandPaletteController : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool visible READ visible NOTIFY stateChanged)
    Q_PROPERTY(bool backgroundMode READ backgroundMode NOTIFY stateChanged)
    Q_PROPERTY(bool pinned READ pinned NOTIFY stateChanged)
    Q_PROPERTY(bool mainDialogOpen READ mainDialogOpen WRITE setMainDialogOpen NOTIFY stateChanged)
    Q_PROPERTY(bool suspendAutoDismiss READ suspendAutoDismiss WRITE setSuspendAutoDismiss NOTIFY stateChanged)
    Q_PROPERTY(ToolListModel* toolsModel READ toolsModel CONSTANT)
    Q_PROPERTY(QVariantMap selectedTool READ selectedTool NOTIFY selectedToolDataChanged)
    Q_PROPERTY(QString selectedToolId READ selectedToolId NOTIFY selectedToolChanged)
    Q_PROPERTY(bool running READ running NOTIFY runningChanged)
    Q_PROPERTY(QString statusText READ statusText NOTIFY statusTextChanged)
    Q_PROPERTY(QString consoleText READ consoleText NOTIFY consoleTextChanged)
    Q_PROPERTY(QString toolSortMode READ toolSortMode NOTIFY toolSortModeChanged)
    Q_PROPERTY(QString toolSortModeLabel READ toolSortModeLabel NOTIFY toolSortModeChanged)
    Q_PROPERTY(QString customScriptSearchQuery READ customScriptSearchQuery NOTIFY toolSearchQueryChanged)
    Q_PROPERTY(bool pythonDoctorChecking READ pythonDoctorChecking NOTIFY pythonDoctorStateChanged)
    Q_PROPERTY(bool pythonRuntimeBusy READ pythonRuntimeBusy NOTIFY pythonDoctorStateChanged)
public:
    explicit CommandPaletteController(RustBridge *bridge, AppController *appController, QObject *parent = nullptr);
    ~CommandPaletteController() override;

    bool visible() const { return m_visible; }
    bool backgroundMode() const { return m_backgroundMode; }
    bool pinned() const { return m_pinned; }
    bool mainDialogOpen() const { return m_mainDialogOpen; }
    void setMainDialogOpen(bool open);
    bool suspendAutoDismiss() const { return m_suspendAutoDismiss; }
    void setSuspendAutoDismiss(bool suspend);
    ToolListModel *toolsModel() const { return m_model; }
    QVariantMap selectedTool() const;
    QString selectedToolId() const { return m_selectedId; }
    bool running() const;
    QString statusText() const;
    QString consoleText() const;
    QString toolSortMode() const;
    QString toolSortModeLabel() const;
    QString customScriptSearchQuery() const { return m_query; }
    bool pythonDoctorChecking() const;
    bool pythonRuntimeBusy() const;

    void setMainWindow(QWindow *window);
    Q_INVOKABLE void attachWindow(QObject *window);
    Q_INVOKABLE void toggleFromMainWindow();
    Q_INVOKABLE void toggleFromGlobal();
    Q_INVOKABLE void openFromBackground(const QString &toolId = QString());
    Q_INVOKABLE void closePalette(bool restoreFocus = true);
    Q_INVOKABLE bool prepareManagement();
    Q_INVOKABLE void togglePinned();
    Q_INVOKABLE void openMainWindow();
    Q_INVOKABLE void syncSelectionToMainApp();
    Q_INVOKABLE void shutdown();

    // Decoupled list & tool detail delegation (CustomScriptList,
    // CustomToolDetailPanel, ParameterForm, ConfirmRunDialog bindings).
    Q_INVOKABLE void selectTool(const QString &toolId);
    Q_INVOKABLE void setToolSearchQuery(const QString &query);
    Q_INVOKABLE bool setToolSortMode(const QString &mode);
    Q_INVOKABLE bool moveTool(const QString &id, int index);
    Q_INVOKABLE bool moveToolRelative(const QString &id, const QString &anchor, bool after);
    Q_INVOKABLE QVariantMap selectedParameterValues();
    Q_INVOKABLE QVariantMap parameterValuesFor(const QString &toolId);
    Q_INVOKABLE void updateParameterValue(const QString &id, const QVariant &value, bool immediate = false);
    Q_INVOKABLE bool resetParameterValue(const QString &id);
    Q_INVOKABLE bool resetParameterValues();
    Q_INVOKABLE bool runSelected(const QVariantMap &values);
    Q_INVOKABLE bool runTool(const QString &id, const QVariantMap &values, quint32 expectedRevision = 0);
    Q_INVOKABLE void stopExecution();
    Q_INVOKABLE void clearConsole();
    Q_INVOKABLE bool copyTextToClipboard(const QString &text) const;
    Q_INVOKABLE QString renderToolCommand(const QString &toolId, const QVariantMap &values);
    Q_INVOKABLE bool isCustomScript(const QString &id) const;
    Q_INVOKABLE bool runningFor(const QString &id) const;
    Q_INVOKABLE QString statusFor(const QString &id) const;
    Q_INVOKABLE QString localPathFromUrl(const QString &url) const;
    Q_INVOKABLE QString chooseParameterFile(const QString &path);
    Q_INVOKABLE QString chooseParameterDirectory(const QString &path);
    Q_INVOKABLE bool setParameterDefault(const QString &id, const QString &value);
    Q_INVOKABLE bool saveParameterDefaults(const QVariantMap &values);
    Q_INVOKABLE bool checkSelectedPythonDependencies();
    Q_INVOKABLE bool exportSelectedScriptToClipboard();
    // Execution capacity confirmation forwarded from AppController so the
    // palette can host the same ConfirmRunDialog flow as the main window.
    Q_INVOKABLE void confirmExecutionReplacement();
    Q_INVOKABLE void cancelExecutionReplacement();

signals:
    void stateChanged();
    void opened();
    void dismissed();
    void showMainWindowRequested(const QString &toolId);
    void selectedToolChanged();
    void selectedToolDataChanged();
    void toolSearchQueryChanged();
    void toolSortModeChanged();
    void consoleTextChanged();
    // Selected-tool projection of AppController::toolConsoleDelta: replaying
    // these deltas reproduces consoleText() byte for byte.
    void consoleDelta(bool reset, int trimmedLines, const QString &appendedText);
    void runningChanged();
    void statusTextChanged();
    void toolParameterValuesChanged(const QString &toolId);
    void executionCapacityRequested(const QString &victimTitle, const QString &requestedTitle);
    void pythonDoctorStateChanged();
    void toastRequested(const QString &message, bool error);

private:
    void openPalette(bool backgroundMode, const QString &toolId);
    void scheduleRefresh();
    void refreshTools();
    void filterTools();
    bool toolVisibleInFilter(const QString &toolId) const;
    void positionWindow();
    void activateWindow();
    void capturePreviousForeground();
    void restorePreviousForeground();
    void reactivateMainWindow();
    bool mainWindowActive() const;
    bool paletteWindowActive() const;
    void handleWindowActivity();

    RustBridge *m_bridge;
    AppController *m_app;
    ToolListModel *m_model;
    QPointer<QWindow> m_window, m_main;
    QTimer m_toolsTimer;
    QVariantList m_tools;
    QString m_query, m_selectedId;
    quintptr m_previousForeground = 0;
    bool m_visible = false;
    bool m_backgroundMode = false;
    bool m_pinned = false;
    bool m_mainDialogOpen = false;
    bool m_suspendAutoDismiss = false;
    // Internal auto-dismiss suspension for native file dialogs, kept separate
    // from the QML-owned `suspendAutoDismiss` binding to avoid racing it.
    int m_internalSuspendCount = 0;
    bool m_stopped = false;
};
