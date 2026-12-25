#include "app_controller.h"
#include "android_controller.h"
#include "../platform/scrcpy_window_host.h"
#include "../rust_bridge.h"
#include <QClipboard>
#include <QCursor>
#include <QDir>
#include <QFileDialog>
#include <QFileInfo>
#include <QGuiApplication>
#include <QImage>
#include <QQuickImageProvider>
#include <QRegion>
#include <QRegularExpression>
#include <QScreen>
#include <QUrl>
#include <QTimer>
#include <QUuid>
#include <QWindow>
#include <algorithm>
#include <memory>
#include <mutex>

namespace {
const QString scrcpyToolId = QStringLiteral("preset.android.scrcpy");
QJsonObject toolArg(const QString &id) { return {{QStringLiteral("tool_id"),id}}; }
QString idOf(const QVariant &v) { return v.toMap().value(QStringLiteral("id")).toString(); }
QString titleOf(const QVariantMap &v) { return v.value(QStringLiteral("title")).toString(); }
QVariantMap importError(const QString &message) {
    return {{QStringLiteral("status"),QStringLiteral("error")},{QStringLiteral("message"),message}};
}
QVariantMap menuItem(const QVariantMap &t) {
    return {{QStringLiteral("id"),t.value(QStringLiteral("id"))},
        {QStringLiteral("toolId"),t.value(QStringLiteral("id"))},
        {QStringLiteral("title"),t.value(QStringLiteral("title"))},
        {QStringLiteral("iconName"),t.value(QStringLiteral("presentation")).toMap().value(QStringLiteral("icon"),QStringLiteral("extension"))}};
}
}

// Thread-safe handoff store between the ScrcpyWindowHost and the QML engine's
// image provider, mirroring the video frame store pattern.
struct ScrcpyFrameStore {
    void update(const QImage &frame) {
        const std::lock_guard<std::mutex> lock(mutex);
        current = frame.copy();
    }
    QImage frame() const {
        const std::lock_guard<std::mutex> lock(mutex);
        return current;
    }
private:
    mutable std::mutex mutex;
    QImage current;
};

namespace {
class ScrcpyImageProvider final : public QQuickImageProvider {
public:
    explicit ScrcpyImageProvider(std::shared_ptr<ScrcpyFrameStore> store)
        : QQuickImageProvider(QQuickImageProvider::Image), m_store(std::move(store)) {}
    QImage requestImage(const QString &id, QSize *size, const QSize &requestedSize) override {
        Q_UNUSED(id);
        auto image = m_store->frame();
        if (size) *size = image.size();
        if (!image.isNull() && requestedSize.isValid() && !requestedSize.isEmpty())
            image = image.scaled(requestedSize, Qt::KeepAspectRatio, Qt::SmoothTransformation);
        return image;
    }
private:
    std::shared_ptr<ScrcpyFrameStore> m_store;
};
}
AppController::AppController(RustBridge *bridge, AndroidController *androidController,
    ScrcpyDisplayController *scrcpyDisplayController, QObject *parent)
    : QObject(parent), m_bridge(bridge), m_android(androidController), m_scrcpy(scrcpyDisplayController),
      m_projection(new ScrcpyWindowHost(this)), m_scrcpyStore(std::make_shared<ScrcpyFrameStore>()),
      m_model(new ToolListModel(this)) {
    m_parameterFlushTimer = new QTimer(this);
    m_parameterFlushTimer->setSingleShot(true);
    m_parameterFlushTimer->setInterval(300);
    connect(m_parameterFlushTimer, &QTimer::timeout, this, [this] { flushPendingParameterValues(); });
    connect(scrcpyDisplayController, &ScrcpyDisplayController::displayRequested, this,
            [this](const QString &serial, int displayId) { requestProjection({serial, displayId}); });
    connect(scrcpyDisplayController, &ScrcpyDisplayController::projectionDeviceLost, this, [this] {
        if (runningFor(scrcpyToolId)) requestProjection({});
    });
    connect(scrcpyDisplayController, &ScrcpyDisplayController::changed, this, [this] {
        m_projection->setFallbackVideoSize(m_scrcpy->selectedDisplayResolution());
    });
    m_projection->setFallbackVideoSize(m_scrcpy->selectedDisplayResolution());
    connect(m_projection, &ScrcpyWindowHost::embedded, this, [this] {
        if (!m_applyingProjection) m_scrcpy->projectionEmbedded();
    });
    connect(m_projection, &ScrcpyWindowHost::backingFrameChanged, this, [this] {
        m_scrcpyStore->update(m_projection->backingFrame());
        emit scrcpyBackingChanged();
    });
    connect(m_projection, &ScrcpyWindowHost::videoSizeChanged, this, [this] {
        emit scrcpyVideoSizeChanged();
    });
    connect(m_projection, &ScrcpyWindowHost::embeddingFailed, this,
            [this](quint32 pid, const QString &title, const QString &message) {
        m_projectionError = message;
        setToolStatus(scrcpyToolId, message);
        appendToolConsoleMessage(scrcpyToolId, message + QLatin1Char('\n'));
        m_bridge->invokeAsync(QStringLiteral("stop_scrcpy_window_session"),
            {{QStringLiteral("pid"), static_cast<qint64>(pid)}, {QStringLiteral("title"), title}},
            this, [this](const RustResult &result) {
                if (!result.ok) appendToolConsoleMessage(scrcpyToolId, result.errorMessage + QLatin1Char('\n'));
            });
    });
    connect(bridge,&RustBridge::consoleDeltaReceived,this,
        [this](const QString &id,bool reset,qsizetype trimmedCount,const QVector<RustConsoleLine> &lines) {
            applyConsoleDelta(id,reset,trimmedCount,lines);
        });
    connect(bridge,&RustBridge::pluginStatusChanged,this,[this](const QString &plugin,bool busy,const QString &status) {
        if (plugin!=QStringLiteral("python")) return;
        m_pythonBusy=busy;
        if (m_pythonInstalling) emit pythonDependencyInstallStatus(status);
        emit pythonDoctorStateChanged();
    });
    connect(bridge,&RustBridge::appEventReceived,this,[this](const QString &type,const QJsonValue &payload) {
        const auto p=payload.toObject();
        const auto id=p.value(QStringLiteral("tool_id")).toString();
        if (type==QStringLiteral("console_delta")) applyConsoleDelta(p);
        else if (type==QStringLiteral("launcher_state_changed")) refreshCards();
        else if (type==QStringLiteral("execution_state_changed")) {
            const bool active=p.value(QStringLiteral("running")).toBool();
            // A switch emits an exit for the old process. Only the current session
            // can tell us whether the replacement exited before its window appeared.
            if (id == scrcpyToolId && !m_applyingProjection && refreshScrcpyWindowSession() != active)
                return;
            const bool runningBefore = m_running.contains(id);
            if (active) m_running.insert(id); else m_running.remove(id);
            if (m_running.contains(id) != runningBefore) emit runningToolsChanged();
            updateRunningIndicators();
            auto status=p.value(QStringLiteral("status")).toString();
            if (status==QStringLiteral("running")) status=QStringLiteral("运行中");
            else if (status==QStringLiteral("completed")) status=QStringLiteral("执行成功");
            else if (status==QStringLiteral("failed")) status=QStringLiteral("执行失败");
            else if (status.isEmpty()) status=active?QStringLiteral("运行中"):
                (p.value(QStringLiteral("exit_code")).toInt()==0?QStringLiteral("执行成功"):QStringLiteral("执行失败"));
            if (id == scrcpyToolId) {
                if (active) {
                    if (m_applyingProjection) refreshScrcpyWindowSession();
                } else {
                    if (!m_applyingProjection) handleProjectionFailure();
                    if (!m_projectionError.isEmpty()) status = m_projectionError;
                }
            }
            setToolStatus(id,status);
            if (id==scrcpyToolId) emit scrcpyRunningChanged();
            if (id==m_selected) emit runningChanged();
            refreshMetadata(); emit toolUsageChanged(id);
        } else if (type==QStringLiteral("execution_capacity_requested")) {
            const auto victim=p.value(QStringLiteral("victim_tool_id")).toString();
            m_pendingReplacementId=p.value(QStringLiteral("requested_tool_id")).toString();
            emit executionCapacityRequested(p.value(QStringLiteral("victim_title")).toString(titleOf(toolData(victim))),
                                            titleOf(toolData(m_pendingReplacementId)));
        }
    });
    const auto config=bridge->invoke(QStringLiteral("get_config")).object();
    m_section=config.value(QStringLiteral("appearance")).toObject().value(QStringLiteral("last_section")).toString(QStringLiteral("custom"));
    reloadTools();
    refreshCards();
    loadConsole(QString());
    if (m_model->count()>0) selectTool(m_model->data(m_model->index(0),ToolListModel::IdRole).toString());
    m_ready=true;
}
AppController::~AppController() { flushPendingParameterValues(); }

