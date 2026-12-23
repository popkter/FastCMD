#include "settings_controller.h"
#include "plugin_controller.h"
#include "../platform/global_hotkey.h"
#include "../rust_bridge.h"
#include <QClipboard>
#include <cmath>
#include <QDesktopServices>
#include <QFileDialog>
#include <QFileInfo>
#include <QGuiApplication>
#include <QJsonArray>
#include <QProcess>
#include <QStandardPaths>
#include <QStyleHints>
#include <QUrl>

SettingsController::SettingsController(RustBridge *bridge,PluginController *pluginController,QObject *parent)
    : QObject(parent),m_bridge(bridge),m_plugin(pluginController) {
    m_config=bridge->invoke(QStringLiteral("get_config")).object();
    m_info=bridge->invoke(QStringLiteral("get_app_info")).object();
    const auto guide=bridge->invoke(QStringLiteral("get_user_guide"));
    m_guide=guide.value.isArray()?guide.value.toVariant().toList():
        guide.object().value(QStringLiteral("sections")).toVariant().toList();
    refreshThemeCatalog();
    if (m_plugin) connect(m_plugin,&PluginController::changed,this,&SettingsController::pluginsChanged);
    if (auto *hints=QGuiApplication::styleHints()) connect(hints,&QStyleHints::colorSchemeChanged,this,[this]{
        if (themeMode()==QStringLiteral("system")) { emit darkThemeChanged(); emit themeChanged(); }
    });
}
QObject *SettingsController::pluginManager() const { return m_plugin; }
QJsonValue SettingsController::field(const QString &section,const QString &key) const { return m_config.value(section).toObject().value(key); }
int SettingsController::customScriptConcurrency() const { return field(QStringLiteral("execution"),QStringLiteral("custom_script_concurrency")).toInt(2); }
QString SettingsController::themeMode() const { return field(QStringLiteral("appearance"),QStringLiteral("theme_mode")).toString(QStringLiteral("system")); }
QString SettingsController::themeStyle() const { return field(QStringLiteral("appearance"),QStringLiteral("theme_style")).toString(QStringLiteral("material3")); }
bool SettingsController::terminalEnabled() const { return field(QStringLiteral("terminal"),QStringLiteral("enabled")).toBool(); }
bool SettingsController::floatingLauncherEnabled() const { return field(QStringLiteral("floating_launcher"),QStringLiteral("enabled")).toBool(true); }
QString SettingsController::floatingLauncherStyle() const { return field(QStringLiteral("floating_launcher"),QStringLiteral("style")).toString(QStringLiteral("panel")); }
bool SettingsController::globalHotkeyEnabled() const { return field(QStringLiteral("floating_launcher"),QStringLiteral("hotkey_enabled")).toBool(true); }
QString SettingsController::globalHotkey() const { return field(QStringLiteral("floating_launcher"),QStringLiteral("global_hotkey")).toString(QStringLiteral("Ctrl+Alt+K")); }
bool SettingsController::globalHotkeyRegistered() const { return m_hotkeyManager && m_hotkeyManager->registered(); }
bool SettingsController::globalHotkeyConflict() const { return m_hotkeyManager && m_hotkeyManager->conflict(); }
QString SettingsController::globalHotkeyStatus() const { return m_hotkeyManager ? m_hotkeyManager->statusText() : QString(); }
void SettingsController::setGlobalHotkeyManager(GlobalHotkeyManager *manager) {
    if (m_hotkeyManager == manager) return;
    m_hotkeyManager = manager;
    if (manager) {
        connect(manager, &GlobalHotkeyManager::stateChanged, this, &SettingsController::globalHotkeyStatusChanged);
        manager->applyBinding(globalHotkeyEnabled(), globalHotkey());
    }
    emit globalHotkeyStatusChanged();
}
bool SettingsController::userGuideSeen() const { return field(QStringLiteral("appearance"),QStringLiteral("user_guide_seen")).toBool(); }
namespace {
double normalizeWorkspaceRatio(double ratio) {
    return std::isfinite(ratio) && ratio >= 0.0 && ratio <= 1.0 ? ratio : 0.0;
}
}
bool SettingsController::navMerged() const { return field(QStringLiteral("workspace"),QStringLiteral("nav_merged")).toBool(true); }
double SettingsController::workspacePortraitRatio() const {
    return normalizeWorkspaceRatio(field(QStringLiteral("workspace"),QStringLiteral("portrait_ratio")).toDouble(0.0));
}
double SettingsController::workspaceLandscapeRatio() const {
    return normalizeWorkspaceRatio(field(QStringLiteral("workspace"),QStringLiteral("landscape_ratio")).toDouble(0.0));
}
bool SettingsController::workspaceOrientationLocked() const {
    return field(QStringLiteral("workspace"),QStringLiteral("orientation_locked")).toBool(false);
}
QString SettingsController::workspaceOrientation() const {
    const auto value=field(QStringLiteral("workspace"),QStringLiteral("orientation")).toString(QStringLiteral("portrait"));
    return value==QStringLiteral("landscape")?value:QStringLiteral("portrait");
}
bool SettingsController::themeSupportsDarkMode(const QString &style) const {
    if (style == QStringLiteral("mario") || style == QStringLiteral("winxp"))
        return false;
    const auto config = QJsonDocument::fromJson(themeConfigJson(style).toUtf8()).object();
    return config.value(QStringLiteral("supportsDarkMode")).toBool(true);
}
bool SettingsController::darkTheme() const {
    if (!themeSupportsDarkMode(themeStyle()))
        return false;
    return themeMode()==QStringLiteral("dark") ||
        (themeMode()==QStringLiteral("system") && QGuiApplication::styleHints()->colorScheme()==Qt::ColorScheme::Dark);
}
void SettingsController::setStatus(const QString &status) {
    if (m_status==status) return; m_status=status; emit configurationStatusChanged();
}
void SettingsController::applyConfig(const QJsonObject &config) {
    const auto oldMode=themeMode(),oldStyle=themeStyle(),oldLauncherStyle=floatingLauncherStyle();
    const auto oldOrientation=workspaceOrientation();
    const auto oldHotkey=globalHotkey();
    const bool oldDark=darkTheme(),oldTerminal=terminalEnabled(),oldLauncher=floatingLauncherEnabled(),oldGuide=userGuideSeen();
    const bool oldNavMerged=navMerged(),oldOrientationLocked=workspaceOrientationLocked();
    const bool oldHotkeyEnabled=globalHotkeyEnabled();
    const double oldPortraitRatio=workspacePortraitRatio(),oldLandscapeRatio=workspaceLandscapeRatio();
    const int oldConcurrency=customScriptConcurrency();
    m_config=config;
    if (oldMode!=themeMode() || oldStyle!=themeStyle()) emit themeChanged();
    if (oldStyle!=themeStyle()) emit themeStyleChanged();
    if (oldDark!=darkTheme()) emit darkThemeChanged();
    if (oldTerminal!=terminalEnabled()) emit terminalEnabledChanged();
    if (oldLauncher!=floatingLauncherEnabled()) emit floatingLauncherEnabledChanged();
    if (oldLauncherStyle!=floatingLauncherStyle()) emit floatingLauncherStyleChanged();
    if (oldHotkeyEnabled!=globalHotkeyEnabled() || oldHotkey!=globalHotkey()) {
        emit globalHotkeyChanged();
        if (m_hotkeyManager) m_hotkeyManager->applyBinding(globalHotkeyEnabled(),globalHotkey());
    }
    if (oldGuide!=userGuideSeen()) emit userGuideSeenChanged();
    if (oldConcurrency!=customScriptConcurrency()) emit customScriptConcurrencyChanged();
    if (oldNavMerged!=navMerged()) emit navMergedChanged();
    if (oldPortraitRatio!=workspacePortraitRatio()) emit workspacePortraitRatioChanged();
    if (oldLandscapeRatio!=workspaceLandscapeRatio()) emit workspaceLandscapeRatioChanged();
    if (oldOrientationLocked!=workspaceOrientationLocked()) emit workspaceOrientationLockedChanged();
    if (oldOrientation!=workspaceOrientation()) emit workspaceOrientationChanged();
}
bool SettingsController::saveFields(const QString &section,const QJsonObject &fields) {
    QJsonObject saved;
    if (!writeFields(section, fields, saved)) return false;
    applyConfig(saved);
    return true;
}
bool SettingsController::writeFields(const QString &section, const QJsonObject &fields, QJsonObject &saved) {
    const auto latest=m_bridge->invoke(QStringLiteral("get_config"));
    if (!latest.ok) { setStatus(latest.errorMessage); return false; }
    auto config=latest.object(); auto part=config.value(section).toObject();
    for (auto it=fields.constBegin();it!=fields.constEnd();++it) part.insert(it.key(),it.value());
    config.insert(section,part);
    const auto result=m_bridge->invoke(QStringLiteral("save_config"),{{QStringLiteral("config"),config}});
    if (!result.ok) { setStatus(result.errorMessage); return false; }
    const auto loaded=m_bridge->invoke(QStringLiteral("get_config"));
    saved = loaded.ok ? loaded.object() : config;
    return true;
}
bool SettingsController::saveThemeMode(const QString &mode) {
    if (mode!=QStringLiteral("system") && mode!=QStringLiteral("light") && mode!=QStringLiteral("dark")) return false;
    return saveFields(QStringLiteral("appearance"),{{QStringLiteral("theme_mode"),mode}});
}
bool SettingsController::saveThemeStyle(const QString &style) {
    if (themeConfigJson(style).isEmpty()) return false;
    return saveFields(QStringLiteral("appearance"),{{QStringLiteral("theme_style"),style}});
}
bool SettingsController::saveTerminalEnabled(bool enabled) { return saveFields(QStringLiteral("terminal"),{{QStringLiteral("enabled"),enabled}}); }
bool SettingsController::saveNavMerged(bool merged) { return saveFields(QStringLiteral("workspace"),{{QStringLiteral("nav_merged"),merged}}); }
bool SettingsController::saveWorkspacePortraitRatio(double ratio) {
    return saveFields(QStringLiteral("workspace"),{{QStringLiteral("portrait_ratio"),normalizeWorkspaceRatio(ratio)}});
}
bool SettingsController::saveWorkspaceLandscapeRatio(double ratio) {
    return saveFields(QStringLiteral("workspace"),{{QStringLiteral("landscape_ratio"),normalizeWorkspaceRatio(ratio)}});
}
bool SettingsController::saveWorkspaceOrientationLocked(bool locked) {
    return saveFields(QStringLiteral("workspace"),{{QStringLiteral("orientation_locked"),locked}});
}
bool SettingsController::saveWorkspaceOrientation(const QString &orientation) {
    if (orientation!=QStringLiteral("portrait") && orientation!=QStringLiteral("landscape")) return false;
    return saveFields(QStringLiteral("workspace"),{{QStringLiteral("orientation"),orientation}});
}
bool SettingsController::saveFloatingLauncherStyle(const QString &style) {
    if (style==QStringLiteral("off")) return saveFloatingLauncherEnabled(false);
    QString normalized;
    if (style==QStringLiteral("default")) normalized=QStringLiteral("card"); // legacy callers
    else if (style==QStringLiteral("card") || style==QStringLiteral("panel")) normalized=style;
    else return false;
    return saveFields(QStringLiteral("floating_launcher"),
        {{QStringLiteral("style"),normalized},{QStringLiteral("enabled"),true}});
}
bool SettingsController::saveFloatingLauncherEnabled(bool enabled) { return saveFields(QStringLiteral("floating_launcher"),{{QStringLiteral("enabled"),enabled}}); }
bool SettingsController::saveGlobalHotkeyEnabled(bool enabled) {
    if (enabled) return activateGlobalHotkey(globalHotkey());
    return saveFields(QStringLiteral("floating_launcher"),{{QStringLiteral("hotkey_enabled"),enabled}});
}
bool SettingsController::activateGlobalHotkey(const QString &hotkey) {
    QJsonObject saved;
    const auto persist = [&] {
        return writeFields(QStringLiteral("floating_launcher"),
            {{QStringLiteral("global_hotkey"), hotkey}, {QStringLiteral("hotkey_enabled"), true}}, saved);
    };
    const bool savedBinding = m_hotkeyManager
        ? m_hotkeyManager->applyBinding(true, hotkey, persist) : persist();
    if (!savedBinding) {
        if (m_hotkeyManager && !m_hotkeyManager->lastError().isEmpty())
            setStatus(m_hotkeyManager->lastError());
        return false;
    }
    applyConfig(saved);
    setStatus({});
    return true;
}
bool SettingsController::saveGlobalHotkey(const QString &hotkey) {
    const auto r=m_bridge->invoke(QStringLiteral("validate_global_hotkey"),{{QStringLiteral("hotkey"),hotkey}});
    if (!r.ok) { setStatus(r.errorMessage); return false; }
    const auto result=r.object();
    if (!result.value(QStringLiteral("valid")).toBool()) {
        setStatus(result.value(QStringLiteral("error")).toString());
        return false;
    }
    return activateGlobalHotkey(result.value(QStringLiteral("normalized")).toString());
}
bool SettingsController::resetGlobalHotkey() {
    return saveGlobalHotkey(QStringLiteral("Ctrl+Alt+K"));
}
void SettingsController::setGlobalHotkeyRecording(bool recording) {
    if (m_hotkeyManager) m_hotkeyManager->setSuspended(recording);
}
QString SettingsController::formatRecordedHotkey(int key,int modifiers) const {
    return GlobalHotkeyManager::formatKeyEvent(key,Qt::KeyboardModifiers(modifiers));
}
bool SettingsController::saveCustomScriptConcurrency(int value) {
    if (value<1 || value>5) return false;
    return saveFields(QStringLiteral("execution"),{{QStringLiteral("custom_script_concurrency"),value}});
}
void SettingsController::markUserGuideSeen() { saveFields(QStringLiteral("appearance"),{{QStringLiteral("user_guide_seen"),true}}); }
bool SettingsController::refreshThemeCatalog() {
    const auto result=m_bridge->invoke(QStringLiteral("list_themes"));
    if (!result.ok) { setStatus(result.errorMessage); return false; }
    const auto themes=result.value.toVariant().toList();
    if (m_themes!=themes) { m_themes=themes; emit themeStylesChanged(); emit themeChanged(); }
    return true;
}
QString SettingsController::themeConfigJson(const QString &style) const {
    const auto r=m_bridge->invoke(QStringLiteral("get_theme_config"),{{QStringLiteral("theme_id"),style}});
    return r.ok && r.value.isObject()?QString::fromUtf8(QJsonDocument(r.object()).toJson(QJsonDocument::Compact)):QString();
}
QVariantList SettingsController::runtimePlugins() const { return m_plugin?m_plugin->plugins():QVariantList{}; }
QString SettingsController::pythonExecutable() const {
    for (const auto &v:runtimePlugins()) if (v.toMap().value(QStringLiteral("id")).toString()==QStringLiteral("python"))
        return v.toMap().value(QStringLiteral("path")).toString();
    return {};
}
QString SettingsController::pythonEnvironmentStatus() const {
    for (const auto &v:runtimePlugins()) if (v.toMap().value(QStringLiteral("id")).toString()==QStringLiteral("python"))
        return v.toMap().value(QStringLiteral("status")).toString();
    return {};
}
bool SettingsController::openConfigurationDirectory() {
    const auto path=configurationDirectory();
    const bool opened=!path.isEmpty() && QDesktopServices::openUrl(QUrl::fromLocalFile(path));
    setStatus(opened?QStringLiteral("已打开配置目录"):QStringLiteral("无法打开配置目录")); return opened;
}
bool SettingsController::openRuntimeDirectory(const QString &name) {
    for (const auto &v:runtimePlugins()) {
        const auto p=v.toMap(); if (p.value(QStringLiteral("name")).toString()!=name || !p.value(QStringLiteral("available")).toBool()) continue;
        const QFileInfo info(p.value(QStringLiteral("path")).toString());
        return QDesktopServices::openUrl(QUrl::fromLocalFile(info.isDir()?info.absoluteFilePath():info.absolutePath()));
    }
    return false;
}
bool SettingsController::importConfiguration() {
    const auto path=QFileDialog::getExistingDirectory(nullptr,QStringLiteral("选择配置备份目录"),QStandardPaths::writableLocation(QStandardPaths::DocumentsLocation));
    return importConfiguration(path);
}
bool SettingsController::importConfiguration(const QString &path) {
    if (path.isEmpty()) return false;
    const auto r=m_bridge->invoke(QStringLiteral("import_workspace_backup"),{{QStringLiteral("source"),path}});
    if (!r.ok) { setStatus(r.errorMessage); return false; }
    const auto config=m_bridge->invoke(QStringLiteral("get_config"));
    if (config.ok) applyConfig(config.object());
    if (m_plugin) m_plugin->refresh();
    setStatus(QStringLiteral("配置导入成功")); emit consoleMessage(configurationStatus()+QLatin1Char('\n')); emit scriptsImported(); return true;
}
bool SettingsController::exportConfiguration() {
    const auto path=QFileDialog::getExistingDirectory(nullptr,QStringLiteral("选择备份目标目录"),QStandardPaths::writableLocation(QStandardPaths::DocumentsLocation));
    return exportConfiguration(path);
}
bool SettingsController::exportConfiguration(const QString &path) {
    if (path.isEmpty()) return false;
    const auto r=m_bridge->invoke(QStringLiteral("export_workspace_backup"),{{QStringLiteral("target"),path}});
    if (!r.ok) { setStatus(r.errorMessage); return false; }
    setStatus(QStringLiteral("配置已导出到：")+path); emit consoleMessage(configurationStatus()+QLatin1Char('\n')); return true;
}
bool SettingsController::restartApplication() {
    auto args=QCoreApplication::arguments(); if (!args.isEmpty()) args.removeFirst();
    if (!QProcess::startDetached(QCoreApplication::applicationFilePath(),args)) { setStatus(QStringLiteral("应用重启失败")); return false; }
    QCoreApplication::quit(); return true;
}
void SettingsController::copyGuideText(const QString &text) { QGuiApplication::clipboard()->setText(text); }
QString SettingsController::chooseGuidePath(const QString &kind) const {
    return kind==QStringLiteral("directory")?QFileDialog::getExistingDirectory(nullptr,QStringLiteral("选择文件夹")):
        QFileDialog::getOpenFileName(nullptr,QStringLiteral("选择文件"));
}
QVariantMap SettingsController::previewGuideTemplate(const QString &text,const QVariantMap &values) const {
    QJsonObject inputs;
    for (auto it=values.cbegin();it!=values.cend();++it)
        inputs.insert(it.key(),it.value().toString());
    const auto r=m_bridge->invoke(QStringLiteral("render_parameter_template"),{
        {QStringLiteral("command"),text},{QStringLiteral("args"),QJsonArray{}},
        {QStringLiteral("values"),inputs}});
    if (!r.ok) return {{QStringLiteral("parameters"),QVariantList{}},
        {QStringLiteral("result"),QString()},{QStringLiteral("error"),r.errorMessage}};
    auto preview=r.object().toVariantMap();
    preview.insert(QStringLiteral("error"),r.object().value(QStringLiteral("error")).toString());
    return preview;
}

