#include "developer_console_controller.h"
#include "rust_bridge.h"
#include <QDir>
#include <QGuiApplication>
#include <QClipboard>
#include <QDesktopServices>
#include <QFileInfo>
#include <QSysInfo>
#include <QUrl>
#include <QTimer>
#include <algorithm>

namespace {
const auto idKey = QStringLiteral("tab_id");
const auto groupKey = QStringLiteral("group_id");
const auto tabIdKey = QStringLiteral("tabId");
const auto groupIdKey = QStringLiteral("groupId");
const auto titleKey = QStringLiteral("title");
const auto colorKey = QStringLiteral("color");
const auto collapsedKey = QStringLiteral("collapsed");
const auto persistentKey = QStringLiteral("persistent");
const auto activeKey = QStringLiteral("active");
const auto runningKey = QStringLiteral("running");
QString trimLeadingUtf16(const QString &text, qsizetype drop) {
    if (drop <= 0) return text;
    if (drop >= text.size()) return {};
    // Never start a trimmed slice on an orphaned UTF-16 low surrogate.
    if (text.at(drop).isLowSurrogate()) ++drop;
    return drop >= text.size() ? QString() : text.mid(drop);
}
}
DeveloperConsoleController::DeveloperConsoleController(RustBridge *bridge, const QString &initialWorkingDir, QObject *parent)
    : QObject(parent), m_bridge(bridge), m_initialDir(initialWorkingDir.isEmpty() ? QDir::homePath() : initialWorkingDir) {
    const auto config = bridge->invoke(QStringLiteral("get_config")).object().value(QStringLiteral("terminal")).toObject();
    m_layout = config.value(QStringLiteral("tab_layout")).toString(m_layout);
    m_sidebarWidth = std::clamp(config.value(QStringLiteral("sidebar_width")).toInt(200), 140, 360);
    m_history = config.value(QStringLiteral("history_list_view_enabled")).toBool();
    const QDir dataDir(bridge->invoke(QStringLiteral("get_app_info")).object().value(QStringLiteral("data_dir")).toString());
    m_environment = dataDir.filePath(QStringLiteral("python/venv"));
    m_pluginDir = dataDir.filePath(QStringLiteral("plugins/powershell"));
    m_python = QStringLiteral("不可用");
    refreshPlugin();
    refreshTabs();
    const auto handleTerminalData = [this](const QString &id, const QString &data, quint64 generation) {
        // A queued callback can arrive after a synchronous close or restart.
        if (m_closed || !generation || m_generations.value(id) != generation) return;
        m_pendingOutput[id].append(data);
        emit terminalOutput(id, data);
        if (m_attached && m_generations.value(id) == generation) emit terminalData(id, data);
        if (id == m_active) emit outputChanged();
    };
    connect(bridge, &RustBridge::terminalDataReceived, this, handleTerminalData);
    connect(bridge, &RustBridge::appEventReceived, this, [this, handleTerminalData](const QString &type, const QJsonValue &payload) {
        if (m_closed) return;
        const auto object = payload.toObject();
        if (type == QStringLiteral("terminal_data")) {
            handleTerminalData(object.value(idKey).toString(), object.value(QStringLiteral("data_base64_or_utf8")).toString(),
                object.value(QStringLiteral("generation")).toInteger());
        } else if (type == QStringLiteral("terminal_tabs_changed")) refreshTabs();
    });
    connect(bridge, &RustBridge::pluginStatusChanged, this,
        [this](const QString &plugin, bool busy, const QString &status) {
            if (m_closed || plugin != QStringLiteral("powershell")) return;
            m_progress = 0;
            m_status = status;
            if (status==QStringLiteral("discovering")) { m_progress=1; m_status=QStringLiteral("正在查找发行包…"); }
            else if (status==QStringLiteral("downloading")) m_status=QStringLiteral("正在下载…");
            else if (status.startsWith(QStringLiteral("downloading:"))) { m_progress=status.section(QLatin1Char(':'),1).toInt(); m_status=QStringLiteral("正在下载…"); }
            else if (status==QStringLiteral("extracting")) { m_progress=70; m_status=QStringLiteral("正在解压…"); }
            else if (status==QStringLiteral("complete")) { m_progress=100; m_status=QStringLiteral("操作完成"); }
            m_installing = busy;
            if (!m_installing) {
                // Defer the probe until the Rust mutation lease is released.
                QTimer::singleShot(0, this, [this] { if (!m_closed && !m_installing) refreshPlugin(); });
            } else emit pluginStateChanged();
        });
}
void DeveloperConsoleController::TerminalHistory::append(const QString &data) {
    constexpr qsizetype limit = 65536;
    if (data.isEmpty()) return;
    const auto chunk = data.size() > limit ? trimLeadingUtf16(data, data.size() - limit) : data;
    if (chunk.isEmpty()) return;
    chunks.enqueue(chunk);
    size += chunk.size();
    while (size > limit && !chunks.isEmpty()) {
        const qsizetype excess = size - limit;
        if (chunks.head().size() <= excess) {
            size -= chunks.dequeue().size();
        } else {
            auto &head = chunks.head();
            const qsizetype oldSize = head.size();
            head = trimLeadingUtf16(head, excess);
            size -= (oldSize - head.size());
            if (head.isEmpty()) chunks.dequeue();
            break;
        }
    }
}
QString DeveloperConsoleController::TerminalHistory::snapshot() const {
    QString result;
    result.reserve(size);
    for (const auto &chunk : chunks) result.append(chunk);
    return result;
}
QString DeveloperConsoleController::output() const {
    const auto it = m_pendingOutput.constFind(m_active);
    return it == m_pendingOutput.cend() ? QString() : it.value().snapshot();
}
QString DeveloperConsoleController::terminalName() const {
    return QStringLiteral("PowerShell 7");
}
int DeveloperConsoleController::windowsBuildNumber() const {
#ifdef Q_OS_WIN
    return QSysInfo::kernelVersion().section(QLatin1Char('.'), 2, 2).toInt();
#else
    return 0;
#endif
}
void DeveloperConsoleController::refreshPlugin() {
    if (m_closed) return;
    const auto plugins = m_bridge->invoke(QStringLiteral("list_plugins"));
    const auto runtime = m_bridge->invoke(QStringLiteral("probe_runtime"), {{QStringLiteral("kind"), QStringLiteral("powershell")}});
    m_installed = runtime.ok;
#ifndef Q_OS_WIN
    m_installed = m_installed || m_bridge->invoke(QStringLiteral("probe_runtime"), {{QStringLiteral("kind"), QStringLiteral("bash")}}).ok;
#endif
    for (const auto &entry : plugins.array()) {
        const auto plugin = entry.toObject();
        if (plugin.value(QStringLiteral("kind")).toString() == QStringLiteral("powershell")) {
            const auto version = plugin.value(QStringLiteral("record")).toObject().value(QStringLiteral("package")).toObject().value(QStringLiteral("version")).toString();
            m_version = version.isEmpty() ? QStringLiteral("最新稳定版") : version;
            const auto path = plugin.value(QStringLiteral("resolved_path")).toString();
            if (!path.isEmpty()) m_pluginDir = QFileInfo(path).absolutePath();
            else m_pluginDir = QDir::cleanPath(QDir(m_environment).filePath(QStringLiteral("../../plugins/powershell")));
            if (!m_installed && plugin.value(QStringLiteral("available")).toBool()
                && !path.isEmpty() && QFileInfo::exists(path) && QFileInfo(path).isFile())
                m_installed = true;
        } else if (plugin.value(QStringLiteral("kind")).toString() == QStringLiteral("python")) {
            const auto path = plugin.value(QStringLiteral("resolved_path")).toString();
            m_python = path.isEmpty() ? QStringLiteral("不可用") : path;
        }
    }
    if (!m_installing) {
        if (!m_installed && !runtime.errorMessage.isEmpty()) m_status = runtime.errorMessage;
        else if (m_installed && m_status != QStringLiteral("已安装") && m_status != QStringLiteral("操作完成"))
            m_status.clear();
    }
    emit pluginStateChanged();
    emit terminalTabsChanged();
}
bool DeveloperConsoleController::requestTerminalAccess() {
    refreshPlugin();
    if (m_installed) { emit terminalAccessGranted(); return true; }
    emit pluginInstallPromptRequested(m_version, m_pluginDir);
    return false;
}
bool DeveloperConsoleController::installPowerShellPlugin() {
    if (m_installing || m_closed || m_installed) return false;
    m_installing = true;
    m_progress = 0;
    m_status = QStringLiteral("正在安装 PowerShell…");
    m_bridge->invokeAsync(QStringLiteral("install_plugin"), {{QStringLiteral("kind"), QStringLiteral("powershell")}}, this,
        [this](const RustResult &result) {
            if (m_closed) return;
            m_installing = false;
            const auto message = result.ok ? QStringLiteral("已安装") : result.errorMessage;
            m_status = message;
            m_progress = result.ok ? 100 : 0;
            refreshPlugin();
            emit pluginInstallFinished(result.ok, message);
            if (m_installed) emit terminalAccessGranted();
        }, [this] { emit pluginStateChanged(); });
    return true;
}
bool DeveloperConsoleController::cancelPowerShellPluginInstall() {
    if (m_closed || !m_installing) return false;
    const auto r = m_bridge->invoke(QStringLiteral("plugin_cancel_install"),
        {{QStringLiteral("kind"), QStringLiteral("powershell")}});
    if (!r.ok || !r.boolValue()) return false;
    m_status = QStringLiteral("正在取消…");
    emit pluginStateChanged();
    return true;
}
QVariantMap DeveloperConsoleController::tab(const QString &id) const {
    for (const auto &value : m_tabs) if (value.toMap().value(tabIdKey).toString() == id) return value.toMap();
    return {};
}
QVariantMap DeveloperConsoleController::group(const QString &id) const {
    for (const auto &value : m_groups) if (value.toMap().value(groupIdKey).toString() == id) return value.toMap();
    return {};
}
QVariantList DeveloperConsoleController::terminalTabs() const {
    auto tabs = m_tabs;
    for (auto &entry : tabs) {
        auto map = entry.toMap();
        if (map.value(groupIdKey).toString() == m_defaultGroup) {
            map.insert(groupIdKey, QString());
            entry = map;
        }
    }
    return tabs;
}
QVariantList DeveloperConsoleController::terminalTabGroups() const {
    QVariantList groups;
    for (const auto &entry : m_groups)
        if (entry.toMap().value(groupIdKey).toString() != m_defaultGroup) groups.append(entry);
    return groups;
}
bool DeveloperConsoleController::running() const { return tab(m_active).value(runningKey).toBool(); }
void DeveloperConsoleController::refreshTabs() {
    const auto result = m_bridge->invoke(QStringLiteral("terminal_list_tabs"));
    if (!result.ok) return;
    QVariantList groups, tabs;
    QHash<QString, quint64> current;
    QString active;
    for (const auto &entry : result.array()) {
        const auto g = entry.toObject();
        const auto gid = g.value(QStringLiteral("id")).toString();
        bool groupActive = false;
        for (const auto &item : g.value(QStringLiteral("tabs")).toArray()) {
            auto t = item.toObject().toVariantMap();
            const auto tid = t.value(QStringLiteral("id")).toString();
            current.insert(tid, t.value(QStringLiteral("generation")).toULongLong());
            t.insert(tabIdKey, tid);
            t.insert(groupIdKey, gid);
            t.insert(QStringLiteral("hasCustomTitle"), m_customTitles.contains(tid) || (!t.value(titleKey).toString().isEmpty() && t.value(titleKey).toString() != QStringLiteral("PowerShell")));
            if (t.value(titleKey).toString().isEmpty()) t.insert(titleKey, terminalName());
            if (t.value(activeKey).toBool()) { active = tid; groupActive = true; }
            tabs.append(t);
        }
        auto map = g.toVariantMap();
        map.remove(QStringLiteral("tabs"));
        map.insert(groupIdKey, gid);
        map.insert(activeKey, groupActive);
        groups.append(map);
    }
    m_generations.swap(current);
    for (const auto &old : m_tabs) {
        const auto tid = old.toMap().value(tabIdKey).toString();
        if (!m_generations.contains(tid)) {
            m_pendingOutput.remove(tid);
            m_customTitles.remove(tid);
            emit terminalSessionRemoved(tid);
        } else if (current.value(tid) != m_generations.value(tid)) {
            m_pendingOutput.remove(tid);
            emit terminalResetRequested(tid);
        }
    }
    const bool wasRunning = running();
    const auto previousDefault = m_defaultGroup;
    bool defaultExists = false;
    for (const auto &entry : groups) {
        const auto g = entry.toMap();
        if (g.value(groupIdKey).toString() == m_defaultGroup && !g.value(persistentKey, true).toBool()) defaultExists = true;
    }
    if (!defaultExists) {
        m_defaultGroup.clear();
        for (const auto &entry : groups) {
            const auto g = entry.toMap();
            if (!g.value(persistentKey, true).toBool()) {
                m_defaultGroup = g.value(groupIdKey).toString();
                break;
            }
        }
    }
    const bool changed = m_tabs != tabs || m_groups != groups || m_active != active || previousDefault != m_defaultGroup;
    m_tabs = tabs; m_groups = groups; m_active = active;
    if (changed) { emit terminalTabsChanged(); emit outputChanged(); }
    if (wasRunning != running()) emit runningChanged();
}
bool DeveloperConsoleController::mutate(const QString &method, const QJsonObject &args) {
    if (m_closed) return false;
    const auto result = m_bridge->invoke(method, args);
    if (result.ok) refreshTabs();
    else { m_status = result.errorMessage; emit pluginStateChanged(); }
    return result.ok;
}
QString DeveloperConsoleController::newGroup(const QString &title, bool persistent) {
    const auto result = m_bridge->invoke(QStringLiteral("terminal_create_group"), {{titleKey, title},
        {colorKey, QStringLiteral("slate")}, {persistentKey, persistent}});
    if (!result.ok) return {};
    refreshTabs();
    return result.stringValue();
}
QString DeveloperConsoleController::defaultGroup() {
    const auto existing = group(m_defaultGroup);
    if (!existing.isEmpty() && !existing.value(persistentKey, true).toBool()) return m_defaultGroup;
    for (const auto &value : m_groups) {
        const auto g = value.toMap();
        if (!g.value(persistentKey, true).toBool()) {
            m_defaultGroup = g.value(groupIdKey).toString(); return m_defaultGroup;
        }
    }
    m_defaultGroup = newGroup({}, false);
    return m_defaultGroup;
}
bool DeveloperConsoleController::newTab(const QString &groupId, const QString &directory) {
    if (m_closed || groupId.isEmpty()) return false;
    const auto result = m_bridge->invoke(QStringLiteral("terminal_create_tab"), {{groupKey, groupId},
        {QStringLiteral("spec"), QJsonObject{{titleKey, QStringLiteral("PowerShell")}, {QStringLiteral("directory"), directory}, {activeKey, false}}}});
    if (!result.ok) { m_status = result.errorMessage; emit pluginStateChanged(); return false; }
    return activateTerminalTab(result.stringValue());
}
void DeveloperConsoleController::ensureStarted() {
    if (m_closed) return;
    refreshTabs();
    if (m_tabs.isEmpty()) newTab(defaultGroup(), m_initialDir);
    mutate(QStringLiteral("terminal_resume_tabs"));
    if (m_active.isEmpty() && !m_tabs.isEmpty()) {
        auto fallback = m_tabs.first().toMap().value(tabIdKey).toString();
        for (const auto &entry : m_tabs) {
            const auto t = entry.toMap();
            if (!group(t.value(groupIdKey).toString()).value(collapsedKey).toBool()) {
                fallback = t.value(tabIdKey).toString();
                break;
            }
        }
        activateTerminalTab(fallback);
    }
    if (!running() && !m_active.isEmpty()) restart();
}
bool DeveloperConsoleController::openTerminalAtDirectory(const QString &directory) {
    return QFileInfo(directory).isDir() && newTab(defaultGroup(), QDir::cleanPath(directory));
}
void DeveloperConsoleController::openTerminalInDirectory(const QString &cwd) { openTerminalAtDirectory(cwd); }
bool DeveloperConsoleController::createTerminalTab() { return newTab(defaultGroup(), m_initialDir); }
bool DeveloperConsoleController::createTerminalTabInGroup(const QString &groupId) { return newTab(groupId, m_initialDir); }
bool DeveloperConsoleController::activateTerminalTab(const QString &tabId) { return !tabId.isEmpty() && mutate(QStringLiteral("terminal_activate_tab"), {{idKey, tabId}}); }
bool DeveloperConsoleController::activateRelativeTerminalTab(int offset) {
    if (m_tabs.isEmpty()) return false;
    QStringList visible;
    for (const auto &entry : m_tabs) {
        const auto t = entry.toMap();
        const auto id = t.value(tabIdKey).toString();
        if (id == m_active || !group(t.value(groupIdKey).toString()).value(collapsedKey).toBool()) visible.append(id);
    }
    if (visible.isEmpty()) return false;
    const int count = static_cast<int>(visible.size());
    const int index = std::max(0, static_cast<int>(visible.indexOf(m_active)));
    return activateTerminalTab(visible.at(((index + offset) % count + count) % count));
}
bool DeveloperConsoleController::renameTerminalTab(const QString &tabId, const QString &title) {
    if (title.trimmed().isEmpty()) return resetTerminalTabTitle(tabId);
    m_customTitles.insert(tabId);
    if (mutate(QStringLiteral("terminal_rename_tab"), {{idKey, tabId}, {titleKey, title.left(60)}})) return true;
    m_customTitles.remove(tabId); return false;
}
bool DeveloperConsoleController::updateTerminalTitle(const QString &tabId, const QString &title) {
    Q_UNUSED(title);
    // Shell-reported working directories must not replace stable tab names.
    return !tab(tabId).isEmpty();
}
bool DeveloperConsoleController::resetTerminalTabTitle(const QString &tabId) {
    m_customTitles.remove(tabId);
    return mutate(QStringLiteral("terminal_rename_tab"), {{idKey, tabId}, {titleKey, QStringLiteral("PowerShell")}});
}
bool DeveloperConsoleController::closeTerminalTab(const QString &tabId) {
    const bool ok = mutate(QStringLiteral("terminal_close_tab"), {{idKey, tabId}});
    if (ok && m_active.isEmpty() && !m_tabs.isEmpty()) activateTerminalTab(m_tabs.last().toMap().value(tabIdKey).toString());
    pruneGroups(); return ok;
}
bool DeveloperConsoleController::closeOtherTerminalTabs(const QString &tabId) {
    const auto tabs = m_tabs;
    bool ok = true;
    for (const auto &entry : tabs) {
        const auto id = entry.toMap().value(tabIdKey).toString();
        if (id != tabId) ok = closeTerminalTab(id) && ok;
    }
    return ok;
}
bool DeveloperConsoleController::closeTerminalTabsToRight(const QString &tabId) {
    const auto tabs = m_tabs;
    bool found = false, ok = true;
    for (const auto &entry : tabs) {
        const auto id = entry.toMap().value(tabIdKey).toString();
        if (found) ok = closeTerminalTab(id) && ok;
        if (id == tabId) found = true;
    }
    return found && ok;
}
QString DeveloperConsoleController::createTerminalGroup(const QVariantList &tabIds) {
    if (tabIds.isEmpty()) return {};
    const auto id = newGroup(QStringLiteral("未命名分组"));
    if (id.isEmpty()) return {};
    addTabsToTerminalGroup(tabIds, id);
    return id;
}
bool DeveloperConsoleController::addTabsToTerminalGroup(const QVariantList &tabIds, const QString &groupId) {
    if (group(groupId).isEmpty()) return false;
    bool ok = true;
    for (const auto &id : tabIds) {
        ok = mutate(QStringLiteral("terminal_move_tab"), {{idKey, id.toString()}, {groupKey, groupId}, {QStringLiteral("index"), static_cast<int>(m_tabs.size())}}) && ok;
    }
    pruneGroups(); return ok;
}
void DeveloperConsoleController::removeTabsFromTerminalGroups(const QVariantList &tabIds) { addTabsToTerminalGroup(tabIds, defaultGroup()); }
void DeveloperConsoleController::editTerminalGroup(const QString &groupId, const QString &title, const QString &color) {
    mutate(QStringLiteral("terminal_update_group"), {{groupKey, groupId}, {titleKey, title.left(60)}, {colorKey, color}, {collapsedKey, group(groupId).value(collapsedKey).toBool()}});
}
void DeveloperConsoleController::toggleTerminalGroup(const QString &groupId) {
    const auto g = group(groupId);
    mutate(QStringLiteral("terminal_update_group"), {{groupKey, groupId}, {titleKey, g.value(titleKey).toString()}, {colorKey, g.value(colorKey).toString()}, {collapsedKey, !g.value(collapsedKey).toBool()}});
}
void DeveloperConsoleController::ungroupTerminalGroup(const QString &groupId) {
    if (groupId == defaultGroup()) return;
    QVariantList ids;
    for (const auto &entry : m_tabs) if (entry.toMap().value(groupIdKey).toString() == groupId) ids.append(entry.toMap().value(tabIdKey));
    removeTabsFromTerminalGroups(ids);
}
void DeveloperConsoleController::pruneGroups() {
    const auto groups = m_groups;
    for (const auto &entry : groups) {
        const auto id = entry.toMap().value(groupIdKey).toString();
        if (id == m_defaultGroup) continue;
        bool used = false;
        for (const auto &t : m_tabs) if (t.toMap().value(groupIdKey).toString() == id) { used = true; break; }
        if (!used) mutate(QStringLiteral("terminal_close_group"), {{groupKey, id}});
    }
}
bool DeveloperConsoleController::closeTerminalGroup(const QString &groupId) {
    const bool ok = mutate(QStringLiteral("terminal_close_group"), {{groupKey, groupId}});
    if (ok && m_active.isEmpty() && !m_tabs.isEmpty()) activateTerminalTab(m_tabs.first().toMap().value(tabIdKey).toString());
    return ok;
}
bool DeveloperConsoleController::moveTerminalItems(const QVariantList &tabIds, const QString &groupId, const QString &targetTabId, int position, bool groupHeader) {
    const auto target = tab(targetTabId);
    const auto targetGroup = target.value(groupIdKey).toString();
    if (targetGroup.isEmpty()) return false;
    if (!groupId.isEmpty()) {
        if (groupId == targetGroup) return false;
        int index = 0;
        for (const auto &g : m_groups) {
            if (g.toMap().value(groupIdKey).toString() == targetGroup) break;
            ++index;
        }
        for (int i = 0; i < index; ++i) if (m_groups.at(i).toMap().value(groupIdKey).toString() == groupId) { --index; break; }
        return mutate(QStringLiteral("terminal_reorder_group"), {{groupKey, groupId}, {QStringLiteral("index"), index + (position > 0 ? 1 : 0)}});
    }
    if (tabIds.contains(targetTabId)) return false;
    if (position == 0 && targetGroup == m_defaultGroup && !groupHeader) {
        QVariantList ids{targetTabId};
        ids.append(tabIds);
        const auto id = createTerminalGroup(ids);
        if (!id.isEmpty()) emit terminalGroupCreatedByDrop(id);
        return !id.isEmpty();
    }
    int index = 0;
    for (const auto &entry : m_tabs) {
        const auto t = entry.toMap();
        if (t.value(groupIdKey).toString() != targetGroup) continue;
        if (t.value(tabIdKey).toString() == targetTabId) break;
        if (!tabIds.contains(t.value(tabIdKey))) ++index;
    }
    if (position > 0) ++index;
    bool ok = true;
    for (const auto &id : tabIds) ok = mutate(QStringLiteral("terminal_move_tab"), {{idKey, id.toString()}, {groupKey, targetGroup}, {QStringLiteral("index"), index++}}) && ok;
    pruneGroups();
    return ok;
}
bool DeveloperConsoleController::writeInput(const QString &data) { return writeInputToTab(m_active, data); }
bool DeveloperConsoleController::writeInputToTab(const QString &tabId, const QString &data) {
    return !m_closed && !tabId.isEmpty() && m_bridge->invoke(QStringLiteral("terminal_write_input"), {{idKey, tabId}, {QStringLiteral("data"), data}}).ok;
}
void DeveloperConsoleController::resizeTerminal(int columns, int rows) {
    if (m_closed) return;
    for (const auto &entry : m_tabs) {
        const auto terminal = entry.toMap();
        if (!terminal.value(runningKey).toBool()) continue;
        m_bridge->invoke(QStringLiteral("terminal_resize"), {{idKey, terminal.value(tabIdKey).toString()},
            {QStringLiteral("cols"), std::clamp(columns, 2, 65535)}, {QStringLiteral("rows"), std::clamp(rows, 1, 65535)}});
    }
}
void DeveloperConsoleController::terminalReady() {
    m_attached = true;
    for (auto it = m_pendingOutput.cbegin(); it != m_pendingOutput.cend(); ++it) {
        emit terminalResetRequested(it.key());
        emit terminalSnapshotData(it.key(), it.value().snapshot());
    }
}
void DeveloperConsoleController::terminalDetached() { m_attached = false; }
void DeveloperConsoleController::clear() { writeInput(QString(QChar(12))); }
bool DeveloperConsoleController::interrupt() { return writeInput(QString(QChar(3))); }
void DeveloperConsoleController::restart() {
    if (m_active.isEmpty()) return;
    mutate(QStringLiteral("terminal_restart_tab"), {{idKey, m_active}});
}
void DeveloperConsoleController::stop() {
    const auto tabs = m_tabs;
    for (const auto &entry : tabs)
        mutate(QStringLiteral("terminal_close_tab"), {{idKey, entry.toMap().value(tabIdKey).toString()}});
}
void DeveloperConsoleController::shutdown() {
    if (!m_closed && m_installing)
        m_bridge->invoke(QStringLiteral("plugin_cancel_install"),{{QStringLiteral("kind"),QStringLiteral("powershell")}});
    m_closed = true; m_pendingOutput.clear(); m_generations.clear();
}
QString DeveloperConsoleController::formatDroppedPaths(const QVariantList &urls) const {
    QStringList paths;
    for (const auto &value : urls) {
        const auto url = value.toUrl();
        if (!url.isLocalFile()) continue;
        auto path = QDir::toNativeSeparators(url.toLocalFile());
        path.replace(QStringLiteral("'"), QStringLiteral("''"));
        paths.append(QStringLiteral("'") + path + QStringLiteral("'"));
    }
    return paths.isEmpty() ? QString() : QStringLiteral(" ") + paths.join(QLatin1Char(' '));
}
bool DeveloperConsoleController::saveTerminalOption(const QString &key, const QJsonValue &value) {
    const auto result = m_bridge->invoke(QStringLiteral("get_config"));
    if (!result.ok) return false;
    auto config = result.object();
    auto terminal = config.value(QStringLiteral("terminal")).toObject();
    terminal.insert(key, value);
    config.insert(QStringLiteral("terminal"), terminal);
    return m_bridge->invoke(QStringLiteral("save_config"), {{QStringLiteral("config"), config}}).ok;
}
QString DeveloperConsoleController::activeTerminalDirectory() const {
    if (m_active.isEmpty()) return {};
    const auto directory = tab(m_active).value(QStringLiteral("directory")).toString();
    return directory.isEmpty() ? m_initialDir : directory;
}