QVariantMap AppController::parameterValuesFor(const QString &toolId) {
    if (!m_parameterValues.contains(toolId) && m_raw.contains(toolId)) {
        const auto r = m_bridge->invoke(QStringLiteral("get_parameter_values"), toolArg(toolId));
        if (r.ok) m_parameterValues.insert(toolId, r.object().toVariantMap());
    }
    return m_parameterValues.value(toolId);
}
void AppController::refreshParameterValues(const QString &toolId) {
    if (toolId.isEmpty() || m_pendingParameterUpdates.contains(toolId)) return;
    m_parameterValues.remove(toolId);
    parameterValuesFor(toolId);
    emit toolParameterValuesChanged(toolId);
}
void AppController::setParameterValueFor(const QString &toolId, const QString &id, const QVariant &value, bool immediate) {
    if (!m_raw.contains(toolId)) return;
    parameterValuesFor(toolId);
    if (m_parameterValues.value(toolId).contains(id) && m_parameterValues.value(toolId).value(id) == value) {
        if (immediate) flushPendingParameterValues(toolId);
        return;
    }
    m_parameterValues[toolId][id] = value;
    m_pendingParameterUpdates[toolId][id] = value;
    emit toolParameterValuesChanged(toolId);
    if (immediate) flushPendingParameterValues(toolId);
    else m_parameterFlushTimer->start();
}
void AppController::flushPendingParameterValues(const QString &toolId) {
    const auto ids = toolId.isEmpty() ? m_pendingParameterUpdates.keys() : QStringList{toolId};
    for (const auto &id : ids) {
        const auto pending = m_pendingParameterUpdates.take(id);
        if (pending.isEmpty()) continue;
        auto args = toolArg(id);
        args.insert(QStringLiteral("values"), QJsonObject::fromVariantMap(pending));
        const auto r = m_bridge->invoke(QStringLiteral("set_parameter_values"), args);
        if (r.ok) {
            if (!m_pendingParameterUpdates.contains(id)) {
                const auto values = r.object().toVariantMap();
                if (m_parameterValues.value(id) != values) {
                    m_parameterValues[id] = values;
                    emit toolParameterValuesChanged(id);
                }
            }
        } else {
            auto &retry = m_pendingParameterUpdates[id];
            for (auto it = pending.cbegin(); it != pending.cend(); ++it)
                if (!retry.contains(it.key())) retry.insert(it.key(), it.value());
            setToolStatus(id, r.errorMessage);
        }
    }
    if (m_pendingParameterUpdates.isEmpty()) m_parameterFlushTimer->stop();
}
bool AppController::resetParameterValueFor(const QString &toolId, const QString &id) {
    if (m_pendingParameterUpdates.contains(toolId)) {
        m_pendingParameterUpdates[toolId].remove(id);
        if (m_pendingParameterUpdates.value(toolId).isEmpty()) m_pendingParameterUpdates.remove(toolId);
    }
    flushPendingParameterValues(toolId);
    auto args = toolArg(toolId);
    args.insert(QStringLiteral("parameter_id"), id);
    const auto r = m_bridge->invoke(QStringLiteral("reset_parameter_values"), args);
    if (!r.ok) { setToolStatus(toolId, r.errorMessage); return false; }
    m_parameterValues[toolId] = r.object().toVariantMap();
    const auto pending = m_pendingParameterUpdates.value(toolId);
    for (auto it = pending.cbegin(); it != pending.cend(); ++it) m_parameterValues[toolId][it.key()] = it.value();
    emit toolParameterValuesChanged(toolId);
    return true;
}
bool AppController::resetParameterValuesFor(const QString &toolId) {
    const auto r = m_bridge->invoke(QStringLiteral("reset_parameter_values"), toolArg(toolId));
    if (!r.ok) { setToolStatus(toolId, r.errorMessage); return false; }
    m_pendingParameterUpdates.remove(toolId);
    if (m_pendingParameterUpdates.isEmpty()) m_parameterFlushTimer->stop();
    m_parameterValues[toolId] = r.object().toVariantMap();
    emit toolParameterValuesChanged(toolId);
    return true;
}

