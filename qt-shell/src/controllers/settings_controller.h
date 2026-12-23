#pragma once
#include <QObject>
#include <QJsonObject>
#include <QVariant>
class RustBridge;
class PluginController;
class GlobalHotkeyManager;
class SettingsController : public QObject {
    Q_OBJECT
    Q_PROPERTY(QObject* pluginManager READ pluginManager NOTIFY pluginsChanged)
    Q_PROPERTY(QString configurationDirectory READ configurationDirectory CONSTANT)
    Q_PROPERTY(QString configurationStatus READ configurationStatus NOTIFY configurationStatusChanged)
    Q_PROPERTY(QString pythonExecutable READ pythonExecutable NOTIFY pluginsChanged)
    Q_PROPERTY(QString pythonEnvironmentStatus READ pythonEnvironmentStatus NOTIFY pluginsChanged)
    Q_PROPERTY(QVariantList runtimePlugins READ runtimePlugins NOTIFY pluginsChanged)
    Q_PROPERTY(int customScriptConcurrency READ customScriptConcurrency NOTIFY customScriptConcurrencyChanged)
    Q_PROPERTY(QString themeMode READ themeMode NOTIFY themeChanged)
    Q_PROPERTY(QString themeStyle READ themeStyle NOTIFY themeStyleChanged)
    Q_PROPERTY(QVariantList themeStyles READ themeStyles NOTIFY themeStylesChanged)
    Q_PROPERTY(bool terminalEnabled READ terminalEnabled NOTIFY terminalEnabledChanged)
    Q_PROPERTY(bool floatingLauncherEnabled READ floatingLauncherEnabled NOTIFY floatingLauncherEnabledChanged)
    Q_PROPERTY(QString floatingLauncherStyle READ floatingLauncherStyle NOTIFY floatingLauncherStyleChanged)
    Q_PROPERTY(bool globalHotkeyEnabled READ globalHotkeyEnabled NOTIFY globalHotkeyChanged)
    Q_PROPERTY(QString globalHotkey READ globalHotkey NOTIFY globalHotkeyChanged)
    Q_PROPERTY(bool globalHotkeyRegistered READ globalHotkeyRegistered NOTIFY globalHotkeyStatusChanged)
    Q_PROPERTY(bool globalHotkeyConflict READ globalHotkeyConflict NOTIFY globalHotkeyStatusChanged)
    Q_PROPERTY(QString globalHotkeyStatus READ globalHotkeyStatus NOTIFY globalHotkeyStatusChanged)
    Q_PROPERTY(bool userGuideSeen READ userGuideSeen NOTIFY userGuideSeenChanged)
    Q_PROPERTY(QVariantList userGuideSections READ userGuideSections CONSTANT)
    Q_PROPERTY(bool darkTheme READ darkTheme NOTIFY darkThemeChanged)
    Q_PROPERTY(QString appVersion READ appVersion CONSTANT)
    Q_PROPERTY(QString appInfoUrl READ appInfoUrl CONSTANT)
    Q_PROPERTY(QString websiteUrl READ websiteUrl CONSTANT)
    Q_PROPERTY(bool navMerged READ navMerged NOTIFY navMergedChanged)
    Q_PROPERTY(double workspacePortraitRatio READ workspacePortraitRatio NOTIFY workspacePortraitRatioChanged)
    Q_PROPERTY(double workspaceLandscapeRatio READ workspaceLandscapeRatio NOTIFY workspaceLandscapeRatioChanged)
    Q_PROPERTY(bool workspaceOrientationLocked READ workspaceOrientationLocked NOTIFY workspaceOrientationLockedChanged)
    Q_PROPERTY(QString workspaceOrientation READ workspaceOrientation NOTIFY workspaceOrientationChanged)
public:
    explicit SettingsController(RustBridge *bridge, PluginController *pluginController, QObject *parent = nullptr);
    QObject *pluginManager() const;
    QString configurationDirectory() const { return m_info.value(QStringLiteral("data_dir")).toString(); }
    QString configurationStatus() const { return m_status; }
    QString pythonExecutable() const;
    QString pythonEnvironmentStatus() const;
    QVariantList runtimePlugins() const;
    int customScriptConcurrency() const;
    QString themeMode() const;
    QString themeStyle() const;
    QVariantList themeStyles() const { return m_themes; }
    bool terminalEnabled() const;
    bool floatingLauncherEnabled() const;
    QString floatingLauncherStyle() const;
    bool userGuideSeen() const;
    QVariantList userGuideSections() const { return m_guide; }
    bool darkTheme() const;
    QString appVersion() const { return m_info.value(QStringLiteral("version")).toString(); }
    QString appInfoUrl() const { return QStringLiteral("https://github.com/popkter/FastCMD"); }
    QString websiteUrl() const { return QStringLiteral("https://fastcmd.site/"); }
    bool navMerged() const;
    double workspacePortraitRatio() const;
    double workspaceLandscapeRatio() const;
    bool workspaceOrientationLocked() const;
    QString workspaceOrientation() const;
    void setStatus(const QString &status);
    void setGlobalHotkeyManager(GlobalHotkeyManager *manager);
    bool globalHotkeyEnabled() const;
    QString globalHotkey() const;
    bool globalHotkeyRegistered() const;
    bool globalHotkeyConflict() const;
    QString globalHotkeyStatus() const;
    Q_INVOKABLE bool openRuntimeDirectory(const QString &name);
    Q_INVOKABLE bool saveFloatingLauncherStyle(const QString &style);
    Q_INVOKABLE bool saveFloatingLauncherEnabled(bool enabled);
    Q_INVOKABLE bool saveGlobalHotkeyEnabled(bool enabled);
    Q_INVOKABLE bool saveGlobalHotkey(const QString &hotkey);
    Q_INVOKABLE bool resetGlobalHotkey();
    // Suspends the OS hotkey registration while the Settings key recorder is
    // capturing a new chord, so the raw key press reaches the recorder.
    Q_INVOKABLE void setGlobalHotkeyRecording(bool recording);
    Q_INVOKABLE QString formatRecordedHotkey(int key, int modifiers) const;
    Q_INVOKABLE QVariantMap previewGuideTemplate(const QString &text, const QVariantMap &values) const;
    Q_INVOKABLE void copyGuideText(const QString &text);
    Q_INVOKABLE QString chooseGuidePath(const QString &kind) const;
    Q_INVOKABLE bool openConfigurationDirectory();
    Q_INVOKABLE bool importConfiguration();
    Q_INVOKABLE bool exportConfiguration();
    // Keep path-based operations independent from the native file dialogs.
    bool importConfiguration(const QString &path);
    bool exportConfiguration(const QString &path);
    Q_INVOKABLE bool restartApplication();
    Q_INVOKABLE void markUserGuideSeen();
    Q_INVOKABLE bool saveCustomScriptConcurrency(int value);
    Q_INVOKABLE bool saveThemeMode(const QString &mode);
    Q_INVOKABLE bool saveThemeStyle(const QString &style);
    Q_INVOKABLE bool refreshThemeCatalog();
    Q_INVOKABLE QString themeConfigJson(const QString &style) const;
    Q_INVOKABLE bool saveTerminalEnabled(bool enabled);
    Q_INVOKABLE bool saveNavMerged(bool merged);
    Q_INVOKABLE bool saveWorkspacePortraitRatio(double ratio);
    Q_INVOKABLE bool saveWorkspaceLandscapeRatio(double ratio);
    Q_INVOKABLE bool saveWorkspaceOrientationLocked(bool locked);
    Q_INVOKABLE bool saveWorkspaceOrientation(const QString &orientation);
signals:
    void configurationStatusChanged();
    void customScriptConcurrencyChanged();
    void themeChanged();
    void darkThemeChanged();
    void themeStyleChanged();
    void themeStylesChanged();
    void terminalEnabledChanged();
    void floatingLauncherEnabledChanged();
    void floatingLauncherStyleChanged();
    void globalHotkeyChanged();
    void globalHotkeyStatusChanged();
    void userGuideSeenChanged();
    void navMergedChanged();
    void workspacePortraitRatioChanged();
    void workspaceLandscapeRatioChanged();
    void workspaceOrientationLockedChanged();
    void workspaceOrientationChanged();
    void scriptsImported();
    void pluginsChanged();
    void consoleMessage(const QString &message);
private:
    bool themeSupportsDarkMode(const QString &style) const;
    QJsonValue field(const QString &section,const QString &key) const;
    bool saveFields(const QString &section,const QJsonObject &fields);
    bool writeFields(const QString &section, const QJsonObject &fields, QJsonObject &saved);
    bool activateGlobalHotkey(const QString &hotkey);
    void applyConfig(const QJsonObject &config);
    RustBridge *m_bridge;
    PluginController *m_plugin;
    GlobalHotkeyManager *m_hotkeyManager = nullptr;
    QJsonObject m_config,m_info;
    QVariantList m_themes,m_guide;
    QString m_status;
};

