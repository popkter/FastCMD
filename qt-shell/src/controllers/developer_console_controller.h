#pragma once
#include <QObject>
#include <QVariant>
#include <QJsonObject>
#include <QHash>
#include <QSet>
#include <QQueue>

class RustBridge;
struct RustResult;
class DeveloperConsoleController : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString output READ output NOTIFY outputChanged)
    Q_PROPERTY(QString terminalTabLayout READ terminalTabLayout NOTIFY terminalTabLayoutChanged)
    Q_PROPERTY(bool terminalSidebarCollapsed READ terminalSidebarCollapsed NOTIFY terminalSidebarCollapsedChanged)
    Q_PROPERTY(QString activeTerminalDirectory READ activeTerminalDirectory NOTIFY terminalTabsChanged)
    Q_PROPERTY(int activeTerminalTabIndex READ activeTerminalTabIndex NOTIFY terminalTabsChanged)
    Q_PROPERTY(int terminalSidebarWidth READ terminalSidebarWidth NOTIFY terminalSidebarWidthChanged)
    Q_PROPERTY(bool running READ running NOTIFY runningChanged)
    Q_PROPERTY(QVariantList terminalTabs READ terminalTabs NOTIFY terminalTabsChanged)
    Q_PROPERTY(QVariantList terminalTabGroups READ terminalTabGroups NOTIFY terminalTabsChanged)
    Q_PROPERTY(QString activeTerminalTabId READ activeTerminalTabId NOTIFY terminalTabsChanged)
    Q_PROPERTY(bool canCreateTerminalTab READ canCreateTerminalTab NOTIFY terminalTabsChanged)
    Q_PROPERTY(QString pythonExecutable READ pythonExecutable NOTIFY pluginStateChanged)
    Q_PROPERTY(QString environmentDirectory READ environmentDirectory CONSTANT)
    Q_PROPERTY(bool pluginInstalled READ pluginInstalled NOTIFY pluginStateChanged)
    Q_PROPERTY(bool pluginInstalling READ pluginInstalling NOTIFY pluginStateChanged)
    Q_PROPERTY(int pluginInstallProgress READ pluginInstallProgress NOTIFY pluginStateChanged)
    Q_PROPERTY(QString pluginInstallStatus READ pluginInstallStatus NOTIFY pluginStateChanged)
    Q_PROPERTY(QString pluginVersion READ pluginVersion NOTIFY pluginStateChanged)
    Q_PROPERTY(QString pluginDirectory READ pluginDirectory NOTIFY pluginStateChanged)
    Q_PROPERTY(QString terminalName READ terminalName CONSTANT)
    Q_PROPERTY(bool powerShellHistoryListViewEnabled READ powerShellHistoryListViewEnabled NOTIFY powerShellHistoryListViewEnabledChanged)
    Q_PROPERTY(int windowsBuildNumber READ windowsBuildNumber CONSTANT)