QString AppController::sectionTitle() const {
    return m_section==QStringLiteral("preset")?QStringLiteral("预设功能"):QStringLiteral("客制脚本");
}
void AppController::refreshMetadata() {
    const auto r=m_bridge->invoke(QStringLiteral("get_config"));
    if (!r.ok) return;
    const auto metadata = r.object().value(QStringLiteral("custom_tools")).toObject();
    const auto sort = metadata.value(QStringLiteral("sort_mode")).toString(QStringLiteral("added_time"));
    // Keep the shared snapshot in Rust's order, including name/id tie breaks.
    // A run emits both start and finish events but only increments usage once.
    if (sort != m_sort || (sort == QStringLiteral("usage")
            && metadata.value(QStringLiteral("usage_count")) != m_metadata.value(QStringLiteral("usage_count")))) {
        reloadToolData(false);
        return;
    }
    const bool recentChanged = metadata.value(QStringLiteral("recent_tools")) != m_metadata.value(QStringLiteral("recent_tools"));
    m_metadata = metadata;
    if (recentChanged) emit recentToolsChanged();
}
void AppController::reloadTools() {
    reloadToolData(true);
}
void AppController::reloadToolData(bool resetSelection) {
    flushPendingParameterValues();
    const auto oldRaw = m_raw;
    // One batched catalog query replaces the get_config + list_tools +
    // running_tools round trips and the per-tool analyze_tool_adb /
    // get_parameter_values loop.
    QStringList parameterToolIds = m_parameterValues.keys();
    if (!m_selected.isEmpty() && !parameterToolIds.contains(m_selected))
        parameterToolIds.append(m_selected);
    QJsonObject catalogArgs;
    if (!parameterToolIds.isEmpty())
        catalogArgs.insert(QStringLiteral("parameter_tool_ids"),QJsonArray::fromStringList(parameterToolIds));
    const auto r=m_bridge->invoke(QStringLiteral("get_tool_catalog"),catalogArgs);
    if (!r.ok) { setToolStatus(m_selected,r.errorMessage); return; }
    const auto catalog=r.object();
    m_metadata=catalog.value(QStringLiteral("custom_tools")).toObject();
    const auto sort=m_metadata.value(QStringLiteral("sort_mode")).toString(QStringLiteral("added_time"));
    if (m_sort!=sort) { m_sort=sort; emit toolSortModeChanged(); }
    m_tools.clear(); m_raw.clear(); m_data.clear();
    for (const auto &item:catalog.value(QStringLiteral("tools")).toArray()) {
        auto raw=item.toObject();
        const auto adb=raw.value(QStringLiteral("adb_analysis")).toObject();
        raw.remove(QStringLiteral("adb_analysis")); // m_raw stays a pure ToolDefinition.
        const auto id=raw.value(QStringLiteral("id")).toString();
        m_raw.insert(id,raw);
        auto t=raw;
        t.insert(QStringLiteral("workspace"),id==QStringLiteral("preset.android.scrcpy")?QStringLiteral("scrcpy"):
            (raw.value(QStringLiteral("section")).toString()==QStringLiteral("preset")?QStringLiteral("preset"):QStringLiteral("command")));
        const bool uses=adb.value(QStringLiteral("uses_adb")).toBool();
        t.insert(QStringLiteral("uses_android_device"),uses);
        t.insert(QStringLiteral("requires_android_device"),adb.value(QStringLiteral("needs_device")).toBool());
        t.insert(QStringLiteral("android_explicit_target"),adb.value(QStringLiteral("explicit_target")).toBool());
        t.insert(QStringLiteral("android_detection_reason"),adb.value(QStringLiteral("reason")).toString());
        QJsonArray parameters;
        for (const auto &entry:raw.value(QStringLiteral("parameters")).toArray()) {
            auto parameter=entry.toObject();
            if (parameter.value(QStringLiteral("kind")).toString()==QStringLiteral("android_device")) {
                if (uses) continue;
                parameter.insert(QStringLiteral("kind"),QStringLiteral("text"));
            }
            parameters.append(parameter);
        }
        t.insert(QStringLiteral("parameters"),parameters);
        const auto data=QJsonValue(t).toVariant().toMap();
        m_tools.append(data); m_data.insert(id,data);
    }
    const auto runningBefore=m_running;
    m_running.clear();
    for (const auto &v:catalog.value(QStringLiteral("running_tools")).toArray()) m_running.insert(v.toString());
    if (m_running!=runningBefore) emit runningToolsChanged();
    if (!m_raw.contains(m_selected)) { m_selected.clear(); resetSelection=true; }
    for (auto it=m_console.begin();it!=m_console.end();) {
        if (!it.key().isEmpty() && !m_raw.contains(it.key())) it=m_console.erase(it); else ++it;
    }
    // Batched effective parameter values for every cached (or selected) tool.
    const auto parameterValues=catalog.value(QStringLiteral("parameter_values")).toObject();
    for (const auto &id : parameterToolIds) {
        if (!m_raw.contains(id)) {
            m_parameterValues.remove(id);
            m_pendingParameterUpdates.remove(id);
        } else if ((id == m_selected || oldRaw.value(id) != m_raw.value(id))
                   && !m_pendingParameterUpdates.contains(id)) {
            if (!parameterValues.contains(id)) continue; // Skipped by Rust, keep the cache.
            const auto values=parameterValues.value(id).toObject().toVariantMap();
            if (m_parameterValues.value(id) != values) {
                m_parameterValues[id]=values;
                emit toolParameterValuesChanged(id);
            }
        }
    }
    if (!m_selected.isEmpty()) loadConsole(m_selected);
    refreshModel();
    if (resetSelection) selectionChanged(); else emit selectedToolDataChanged();
    emit toolsChanged(); emit customToolsChanged(); emit recentToolsChanged();
}
void AppController::refreshModel() {
    QVariantList sectionTools;
    for (const auto &v:m_tools) if (v.toMap().value(QStringLiteral("section")).toString()==m_section) sectionTools.append(v);
    m_model->setTools(sectionTools);
    const auto query=m_queries.value(m_section);
    if (!query.trimmed().isEmpty()) {
        const auto result=m_bridge->invoke(QStringLiteral("list_tools"),{{QStringLiteral("query"),query},
            {QStringLiteral("mode"),m_sort},{QStringLiteral("section"),m_section}});
        if (result.ok) {
            QVariantList filtered;
            for (const auto &v:result.array()) filtered.append(toolData(v.toObject().value(QStringLiteral("id")).toString()));
            m_model->setVisibleTools(filtered);
        }
    }
    m_model->setSelectedToolId(m_selected);
    updateRunningIndicators();
}
void AppController::navigate(const QString &section) {
    flushPendingParameterValues();
    if (section==m_section || (section!=QStringLiteral("custom") && section!=QStringLiteral("preset"))) return;
    m_selections[m_section]=m_selected;
    m_section=section; m_selected=m_selections.value(section);
    if (!m_raw.contains(m_selected)) m_selected.clear();
    refreshModel();
    if (m_selected.isEmpty() && m_model->count()) m_selected=m_model->data(m_model->index(0),ToolListModel::IdRole).toString();
    m_model->setSelectedToolId(m_selected); loadConsole(m_selected);
    emit sectionChanged(); emit sectionTitleChanged(); selectionChanged();
}
void AppController::selectTool(const QString &id) {
    if (!m_raw.contains(id)) return;
    const auto target=m_raw.value(id).value(QStringLiteral("section")).toString();
    if (target != m_section) {
        // Enter the requested workspace directly, without showing the last
        // selection (which may have a live native projection) in between.
        m_selections[target] = id;
        navigate(target);
        return;
    }
    flushPendingParameterValues();
    m_selected=id; m_selections[m_section]=id;
    m_model->setSelectedToolId(id); loadConsole(id); selectionChanged();
}
void AppController::clearToolSelection() {
    flushPendingParameterValues();
    m_selected.clear(); m_model->setSelectedToolId({}); selectionChanged();
}
void AppController::selectionChanged() {
    emit selectedToolDataChanged(); emit selectedToolChanged(); emit runningChanged();
    emit statusTextChanged(); emit consoleTextChanged();
}
QVariantMap AppController::toolData(const QString &id) const { return m_data.value(id); }
QVariantList AppController::customToolsSnapshot() const {
    QVariantList result;
    for (const auto &v : m_tools)
        if (v.toMap().value(QStringLiteral("section")).toString() == QStringLiteral("custom"))
            result.append(v);
    return result;
}
bool AppController::isCustomScript(const QString &id) const {
    const auto t=m_raw.value(id);
    return t.value(QStringLiteral("section")).toString()==QStringLiteral("custom") &&
        t.value(QStringLiteral("executor")).toObject().value(QStringLiteral("kind")).toString()!=QStringLiteral("internal");
}
QVariantList AppController::presetNavigationItems() const {
    QVariantList result;
    for (const auto &v : m_tools) {
        const auto tool = v.toMap();
        if (tool.value(QStringLiteral("section")).toString() == QStringLiteral("preset"))
            result.append(menuItem(tool));
    }
    return result;
}
QVariantList AppController::presetMenuItems() const {
    auto result = presetNavigationItems();
    result.removeIf([](const QVariant &item) { return idOf(item) == scrcpyToolId; });
    return result;
}
QVariantList AppController::recentMenuItems() const {
    QVariantList result;
    for (const auto &v:m_metadata.value(QStringLiteral("recent_tools")).toArray())
        if (isCustomScript(v.toString())) result.append(menuItem(toolData(v.toString())));
    return result;
}
void AppController::openRecentToolFromTray(const QString &id) {
    // Recent custom scripts open in the command palette, selected to the tool.
    if (isCustomScript(id)) emit paletteToolRequested(id);
}
void AppController::openPresetToolFromTray(const QString &id) {
    // The shell decides how to present the requested preset tool.
    if (m_raw.contains(id)) emit presetToolFromTrayRequested(id);
}
void AppController::ensureToolConsoleLoaded(const QString &toolId) {
    if (!toolId.isEmpty()) loadConsole(toolId);
}
void AppController::refreshCards() {
    const auto result=m_bridge->invoke(QStringLiteral("launcher_get_state"));
    if (!result.ok) return;
    QSet<QString> cards;
    const auto state=result.object();
    for (const auto &v:state.value(QStringLiteral("open_cards")).toArray()) cards.insert(v.toString());
    if (cards!=m_cards) { m_cards=cards; emit openCardIdsChanged(); }
}
void AppController::setCardOpen(const QString &id,bool open) {
    if (id.isEmpty()) return;
    const auto result=m_bridge->invoke(open?QStringLiteral("launcher_open_card"):QStringLiteral("launcher_close_card"),toolArg(id));
    if (result.ok) refreshCards(); else setToolStatus(id,result.errorMessage);
}
QObject *AppController::createToolSession(const QString &id) {
    if (!m_raw.contains(id)) return nullptr;
    loadConsole(id); return new ToolSessionController(this,id);
}
QString AppController::toolSortModeLabel() const {
    if (m_sort==QStringLiteral("name")) return QStringLiteral("按名称");
    if (m_sort==QStringLiteral("usage")) return QStringLiteral("按使用频率");
    if (m_sort==QStringLiteral("custom")) return QStringLiteral("自定义排序");
    return QStringLiteral("按添加时间");
}
bool AppController::setToolSortMode(const QString &mode) {
    const auto r=m_bridge->invoke(QStringLiteral("set_tool_sort_mode"),{{QStringLiteral("mode"),mode}});
    if (!r.ok) { setToolStatus(m_selected,r.errorMessage); return false; }
    reloadTools(); return true;
}
void AppController::setSectionSearchQuery(const QString &section,const QString &query) {
    if (m_queries.value(section)==query) return;
    m_queries[section]=query; if (section==m_section) refreshModel(); emit toolSearchQueryChanged();
}
bool AppController::moveTool(const QString &id,int index) {
    QStringList ids;
    for (const auto &v:m_tools) if (isCustomScript(idOf(v))) ids.append(idOf(v));
    if (!ids.removeOne(id)) return false;
    ids.insert(qBound(0,index,static_cast<int>(ids.size())),id);
    const auto r=m_bridge->invoke(QStringLiteral("reorder_custom_tools"),{{QStringLiteral("ids"),QJsonArray::fromStringList(ids)}});
    if (r.ok) reloadTools();
    return r.ok;
}
bool AppController::moveToolRelative(const QString &id,const QString &anchor,bool after) {
    if (id==anchor) return true;
    QStringList ids;
    for (const auto &v:m_tools) if (isCustomScript(idOf(v)) && idOf(v)!=id) ids.append(idOf(v));
    const auto index=ids.indexOf(anchor);
    return index>=0 && moveTool(id,static_cast<int>(index)+(after?1:0));
}
void AppController::setToolStatus(const QString &id,const QString &status) {
    m_status[id]=status; emit toolStatusChanged(id);
    if (id==m_selected) emit statusTextChanged();
}
QString AppController::statusFor(const QString &id) const {
    return m_status.value(id,runningFor(id)?QStringLiteral("运行中"):QStringLiteral("就绪"));
}
int AppController::usageFor(const QString &id) const {
    return m_metadata.value(QStringLiteral("usage_count")).toObject().value(id).toInt();
}
QString AppController::fillAndroidDeviceParameters(const QString &toolId, QJsonObject &inputs) const {
    if (!m_android || !toolData(toolId).value(QStringLiteral("uses_android_device")).toBool())
        return {};
    const auto serial = m_android->availableDeviceForTool(toolId);
    if (!serial.isEmpty()) {
        for (const auto &entry : m_raw.value(toolId).value(QStringLiteral("parameters")).toArray()) {
            const auto parameter = entry.toObject();
            if (parameter.value(QStringLiteral("kind")).toString() == QStringLiteral("android_device"))
                inputs.insert(parameter.value(QStringLiteral("id")).toString(), serial);
        }
    }
    return serial;
}
bool AppController::runTool(const QString &id, const QVariantMap &values, quint32 expectedRevision) {
    flushPendingParameterValues(id);
    if (!m_raw.contains(id)) return false;
    if (id == scrcpyToolId) {
        auto *displays = m_scrcpy;
        if (!displays || !displays->deviceAvailable()) {
            setToolStatus(id, QStringLiteral("等待 Android 设备"));
            return false;
        }
        requestProjection({displays->deviceSerial(), displays->selectedDisplayId()});
        return true;
    }
    auto args=QJsonObject::fromVariantMap(values);
    args.remove(QStringLiteral("__android_device__"));
    const auto serial = fillAndroidDeviceParameters(id, args);
    if (serial.isEmpty() && toolData(id).value(QStringLiteral("requires_android_device")).toBool()) {
        setToolStatus(id,QStringLiteral("等待 Android 设备"));
        return false;
    }
    if (!serial.isEmpty())
        args.insert(QStringLiteral("__android_device__"), serial);
    auto rpc=toolArg(id); rpc.insert(QStringLiteral("values"),args);
    if (expectedRevision)
        rpc.insert(QStringLiteral("expected_revision"), static_cast<qint64>(expectedRevision));
    const auto r=m_bridge->invoke(QStringLiteral("run_tool"),rpc);
    if (!r.ok) { setToolStatus(id,r.errorMessage); return false; }
    const auto decision=r.object().value(QStringLiteral("decision")).toString();
    return decision==QStringLiteral("start") || decision==QStringLiteral("start_scrcpy") || decision==QStringLiteral("replace");
}
void AppController::stopTool(const QString &id) {
    if (id.isEmpty()) return;
    if (id == scrcpyToolId) {
        requestProjection({});
        return;
    }
    m_bridge->invokeAsync(QStringLiteral("stop_tool"),toolArg(id),this,[this,id](const RustResult &r){
        if (!r.ok) setToolStatus(id,r.errorMessage);
    });
}
bool AppController::runningFor(const QString &id) const {
    return m_running.contains(id) || (id == scrcpyToolId && m_applyingProjection);
}
void AppController::updateRunningIndicators() {
    auto running = m_running;
    if (m_applyingProjection) running.insert(scrcpyToolId);
    m_model->setRunningToolIds(running);
}
void AppController::requestProjection(ProjectionRequest request, bool restoring) {
    m_projectionError.clear();
    if (request.serial.isEmpty()) m_scrcpy->projectionStopped();
    else {
        if (!restoring) m_scrcpy->beginProjection();
        m_scrcpy->refreshDisplays();
    }
    if (m_applyingProjection) {
        // While scrcpy exits, keep the last selection or explicit stop.
        m_queuedProjection = request;
        return;
    }
    m_applyingProjection = true;
    updateRunningIndicators();
    emit scrcpyRunningChanged();
    if (m_selected == scrcpyToolId) emit runningChanged();
    dispatchProjection(request);
}
void AppController::handleProjectionFailure() {
    if (m_scrcpy->restorePreviousSelection()) {
        // Rust reuses the existing process if validation failed before it was stopped.
        requestProjection({m_scrcpy->deviceSerial(), m_scrcpy->selectedDisplayId()}, true);
    } else {
        m_scrcpy->projectionStopped();
    }
}
void AppController::dispatchProjection(ProjectionRequest request) {
    const bool stop = request.serial.isEmpty();
    const auto method = stop ? QStringLiteral("stop_tool") : QStringLiteral("project_scrcpy_display");
    const auto args = stop ? toolArg(scrcpyToolId) : QJsonObject{
        {QStringLiteral("serial"), request.serial}, {QStringLiteral("display_id"), request.displayId}};
    m_bridge->invokeAsync(method, args, this, [this, stop](const RustResult &result) {
        if (m_queuedProjection) {
            auto next = *m_queuedProjection;
            m_queuedProjection.reset();
            dispatchProjection(next);
            return;
        }
        m_applyingProjection = false;
        if (!result.ok) {
            m_projectionError = result.errorMessage;
            setToolStatus(scrcpyToolId, result.errorMessage);
            appendToolConsoleMessage(scrcpyToolId, result.errorMessage + QLatin1Char('\n'));
        }
        const bool active = refreshScrcpyWindowSession();
        const bool runningBefore = m_running.contains(scrcpyToolId);
        if (active) m_running.insert(scrcpyToolId);
        else m_running.remove(scrcpyToolId);
        if (m_running.contains(scrcpyToolId) != runningBefore) emit runningToolsChanged();
        if (!stop && (!result.ok || !active)) handleProjectionFailure();
        else if (active && m_projection->isEmbedded()) m_scrcpy->projectionEmbedded();
        updateRunningIndicators();
        emit scrcpyRunningChanged();
        if (m_selected == scrcpyToolId) emit runningChanged();
    });
}
void AppController::confirmExecutionReplacement() {
    const auto requested = m_pendingReplacementId;
    m_pendingReplacementId.clear();
    const auto result = m_bridge->invoke(QStringLiteral("confirm_replacement"));
    if (result.ok) return;
    auto message = result.errorMessage;
    if (result.errorCode == QStringLiteral("conflict"))
        message = QStringLiteral("脚本已变更，请重新确认运行。");
    else if (result.errorCode == QStringLiteral("not_found"))
        message = QStringLiteral("脚本或替换请求已失效，已取消替换。");
    if (m_raw.contains(requested)) setToolStatus(requested, message);
    emit executionReplacementFailed(message);
}
void AppController::cancelExecutionReplacement() {
    m_pendingReplacementId.clear();
    m_bridge->invoke(QStringLiteral("cancel_replacement"));
}
namespace {
QVector<RustConsoleLine> consoleLines(const QJsonArray &array) {
    QVector<RustConsoleLine> lines;
    lines.reserve(array.size());
    for (const auto &entry : array) {
        const auto object = entry.toObject();
        lines.append(RustConsoleLine{object.value(QStringLiteral("seq")).toInteger(-1),
                                     object.value(QStringLiteral("text")).toString()});
    }
    return lines;
}
}