int DeveloperConsoleController::activeTerminalTabIndex() const {
    if (m_active.isEmpty()) return -1;
    for (int i = 0; i < m_tabs.size(); ++i)
        if (m_tabs.at(i).toMap().value(tabIdKey).toString() == m_active) return i;
    return -1;
}

void DeveloperConsoleController::setTerminalSidebarCollapsed(bool collapsed) {
    if (m_sidebarCollapsed == collapsed) return;
    m_sidebarCollapsed = collapsed;
    emit terminalSidebarCollapsedChanged();
}

void DeveloperConsoleController::toggleTerminalSidebar() {
    setTerminalSidebarCollapsed(!m_sidebarCollapsed);
}

bool DeveloperConsoleController::copyTextToClipboard(const QString &text) const {
    auto *clipboard = QGuiApplication::clipboard();
    if (!clipboard) return false;
    clipboard->setText(text);
    return true;
}

bool DeveloperConsoleController::openDirectoryInExplorer(const QString &directory) const {
    return !directory.trimmed().isEmpty() && QDir(directory).exists()
        && QDesktopServices::openUrl(QUrl::fromLocalFile(directory));
}

void DeveloperConsoleController::setTerminalTabLayout(const QString &layout) {
    if ((layout != QStringLiteral("horizontal") && layout != QStringLiteral("vertical")) || layout == m_layout) return;
    if (saveTerminalOption(QStringLiteral("tab_layout"), layout)) {
        m_layout = layout;
        emit terminalTabLayoutChanged();
        if (layout == QStringLiteral("vertical")) setTerminalSidebarCollapsed(false);
    }
}
void DeveloperConsoleController::setTerminalSidebarWidth(int width) {
    width = std::clamp(width, 140, 360);
    if (width != m_sidebarWidth && saveTerminalOption(QStringLiteral("sidebar_width"), width)) { m_sidebarWidth = width; emit terminalSidebarWidthChanged(); }
}
bool DeveloperConsoleController::setPowerShellHistoryListViewEnabled(bool enabled) {
    if (enabled == m_history) return true;
    if (!saveTerminalOption(QStringLiteral("history_list_view_enabled"), enabled)) return false;
    m_history = enabled; emit powerShellHistoryListViewEnabledChanged(); return true;
}
void DeveloperConsoleController::configureTerminalSyntaxColors(const QVariantMap &colors) {
    Q_UNUSED(colors); // Native terminal owns rendering colors; no corresponding RPC.
}







