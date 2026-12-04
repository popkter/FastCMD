#include "android_controller.h"
#include "rust_bridge.h"
#include <QCoreApplication>

AndroidController::AndroidController(RustBridge *bridge, QObject *parent)
    : QObject(parent), m_bridge(bridge) {
    const auto config = m_bridge->invoke(QStringLiteral("get_config")).object().value(QStringLiteral("android")).toObject();
    m_selected = config.value(QStringLiteral("selected_device")).toString();
    m_toolDevices = config.value(QStringLiteral("tool_devices")).toObject();
    m_timer.setInterval(5000);
    connect(&m_timer, &QTimer::timeout, this, &AndroidController::poll);
    connect(bridge, &RustBridge::appEventReceived, this, [this](const QString &type, const QJsonValue &payload) {
        if (type == QStringLiteral("plugin_state_changed") && payload.toObject().value(QStringLiteral("plugin")).toString() == QStringLiteral("android") && !payload.toObject().value(QStringLiteral("busy")).toBool())
            refreshPluginAvailability();
    });
    if (auto *app = QCoreApplication::instance())
        connect(app, &QCoreApplication::aboutToQuit, this, &AndroidController::stopAutoRefresh);
    m_timer.start();
    QTimer::singleShot(0, this, &AndroidController::poll);
}

QVariantMap AndroidController::deviceState(const QString &serial) const {
    for (const auto &entry : m_devices) {
        auto device = entry.toMap();
        if (device.value(QStringLiteral("serial")).toString() == serial) {
            device.insert(QStringLiteral("available"), true);
            device.insert(QStringLiteral("pluginMissing"), false);
            return device;
        }
    }
    return {{QStringLiteral("serial"), serial}, {QStringLiteral("available"), false},
            {QStringLiteral("pluginMissing"), m_pluginMissing}, {QStringLiteral("name"), serial},
            {QStringLiteral("label"), m_pluginMissing ? QStringLiteral("请先安装 Android 工具插件") :
                !serial.isEmpty() ? serial + QStringLiteral(" · 不可用") :
                m_devices.isEmpty() ? QStringLiteral("未检测到 Android 设备") : QStringLiteral("请选择 Android 设备")}};
}
QVariantMap AndroidController::selectedAndroidDevice() const { return deviceState(m_selected); }
QVariantMap AndroidController::deviceForTool(const QString &toolId) const {
    return deviceState(m_toolDevices.value(toolId).toString(m_selected));
}
QString AndroidController::availableDeviceForTool(const QString &toolId) const {
    const auto state = deviceForTool(toolId);
    return state.value(QStringLiteral("available")).toBool() ? state.value(QStringLiteral("serial")).toString() : QString();
}
void AndroidController::refreshDevices() { refreshAndroidDevices(); }
void AndroidController::refreshAndroidDevices() {
    if (m_stopped) return;
    m_manual = true;
    emit stateChanged();
    poll();
}
void AndroidController::poll() {
    if (m_stopped || m_refreshing) return;
    m_refreshing = true;
    emit stateChanged();
    m_bridge->invokeAsync(QStringLiteral("android_list_devices"), {}, this, [this](const RustResult &result) {
        m_refreshing = false;
        if (m_stopped) return;
        const bool manual = m_manual;
        m_manual = false;
        QVariantList next;
        if (result.ok) {
            m_pluginMissing = false;
            for (const auto &value : result.array()) {
                auto object = value.toObject();
                if (object.value(QStringLiteral("state")).toString() != QStringLiteral("device")) continue;
                auto map = object.toVariantMap();
                const auto serial = object.value(QStringLiteral("serial")).toString();
                auto name = object.value(QStringLiteral("model")).toString();
                name.replace(QLatin1Char('_'), QLatin1Char(' '));
                if (name.isEmpty()) name = object.value(QStringLiteral("product")).toString(serial);
                map.insert(QStringLiteral("name"), name);
                map.insert(QStringLiteral("label"), name == serial ? serial : name + QStringLiteral(" · ") + serial);
                next.append(map);
            }
        } else {
            m_refreshing = true;
            m_manual = manual;
            m_bridge->invokeAsync(QStringLiteral("probe_runtime"), {{QStringLiteral("kind"), QStringLiteral("adb")}}, this,
                [this](const RustResult &probe) {
                    m_refreshing = false;
                    if (m_stopped) return;
                    const bool requested = m_manual;
                    m_manual = false;
                    m_pluginMissing = !probe.ok;
                    m_devices.clear();
                    emit stateChanged();
                    if (requested && m_pluginMissing) emit pluginManagementRequested();
                });
            return;
        }
        m_devices = next;
        if (m_selected.isEmpty() && m_devices.size() == 1)
            selectAndroidDevice(m_devices.first().toMap().value(QStringLiteral("serial")).toString());
        emit stateChanged();
        if (manual && m_pluginMissing) emit pluginManagementRequested();
    });
}
bool AndroidController::persist(const QString &toolId, const QString &serial) {
    const auto result = m_bridge->invoke(QStringLiteral("get_config"));
    if (!result.ok) return false;
    auto config = result.object();
    auto android = config.value(QStringLiteral("android")).toObject();
    auto tools = android.value(QStringLiteral("tool_devices")).toObject();
    if (toolId.isEmpty()) android.insert(QStringLiteral("selected_device"), serial);
    else {
        if (serial.isEmpty()) tools.remove(toolId); else tools.insert(toolId, serial);
        android.insert(QStringLiteral("tool_devices"), tools);
    }
    config.insert(QStringLiteral("android"), android);
    if (!m_bridge->invoke(QStringLiteral("save_config"), {{QStringLiteral("config"), config}}).ok) return false;
    m_selected = android.value(QStringLiteral("selected_device")).toString();
    m_toolDevices = tools;
    emit stateChanged();
    return true;
}
void AndroidController::selectAndroidDevice(const QString &serial) {
    if (serial != m_selected && deviceState(serial).value(QStringLiteral("available")).toBool()) persist({}, serial);
}
void AndroidController::selectDeviceForTool(const QString &toolId, const QString &serial) {
    if (serial.isEmpty() || deviceState(serial).value(QStringLiteral("available")).toBool()) persist(toolId, serial);
}
void AndroidController::forgetTool(const QString &toolId) { if (!toolId.isEmpty()) persist(toolId, {}); }
void AndroidController::stopAutoRefresh() { m_stopped = true; m_timer.stop(); }
void AndroidController::refreshPluginAvailability() { poll(); }
void AndroidController::refreshAndroidProcesses(const QString &serial) {
    const auto generation = ++m_processGeneration;
    m_processes.clear();
    m_processSerial = serial;
    m_processError.clear();
    m_processRefreshing = !m_stopped && !serial.isEmpty();
    emit processesChanged();
    if (!m_processRefreshing) return;
    m_bridge->invokeAsync(QStringLiteral("android_list_processes"), {{QStringLiteral("serial"), serial}}, this,
        [this, generation](const RustResult &result) {
            if (m_stopped || generation != m_processGeneration) return;
            m_processRefreshing = false;
            if (result.ok) {
                for (const auto &entry : result.array()) {
                    auto process = entry.toObject().toVariantMap();
                    process.insert(QStringLiteral("label"), process.value(QStringLiteral("name")).toString()
                        + QStringLiteral(" · PID ") + process.value(QStringLiteral("pid")).toString());
                    m_processes.append(process);
                }
            } else m_processError = result.errorMessage;
            emit processesChanged();
        });
}