// A partial local row cannot be removed using the QML whole-line trim count.
bool AppController::appendLine(Console &c,const QString &line,std::optional<qint64> localAfter) {
    c.lines.push_back({line,localAfter}); c.characters+=line.size();
    bool evictedFragment = false;
    while (c.lines.size()>10000 || c.characters>200000) {
        c.characters-=c.lines.front().text.size();
        if (!c.lines.front().localAfter) ++c.locallyEvicted;
        evictedFragment |= !c.lines.front().text.endsWith(QLatin1Char('\n'));
        c.lines.pop_front();
        c.cacheDirty = true;
    }
    // While the cached text is clean it equals the concatenation of the lines:
    // append in O(delta). Any head eviction invalidates that equality and the
    // next consoleFor() rebuilds once from the deque.
    if (!c.cacheDirty) c.cachedText+=line;
    return evictedFragment;
}
void AppController::replaceConsoleSnapshot(Console &c,const QVector<RustConsoleLine> &lines) {
    // An empty reset is a clear. With no overlap the old generation has been
    // cleared or has fallen out of the Rust ring, including its local messages.
    const bool preserve = !lines.isEmpty() && !c.lines.empty() &&
        (c.lastSeq < 0 || std::any_of(lines.cbegin(), lines.cend(),
            [&c](const RustConsoleLine &line) { return line.seq == c.lastSeq; }));
    Console next;
    auto old = preserve ? c.lines.cbegin() : c.lines.cend();
    const auto appendLocals = [&](std::optional<qint64> before) {
        while (old != c.lines.cend()) {
            if (old->localAfter) {
                if (before && *old->localAfter >= *before) break;
                appendLine(next, old->text, old->localAfter);
            }
            ++old;
        }
    };
    for (const auto &line : lines) {
        appendLocals(line.seq);
        appendLine(next, line.text + QLatin1Char('\n'));
        next.lastSeq = line.seq;
    }
    appendLocals(std::nullopt);
    c = std::move(next);
}
void AppController::loadConsole(const QString &id) {
    if (m_console.contains(id)) return;
    const auto r=m_bridge->invoke(QStringLiteral("get_console_snapshot"),toolArg(id));
    if (!r.ok) return;
    replaceConsoleSnapshot(m_console[id],consoleLines(r.array()));
}
void AppController::applyConsoleDelta(const QString &id,bool reset,qsizetype trimmedCount,const QVector<RustConsoleLine> &lines) {
    if (id == scrcpyToolId) {
        for (const auto &line : lines)
            m_projection->observeOutput(line.text + QLatin1Char('\n'));
    }
    if (reset) {
        replaceConsoleSnapshot(m_console[id],lines);
        publishConsoleDelta(id,true,0,0);
        return;
    }
    if (!m_console.contains(id)) {
        loadConsole(id);
        if (m_console.contains(id)) {
            // Lazy initialization: hand late listeners the full snapshot text.
            publishConsoleDelta(id,true,0,0);
            return;
        }
    }
    auto &c=m_console[id];
    if (!lines.isEmpty() && lines.last().seq<=c.lastSeq) return;
    qsizetype trim=trimmedCount;
    // A coalesced delta can straddle a snapshot we already applied: its first
    // lines repeat seqs already in `c`, while `trimmed_count` accounts for all
    // backend evictions since the delta base. Prefer Rust's authoritative
    // snapshot; for synthetic/injected deltas discount the already-present
    // prefix so those lines are not trimmed twice.
    const bool partialOverlap = trimmedCount > 0 && !lines.isEmpty()
        && lines.first().seq <= c.lastSeq;
    if (partialOverlap) {
        const auto snapshot = m_bridge->invoke(QStringLiteral("get_console_snapshot"), toolArg(id));
        if (snapshot.ok) {
            const auto array = snapshot.array();
            if (!array.isEmpty()
                && array.last().toObject().value(QStringLiteral("seq")).toInteger(-1) >= lines.last().seq) {
                replaceConsoleSnapshot(c,consoleLines(array));
                publishConsoleDelta(id,true,0,0);
                return;
            }
        }
        qsizetype skipped = 0;
        for (const auto &line : lines) {
            if (line.seq <= c.lastSeq) ++skipped;
        }
        trim = qMax<qsizetype>(0, trim - skipped);
    }
    const auto alreadyEvicted=qMin(trim,c.locallyEvicted);
    trim-=alreadyEvicted; c.locallyEvicted-=alreadyEvicted;
    const auto previousCount=static_cast<qsizetype>(c.lines.size());
    // Rust trims backend lines, never a UI-only message.
    while (trim>0 && !c.lines.empty()) {
        const auto &line=c.lines.front();
        if (!line.localAfter) --trim;
        reset |= !line.text.endsWith(QLatin1Char('\n'));
        c.characters-=line.text.size(); c.lines.pop_front();
        c.cacheDirty=true;
    }
    qsizetype accepted=0;
    for (const auto &line : lines) {
        if (line.seq<=c.lastSeq) continue;
        const auto text=line.text+QLatin1Char('\n');
        reset |= appendLine(c,text); ++accepted; c.lastSeq=line.seq;
    }
    publishConsoleDelta(id,reset,previousCount,accepted);
}
void AppController::publishConsoleDelta(const QString &id,bool reset,qsizetype previousCount,qsizetype accepted) {
    // A single batch can overflow either cap by itself. Listeners can only trim
    // old lines, so append just the surviving tail of the accepted batch.
    const auto &c = *m_console.constFind(id);
    QString appendedChunk;
    int trimmed = 0;
    if (reset) {
        appendedChunk = consoleFor(id);
    } else {
        const auto keptOld=qMax(qsizetype(0),static_cast<qsizetype>(c.lines.size())-accepted);
        trimmed = static_cast<int>(previousCount-keptOld);
        for (auto it=c.lines.cbegin()+keptOld; it!=c.lines.cend(); ++it)
            appendedChunk+=it->text;
    }
    emit toolConsoleDelta(id,reset,trimmed,appendedChunk);
    if (!m_selected.isEmpty() && id==m_selected) emit consoleDelta(reset,trimmed,appendedChunk);
    emit toolConsoleChanged(id); if (!m_selected.isEmpty() && id==m_selected) emit consoleTextChanged();
}
void AppController::applyConsoleDelta(const QJsonObject &delta) {
    const auto id=delta.value(QStringLiteral("tool_id")).toString();
    const auto lines=consoleLines(delta.value(QStringLiteral("appended")).toArray());
    applyConsoleDelta(id,delta.value(QStringLiteral("reset")).toBool(),
        static_cast<qsizetype>(delta.value(QStringLiteral("trimmed_count")).toInteger()),lines);
}
QString AppController::consoleFor(const QString &id) const {
    const auto it=m_console.constFind(id); if (it==m_console.cend()) return {};
    if (!it->cacheDirty) return it->cachedText; // O(1): implicit sharing.
    QString result; result.reserve(it->characters);
    for (const auto &line:it->lines) result+=line.text;
    it->cachedText=result; it->cacheDirty=false;
    return result;
}
void AppController::clearToolConsole(const QString &id) {
    const auto r=m_bridge->invoke(QStringLiteral("clear_console"),toolArg(id));
    if (!r.ok) setToolStatus(id,r.errorMessage); // The Rust reset event is authoritative.
}
void AppController::appendConsoleMessage(const QString &text) {
    appendToolConsoleMessage(m_selected,text);
}
void AppController::appendToolConsoleMessage(const QString &toolId,const QString &text) {
    const bool lazyLoad=!m_console.contains(toolId);
    loadConsole(toolId);
    auto &c=m_console[toolId];
    const auto previousCount=static_cast<qsizetype>(c.lines.size());
    bool reset=lazyLoad && previousCount>0;
    qsizetype accepted=0;
    for (qsizetype start=0; start<text.size();) {
        const auto newline=text.indexOf(QLatin1Char('\n'),start);
        const auto end=newline<0 ? text.size() : newline+1;
        reset |= appendLine(c,text.mid(start,end-start),c.lastSeq);
        ++accepted;
        start=end;
    }
    publishConsoleDelta(toolId,reset,previousCount,accepted);
}
bool AppController::copyTextToClipboard(const QString &text) const {
    auto *clipboard=QGuiApplication::clipboard();
    if (!clipboard) return false;
    clipboard->setText(text);
    return true;
}
void AppController::setMainWindow(QWindow *window) {
    m_projection->setHostWindow(window);
}
bool AppController::refreshScrcpyWindowSession() {
    const auto result = m_bridge->invoke(QStringLiteral("scrcpy_window_session"));
    if (!result.ok) {
        setToolStatus(scrcpyToolId, result.errorMessage);
        return m_running.contains(scrcpyToolId);
    }
    const auto session = result.object();
    m_projection->setSession(static_cast<quint32>(session.value(QStringLiteral("pid")).toInteger()),
                             session.value(QStringLiteral("title")).toString());
    if (!session.isEmpty()) {
        const QString existing = consoleFor(scrcpyToolId);
        if (!existing.isEmpty())
            m_projection->observeOutput(existing);
    }
    return !session.isEmpty();
}
void AppController::updateScrcpyGeometry(int x, int y, int width, int height, bool visible, bool overlayActive) {
    m_projection->setGeometry(QRect(x, y, width, height), visible, overlayActive);
}
bool AppController::scrcpyBackingActive() const {
    return m_projection->backingActive();
}
bool AppController::scrcpyRunning() const {
    return runningFor(scrcpyToolId);
}
QSize AppController::scrcpyVideoSize() const {
    return m_projection->videoSize();
}
QString AppController::scrcpyBackingImageUrl() const {
    if (!m_projection->backingActive())
        return {};
    return QStringLiteral("image://scrcpy/frame?v=%1").arg(m_projection->backingRevision());
}
QRectF AppController::scrcpyBackingRect() const {
    return m_projection->backingRect();
}
QQuickImageProvider *AppController::createScrcpyImageProvider() const {
    return new ScrcpyImageProvider(m_scrcpyStore);
}
bool AppController::saveCommand(QJsonObject tool,const QString &title,const QString &description,
    const QString &kind,const QString &command,const QString &icon,const QString &mode,bool create) {
    if (title.trimmed().isEmpty() || command.trimmed().isEmpty()) { emit commandSaveFailed(QStringLiteral("请输入脚本名称和命令")); return false; }
    flushPendingParameterValues();
    auto executor=tool.value(QStringLiteral("executor")).toObject();
    executor.insert(QStringLiteral("kind"),kind); executor.insert(QStringLiteral("command"),command);
    executor.insert(QStringLiteral("args"),QJsonArray{}); executor.insert(QStringLiteral("android_device_mode"),mode);
    auto presentation=tool.value(QStringLiteral("presentation")).toObject();
    if (!icon.isEmpty()) presentation.insert(QStringLiteral("icon"),icon);
    const auto parsed=m_bridge->invoke(QStringLiteral("parse_parameter_templates"),{{QStringLiteral("command"),command},
        {QStringLiteral("args"),QJsonArray{}},{QStringLiteral("existing"),tool.value(QStringLiteral("parameters")).toArray()}});
    if (!parsed.ok) { emit commandSaveFailed(parsed.errorMessage); return false; }
    tool.insert(QStringLiteral("title"),title.trimmed()); tool.insert(QStringLiteral("description"),description);
    tool.insert(QStringLiteral("executor"),executor); tool.insert(QStringLiteral("presentation"),presentation);
    tool.insert(QStringLiteral("parameters"),parsed.array());
    const auto result=m_bridge->invoke(create?QStringLiteral("create_custom_tool"):QStringLiteral("update_custom_tool"),{{QStringLiteral("tool"),tool}});
    if (!result.ok) { emit commandSaveFailed(result.errorMessage); return false; }
    reloadTools(); selectTool(result.object().value(QStringLiteral("id")).toString(tool.value(QStringLiteral("id")).toString())); return true;
}
bool AppController::createCommand(const QString &title,const QString &description,const QString &kind,
    const QString &command,const QString &icon,const QString &mode) {
    QJsonObject tool{{QStringLiteral("id"),QStringLiteral("custom.")+QUuid::createUuid().toString(QUuid::WithoutBraces)},
        {QStringLiteral("origin"),QStringLiteral("custom")},{QStringLiteral("section"),QStringLiteral("custom")}};
    return saveCommand(tool,title,description,kind,command,icon,mode,true);
}
bool AppController::saveSelected(const QString &title,const QString &description,const QString &kind,
    const QString &command,const QString &icon,const QString &mode) {
    return saveTool(m_selected,title,description,kind,command,icon,mode);
}
bool AppController::saveTool(const QString &toolId,const QString &title,const QString &description,
    const QString &kind,const QString &command,const QString &icon,const QString &mode) {
    if (toolId.isEmpty() || runningFor(toolId) || !toolData(toolId).value(QStringLiteral("editable")).toBool()) {
        emit commandSaveFailed(QStringLiteral("当前脚本不可编辑或正在运行")); return false;
    }
    return saveCommand(m_raw.value(toolId),title,description,kind,command,icon,mode,false);
}
bool AppController::updateDefault(const QString &toolId,const QString &parameterId,const QString &value) {
    return saveDefaults(toolId,{{parameterId,value}});
}
QVariantMap AppController::previewCommandTemplate(const QString &command) const {
    const auto r=m_bridge->invoke(QStringLiteral("render_parameter_template"),{
        {QStringLiteral("command"),command},{QStringLiteral("args"),QJsonArray{}},
        {QStringLiteral("values"),QJsonObject{}}});
    const auto preview=r.object();
    return {{QStringLiteral("parameters"),preview.value(QStringLiteral("parameters")).toArray().toVariantList()},
        {QStringLiteral("result"),preview.value(QStringLiteral("result")).toString()},
        {QStringLiteral("error"),r.ok ? preview.value(QStringLiteral("error")).toString() : r.errorMessage}};
}
QString AppController::renderToolCommand(const QString &toolId,const QVariantMap &values) {
    if (!m_raw.contains(toolId)) return {};
    const auto tool=m_raw.value(toolId);
    const auto executor=tool.value(QStringLiteral("executor")).toObject();
    const QString command=executor.value(QStringLiteral("command")).toString();
    if (command.isEmpty() || !m_bridge) return command;

    const auto toParamString=[](const QVariant &v) -> QString {
        if (v.typeId()==QMetaType::Bool)
            return v.toBool() ? QStringLiteral("true") : QStringLiteral("false");
        return v.toString();
    };

    const QVariantMap cachedValues=parameterValuesFor(toolId);

    QJsonObject inputs;
    for (const auto &paramVal : tool.value(QStringLiteral("parameters")).toArray()) {
        const auto param=paramVal.toObject();
        const QString id=param.value(QStringLiteral("id")).toString();
        if (id.isEmpty()) continue;
        if (values.contains(id))
            inputs.insert(id,toParamString(values.value(id)));
        else if (cachedValues.contains(id))
            inputs.insert(id,toParamString(cachedValues.value(id)));
        else
            inputs.insert(id,toParamString(param.value(QStringLiteral("default")).toVariant()));
    }
    for (auto it=cachedValues.cbegin();it!=cachedValues.cend();++it) {
        if (!inputs.contains(it.key()))
            inputs.insert(it.key(),toParamString(it.value()));
    }
    for (auto it=values.cbegin();it!=values.cend();++it)
        inputs.insert(it.key(),toParamString(it.value()));
    fillAndroidDeviceParameters(toolId, inputs);

    static const QRegularExpression whitespaceRe(QStringLiteral("\\s"));
    QJsonArray argsArray;
    for (const auto &argVal : executor.value(QStringLiteral("args")).toArray()) {
        const QString arg=argVal.toString();
        if (arg.isEmpty()) continue;
        const bool alreadyQuoted=arg.size()>=2
            && ((arg.startsWith(QLatin1Char('"')) && arg.endsWith(QLatin1Char('"')))
                || (arg.startsWith(QLatin1Char('\'')) && arg.endsWith(QLatin1Char('\''))));
        if (!alreadyQuoted && whitespaceRe.match(arg).hasMatch()) {
            QString quoted=arg;
            quoted.replace(QLatin1Char('"'),QStringLiteral("\\\""));
            argsArray.append(QLatin1Char('"')+quoted+QLatin1Char('"'));
        } else {
            argsArray.append(arg);
        }
    }

    const auto r=m_bridge->invoke(QStringLiteral("render_parameter_template"),{
        {QStringLiteral("command"),command},
        {QStringLiteral("args"),argsArray},
        {QStringLiteral("values"),inputs}});
    if (!r.ok) return command;
    const auto preview=r.object();
    if (!preview.value(QStringLiteral("error")).toString().isEmpty()) return command;
    const QString result=preview.value(QStringLiteral("result")).toString();
    return result.isEmpty() ? command : result;
}
bool AppController::saveDefaults(const QString &toolId,const QVariantMap &values) {
    flushPendingParameterValues(toolId);
    if (!m_raw.contains(toolId) || runningFor(toolId)) {
        setToolStatus(toolId,QStringLiteral("默认值保存失败：当前脚本不存在或正在运行"));
        return false;
    }
    QJsonObject inputs;
    for (auto it=values.cbegin();it!=values.cend();++it)
        inputs.insert(it.key(),it.value().typeId()==QMetaType::Bool
            ? (it.value().toBool() ? QStringLiteral("true") : QStringLiteral("false"))
            : it.value().toString());
    const auto r=m_bridge->invoke(QStringLiteral("save_parameter_defaults"),{
        {QStringLiteral("tool_id"),toolId},{QStringLiteral("values"),inputs}});
    QString message;
    if (r.ok) {
        reloadToolData(false);
        refreshParameterValues(toolId);
        message=values.size()==1
            ? QStringLiteral("已更新参数“%1”的默认值。").arg(values.firstKey())
            : QStringLiteral("已更新参数默认值。");
    } else {
        message=QStringLiteral("默认值保存失败：%1").arg(r.errorMessage);
    }
    setToolStatus(toolId,message);
    appendToolConsoleMessage(toolId,message+QLatin1Char('\n'));
    return r.ok;
}
bool AppController::deleteSelected() { return deleteTool(m_selected); }
bool AppController::deleteTool(const QString &toolId) {
    if (toolId.isEmpty() || !isCustomScript(toolId) || runningFor(toolId)) return false;
    const auto r=m_bridge->invoke(QStringLiteral("delete_custom_tool"),toolArg(toolId));
    if (!r.ok) { setToolStatus(toolId,r.errorMessage); return false; }
    m_parameterValues.remove(toolId);
    m_pendingParameterUpdates.remove(toolId);
    reloadTools(); return true;
}
QString AppController::localPathFromUrl(const QString &url) const { const QUrl u(url); return u.isLocalFile()?u.toLocalFile():url; }
QString AppController::chooseParameterFile(const QString &path) const { return QFileDialog::getOpenFileName(nullptr,QStringLiteral("选择文件"),path); }
QString AppController::chooseParameterDirectory(const QString &path) const { return QFileDialog::getExistingDirectory(nullptr,QStringLiteral("选择文件夹"),path); }
bool AppController::exportSelectedScriptToClipboard() {
    const auto r=m_bridge->invoke(QStringLiteral("export_script_clipboard"),toolArg(m_selected));
    if (r.ok) QGuiApplication::clipboard()->setText(r.stringValue());
    else setToolStatus(m_selected,r.errorMessage);
    return r.ok;
}
QVariantMap AppController::importScriptFromClipboard() {
    cancelScriptImportReplacement();
    const auto text=QGuiApplication::clipboard()->text();
    const auto inspect=m_bridge->invoke(QStringLiteral("inspect_clipboard_import"),{{QStringLiteral("text"),text}});
    if (!inspect.ok) return importError(inspect.errorMessage);
    const auto obj=inspect.object(); const auto tool=obj.value(QStringLiteral("tool")).toObject();
    if (obj.value(QStringLiteral("duplicate")).toBool()) {
        m_importText=text; m_importId=tool.value(QStringLiteral("id")).toString();
        return {{QStringLiteral("status"),QStringLiteral("duplicate")},{QStringLiteral("title"),tool.value(QStringLiteral("title")).toString()},
            {QStringLiteral("existingTitle"),obj.value(QStringLiteral("existing_title")).toString()}};
    }
    return finishImport(text);
}
QVariantMap AppController::finishImport(const QString &text,const QString &replaceId) {
    flushPendingParameterValues();
    QJsonObject args{{QStringLiteral("text"),text}};
    if (!replaceId.isEmpty()) args.insert(QStringLiteral("replace_id"),replaceId);
    const auto r=m_bridge->invoke(QStringLiteral("import_script_clipboard"),args);
    if (!r.ok) return importError(r.errorMessage);
    reloadTools(); selectTool(r.object().value(QStringLiteral("id")).toString());
    return {{QStringLiteral("status"),QStringLiteral("success")},{QStringLiteral("title"),r.object().value(QStringLiteral("title")).toString()}};
}
QVariantMap AppController::confirmScriptImportReplacement() {
    const auto text=m_importText,id=m_importId; cancelScriptImportReplacement();
    if (id.isEmpty()) return importError(QStringLiteral("没有待替换的脚本"));
    return finishImport(text,id);
}
void AppController::cancelScriptImportReplacement() { m_importText.clear(); m_importId.clear(); }
QString AppController::pythonEnvironmentDirectory() const {
    const auto r=m_bridge->invoke(QStringLiteral("list_plugins"));
    for (const auto &v:r.array()) if (v.toObject().value(QStringLiteral("kind")).toString()==QStringLiteral("python")) {
        const auto path=v.toObject().value(QStringLiteral("resolved_path")).toString();
        if (!path.isEmpty()) return QFileInfo(path).absolutePath();
    }
    return {};
}
bool AppController::checkSelectedPythonDependencies() { return checkPythonDependenciesFor(m_selected); }
bool AppController::checkPythonDependenciesFor(const QString &toolId) {
    if (m_pythonChecking || pythonRuntimeBusy()) return false;
    const auto ex=m_raw.value(toolId).value(QStringLiteral("executor")).toObject();
    if (ex.value(QStringLiteral("kind")).toString()!=QStringLiteral("python")) return false;
    const auto command=ex.value(QStringLiteral("command")).toString();
    const auto info=m_bridge->invoke(QStringLiteral("get_app_info")).object();
    const auto resolvePath=[&info](QString path) {
        if (QFileInfo(path).isRelative()) {
            const bool scriptsRelative=path.startsWith(QStringLiteral("scripts/")) || path.startsWith(QStringLiteral("scripts\\"));
            path=QDir(info.value(scriptsRelative?QStringLiteral("data_dir"):QStringLiteral("scripts_dir")).toString()).filePath(path);
        }
        return path;
    };
    QJsonObject args;
    if (!command.contains(QLatin1Char('\n')) && !command.contains(QLatin1Char('\r'))) {
        auto path=resolvePath(command.trimmed());
        if (!QFileInfo(path).isFile()) {
            const auto match=QRegularExpression(QStringLiteral("^\\s*(?:\"([^\"]+)\"|(\\S+))")).match(command);
            if (match.hasMatch()) path=resolvePath(match.captured(1).isEmpty()?match.captured(2):match.captured(1));
        }
        if (QFileInfo(path).isFile()) args.insert(QStringLiteral("path"),path);
    }
    if (args.isEmpty()) args.insert(QStringLiteral("source"),command);
    m_lastDoctorArgs = args;
    m_pythonChecking=true; emit pythonDoctorStateChanged();
    // The Python doctor state is shared app-wide: the palette and the main
    // window both observe these signals, so results are never dropped when
    // the main window selection moves while a check runs.
    m_bridge->invokeAsync(QStringLiteral("python_doctor_check"), args, this,
        [this](const RustResult &result) { finishPythonDoctorCheck(result); });
    return true;
}
void AppController::finishPythonDoctorCheck(const RustResult &result) {
    const bool recheck = m_pythonInstalling;
    m_pythonChecking = false;
    m_pythonInstalling = false;
    const auto report = result.object();
    const auto packages = report.value(QStringLiteral("missing"));
    auto error = result.ok ? report.value(QStringLiteral("error")).toString() : result.errorMessage;
    if (error.isEmpty() && (!result.ok || !packages.isArray()))
        error = QStringLiteral("未收到有效的依赖检查结果");

    // Retain the original source/path on failed rechecks so the user can retry.
    if (!error.isEmpty()) {
        if (!recheck) m_lastDoctorArgs = {};
        emit pythonDoctorStateChanged();
        if (recheck)
            emit pythonDependencyInstallFinished(false, QStringLiteral("Python 依赖复检失败：") + error);
        else
            emit pythonDoctorWarning(QStringLiteral("Python 环境检查失败，请检查插件设置：") + error);
        return;
    }
    QStringList missing;
    for (const auto &value : packages.toArray()) missing.append(value.toString());
    if (missing.isEmpty()) m_lastDoctorArgs = {};
    emit pythonDoctorStateChanged();
    if (missing.isEmpty()) {
        if (recheck) emit pythonDependencyInstallFinished(true, QStringLiteral("依赖已安装"));
        else emit pythonDoctorWarning(QStringLiteral("未发现缺失的 Python 依赖"));
        return;
    }
    // Both previously attempted and newly discovered packages need confirmation.
    if (recheck)
        emit pythonDependencyInstallFinished(false, QStringLiteral("复检仍发现缺失的 Python 依赖，请确认后继续安装。"));
    else
        emit pythonDoctorWarning(QStringLiteral("发现缺失的 Python 依赖，请确认后安装。"));
    emit pythonDoctorInstallSuggestion(missing.join(QStringLiteral(", ")));
}
bool AppController::installPythonDependencies(const QString &packages) {
    if (pythonRuntimeBusy() || m_pythonChecking || m_lastDoctorArgs.isEmpty()) return false;
    QJsonArray list;
    for (const auto &name : packages.split(QRegularExpression(QStringLiteral("[,\\s]+")), Qt::SkipEmptyParts))
        list.append(name);
    if (list.isEmpty()) return false;
    m_pythonInstalling=true;
    m_bridge->invokeAsync(QStringLiteral("python_install_dependencies"),{{QStringLiteral("packages"),list}},this,
        [this](const RustResult &r) {
            if (!r.ok) {
                m_pythonInstalling = false;
                emit pythonDoctorStateChanged();
                emit pythonDependencyInstallFinished(false, r.errorMessage);
                return;
            }

            emit pythonDependencyInstallStatus(QStringLiteral("正在复检 Python 依赖…"));
            m_bridge->invokeAsync(QStringLiteral("python_doctor_check"), m_lastDoctorArgs, this,
                [this](const RustResult &result) { finishPythonDoctorCheck(result); });
        }, [this] {
            emit pythonDependencyInstallStatus(QStringLiteral("正在安装 Python 依赖…"));
            emit pythonDoctorStateChanged();
        });
    return true;
}
void AppController::cancelPythonDependencyInstall() {
    if (!m_pythonInstalling) return;
    const auto result=m_bridge->invoke(QStringLiteral("python_cancel_install"));
    if (result.ok && result.boolValue()) emit pythonDependencyInstallStatus(QStringLiteral("正在取消…"));
}
QString AppController::previewAndroidDetection(const QString &kind,const QString &command,const QString &mode) const {
    const auto r=m_bridge->invoke(QStringLiteral("analyze_command_adb"),{
        {QStringLiteral("kind"),kind},{QStringLiteral("command"),command},
        {QStringLiteral("args"),QJsonArray{}},{QStringLiteral("android_device_mode"),mode}});
    if (!r.ok) return kind.isEmpty()?QStringLiteral("请选择运行方式。"):r.errorMessage;
    const auto a=r.object();
    const auto reason=a.value(QStringLiteral("reason")).toString();
    if (!reason.isEmpty()) return reason;
    if (a.value(QStringLiteral("explicit_target")).toBool()) return QStringLiteral("自动检测：已指定 Android 设备");
    if (a.value(QStringLiteral("needs_device")).toBool()) return QStringLiteral("自动检测：需要 Android 设备");
    if (a.value(QStringLiteral("uses_adb")).toBool()) return QStringLiteral("自动检测：使用 ADB");
    return QStringLiteral("自动检测：无需 Android 设备");
}