public:
    explicit DeveloperConsoleController(RustBridge *bridge, const QString &initialWorkingDir = QString(), QObject *parent = nullptr);
    QString output() const;
    QString terminalTabLayout() const { return m_layout; }
    bool terminalSidebarCollapsed() const { return m_sidebarCollapsed; }
    QString activeTerminalDirectory() const;
    int activeTerminalTabIndex() const;
    int terminalSidebarWidth() const { return m_sidebarWidth; }
    bool running() const;
    QVariantList terminalTabs() const;
    QVariantList terminalTabGroups() const;
    QString activeTerminalTabId() const { return m_active; }
    bool canCreateTerminalTab() const { return !m_closed && m_installed; }
    QString pythonExecutable() const { return m_python; }
    QString environmentDirectory() const { return m_environment; }
    bool pluginInstalled() const { return m_installed; }
    bool pluginInstalling() const { return m_installing; }
    int pluginInstallProgress() const { return m_progress; }
    QString pluginInstallStatus() const { return m_status; }
    QString pluginVersion() const { return m_version; }
    QString pluginDirectory() const { return m_pluginDir; }
    QString terminalName() const;
    bool powerShellHistoryListViewEnabled() const { return m_history; }
    int windowsBuildNumber() const;
    void refreshPlugin();
    Q_INVOKABLE void ensureStarted();
    Q_INVOKABLE void openTerminalInDirectory(const QString &cwd);
    Q_INVOKABLE void shutdown();
    Q_INVOKABLE bool requestTerminalAccess();
    Q_INVOKABLE bool installPowerShellPlugin();
    Q_INVOKABLE bool cancelPowerShellPluginInstall();
    Q_INVOKABLE void setTerminalTabLayout(const QString &layout);
    Q_INVOKABLE void setTerminalSidebarCollapsed(bool collapsed);
    Q_INVOKABLE void toggleTerminalSidebar();
    Q_INVOKABLE bool copyTextToClipboard(const QString &text) const;
    Q_INVOKABLE bool openDirectoryInExplorer(const QString &directory) const;
    Q_INVOKABLE void setTerminalSidebarWidth(int width);
    Q_INVOKABLE bool setPowerShellHistoryListViewEnabled(bool enabled);
    Q_INVOKABLE void configureTerminalSyntaxColors(const QVariantMap &colors);
    Q_INVOKABLE bool writeInput(const QString &data);
    Q_INVOKABLE bool writeInputToTab(const QString &tabId, const QString &data);
    Q_INVOKABLE QString formatDroppedPaths(const QVariantList &urls) const;
    Q_INVOKABLE bool updateTerminalTitle(const QString &tabId, const QString &title);
    Q_INVOKABLE bool renameTerminalTab(const QString &tabId, const QString &title);
    Q_INVOKABLE bool resetTerminalTabTitle(const QString &tabId);
    Q_INVOKABLE bool activateRelativeTerminalTab(int offset);
    Q_INVOKABLE void resizeTerminal(int columns, int rows);
    Q_INVOKABLE void terminalReady();
    Q_INVOKABLE void terminalDetached();
    Q_INVOKABLE void clear();
    Q_INVOKABLE bool interrupt();
    Q_INVOKABLE void restart();
    Q_INVOKABLE void stop();
    Q_INVOKABLE bool createTerminalTab();
    Q_INVOKABLE QString createTerminalGroup(const QVariantList &tabIds);
    Q_INVOKABLE bool addTabsToTerminalGroup(const QVariantList &tabIds, const QString &groupId);
    Q_INVOKABLE void removeTabsFromTerminalGroups(const QVariantList &tabIds);
    Q_INVOKABLE void editTerminalGroup(const QString &groupId, const QString &title, const QString &color);
    Q_INVOKABLE void toggleTerminalGroup(const QString &groupId);
    Q_INVOKABLE bool createTerminalTabInGroup(const QString &groupId);
    Q_INVOKABLE void ungroupTerminalGroup(const QString &groupId);
    Q_INVOKABLE bool moveTerminalItems(const QVariantList &tabIds, const QString &groupId, const QString &targetTabId, int position, bool groupHeader);
    Q_INVOKABLE bool closeTerminalGroup(const QString &groupId);
    Q_INVOKABLE bool openTerminalAtDirectory(const QString &directory);
    Q_INVOKABLE bool activateTerminalTab(const QString &tabId);
    Q_INVOKABLE bool closeTerminalTab(const QString &tabId);
    Q_INVOKABLE bool closeOtherTerminalTabs(const QString &tabId);
    Q_INVOKABLE bool closeTerminalTabsToRight(const QString &tabId);
signals:
    void outputChanged();
    void terminalOutput(const QString &sessionId, const QString &text);
    void terminalData(const QString &tabId, const QString &data);
    void terminalSnapshotData(const QString &tabId, const QString &data);
    void terminalResetRequested(const QString &tabId);
    void terminalSessionRemoved(const QString &tabId);
    void runningChanged();
    void pluginStateChanged();
    void pluginInstallPromptRequested(const QString &version, const QString &directory);
    void pluginInstallFinished(bool success, const QString &message);
    void terminalAccessGranted();
    void terminalTabsChanged();
    void terminalGroupCreatedByDrop(const QString &groupId);
    void powerShellHistoryListViewEnabledChanged();
    void terminalTabLayoutChanged();
    void terminalSidebarWidthChanged();
    void terminalSidebarCollapsedChanged();
private:
    void refreshTabs();
    bool mutate(const QString &method, const QJsonObject &args = {});
    bool saveTerminalOption(const QString &key, const QJsonValue &value);
    QString defaultGroup();
    QString newGroup(const QString &title, bool persistent = true);
    bool newTab(const QString &groupId, const QString &directory);
    QVariantMap tab(const QString &id) const;
    QVariantMap group(const QString &id) const;
    void pruneGroups();
    RustBridge *m_bridge;
    QString m_initialDir, m_active, m_defaultGroup, m_layout = QStringLiteral("horizontal");
    QString m_python, m_environment, m_pluginDir, m_status, m_version = QStringLiteral("最新稳定版");
    QVariantList m_tabs, m_groups;
    struct TerminalHistory {
        void append(const QString &data);
        QString snapshot() const;
        QQueue<QString> chunks;
        qsizetype size = 0;
    };
    QHash<QString, TerminalHistory> m_pendingOutput;
    QHash<QString, quint64> m_generations;
    QSet<QString> m_customTitles;
    bool m_sidebarCollapsed = false;
    int m_sidebarWidth = 200, m_progress = 0;
    bool m_installed = false, m_installing = false, m_history = false, m_attached = false, m_closed = false;
};