ToolSessionController::ToolSessionController(AppController *backend,const QString &id)
    : QObject(backend),m_backend(backend),m_id(id) {
    connect(backend,&AppController::customToolsChanged,this,[this]{ emit selectedToolDataChanged(); emit selectedToolChanged(); });
    connect(backend,&AppController::toolParameterValuesChanged,this,[this](const QString &id){ if (id==m_id) emit parameterValuesChanged(); });
    connect(backend,&AppController::toolConsoleChanged,this,[this](const QString &id){ if (id==m_id) emit consoleTextChanged(); });
    connect(backend,&AppController::toolConsoleDelta,this,
        [this](const QString &id,bool reset,int trimmedLines,const QString &appendedText) {
            if (id==m_id) emit consoleDelta(reset,trimmedLines,appendedText);
        });
    connect(backend,&AppController::toolStatusChanged,this,[this](const QString &id){ if (id==m_id) { emit runningChanged(); emit statusTextChanged(); } });
    connect(backend,&AppController::toolUsageChanged,this,[this](const QString &id){ if (id==m_id) emit usageCountChanged(); });
}
void ToolSessionController::attachWindow(QObject *window) { m_window=qobject_cast<QWindow*>(window); }
void ToolSessionController::placeWindow(const QString &layout) {
    Q_UNUSED(layout); // Standard card centering and cascading on screen.
    if (!m_window) return;
    const QPoint cursor = QCursor::pos();
    auto *screen=QGuiApplication::screenAt(cursor);
    if (!screen) screen=m_window->screen();
    if (!screen) return;
    m_window->setScreen(screen);
    const auto area=screen->availableGeometry();

    const QRect workArea = area.adjusted(16, 16, -16, -16);
    if (workArea.isEmpty()) return;
    m_window->resize(m_window->size().boundedTo(workArea.size()));
    const int minX = workArea.left();
    const int minY = workArea.top();
    const int maxX = workArea.right() - m_window->width() + 1;
    const int maxY = workArea.bottom() - m_window->height() + 1;
    QPoint anchor = area.center() - QPoint(m_window->width()/2, m_window->height()/2);
    const bool nearDrawer = cursor.x() >= area.right() - 340;
    if (nearDrawer) {
        const int drawerAnchor = maxX - 340;
        anchor.setX(drawerAnchor >= minX ? drawerAnchor : anchor.x() + area.width()/10);
    }
    anchor.setX(qBound(minX, anchor.x(), maxX));
    anchor.setY(qBound(minY, anchor.y(), maxY));

    QList<QPoint> occupied;
    for (const auto *window : QGuiApplication::topLevelWindows()) {
        if (window != m_window && window->isVisible() && window->screen() == screen
            && window->objectName() == QStringLiteral("recentToolWindow"))
            occupied.append(window->position());
    }
    // Reflect the cascade at the available edges instead of repeatedly clamping
    // to the same corner when there is no more space in the initial direction.
    const auto reflect = [](int value, int low, int high) {
        const int span = high - low;
        if (span == 0) return low;
        const int offset = ((value - low) % (2 * span) + 2 * span) % (2 * span);
        return low + qMin(offset, 2 * span - offset);
    };
    QPoint best = anchor;
    int bestDistance = -1;
    for (int step = 0; step <= 12; ++step) {
        const QPoint candidate(
            reflect(anchor.x() + (nearDrawer ? -40 : 40) * step, minX, maxX),
            reflect(anchor.y() + 36 * step, minY, maxY));
        int distance = 28;
        for (const auto &other : occupied)
            distance = qMin(distance, qMax(qAbs(candidate.x() - other.x()), qAbs(candidate.y() - other.y())));
        if (distance > bestDistance) {
            best = candidate;
            bestDistance = distance;
        }
        if (distance >= 28) break;
    }
    m_window->setPosition(best);
}





