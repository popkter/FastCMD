#include "android_controller.h"
#include "rust_bridge.h"
#include <QCoreApplication>

AndroidController::AndroidController(RustBridge *bridge, QObject *parent)
    : QObject(parent), m_bridge(bridge) {
    const auto config = m_bridge->invoke(QStringLiteral("get_config")).object().value(QStringLiteral("android")).toObject();
    m_preferredSerial = config.value(QStringLiteral("selected_device")).toString();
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
    QVariantMap selected;
    int availableCount = 0, issueCount = 0;
    QString issueSummary;
    for (const auto &entry : m_devices) {
        const auto device = entry.toMap();
        if (device.value("available").toBool()) {
            ++availableCount;
            if (device.value("serial").toString() == serial) selected = device;
        } else {
            ++issueCount;
            if (issueSummary.isEmpty()) {
                const auto state = device.value("state").toString();
                issueSummary = state == "unauthorized" ? QStringLiteral("设备未授权")
                    : state == "offline" ? QStringLiteral("设备离线")
                    : state == "no permissions" ? QStringLiteral("设备无权限")
                    : QStringLiteral("设备异常");
            }
        }
    }
    if (selected.isEmpty()) {
        selected = {{"serial", QString()}, {"available", false}, {"name", QString()},
            {"label", m_pluginMissing ? QStringLiteral("请先安装 Android 工具插件")
                : availableCount > 0 ? QStringLiteral("选择设备")
                : issueCount > 0 ? issueSummary : QStringLiteral("未连接设备")}};
    }
    selected.insert("pluginMissing", m_pluginMissing);
    selected.insert("availableCount", availableCount);
    selected.insert("issueCount", issueCount);
    selected.insert("issueSummary", issueSummary);
    return selected;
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
            QVariantList issues;
            for (const auto &value : result.array()) {
                auto object = value.toObject();
                const auto state = object.value(QStringLiteral("state")).toString();
                const bool available = state == "device";
                auto map = object.toVariantMap();
                const auto serial = object.value(QStringLiteral("serial")).toString();
                auto name = object.value(QStringLiteral("model")).toString();
                name.replace(QLatin1Char('_'), QLatin1Char(' '));
                if (name.isEmpty()) name = object.value(QStringLiteral("product")).toString();
                if (name.isEmpty()) name = serial;
                map.insert(QStringLiteral("name"), name);
                map.insert(QStringLiteral("label"), name == serial ? serial : name + QStringLiteral(" · ") + serial);
                map.insert("available", available);
                map.insert("statusText", available ? QStringLiteral("在线")
                    : state == "unauthorized" ? QStringLiteral("未授权")
                    : state == "offline" ? QStringLiteral("离线")
                    : state == "no permissions" ? QStringLiteral("无权限")
                    : state == "connecting" || state == "authorizing" ? QStringLiteral("连接中")
                    : state == "recovery" || state == "rescue" ? QStringLiteral("恢复模式")
                    : state == "sideload" ? QStringLiteral("线刷模式")
                    : state == "bootloader" ? QStringLiteral("引导模式") : QStringLiteral("不可用"));
                map.insert("statusHint", available ? QString()
                    : state == "unauthorized" ? QStringLiteral("请在手机上点击允许 USB 调试")
                    : state == "offline" ? QStringLiteral("设备响应异常，请重新插拔或刷新")
                    : state == "no permissions" ? QStringLiteral("缺少访问权限，请检查驱动或连接模式")
                    : state == "connecting" || state == "authorizing" ? QStringLiteral("正在建立连接，请稍候")
                    : QStringLiteral("当前状态暂不可用"));
                (available ? next : issues).append(map);
            }
            next.append(issues);
        } else {
            m_refreshing = true;
            m_manual = manual;
            m_bridge->invokeAsync(QStringLiteral("probe_runtime"), {{QStringLiteral("kind"), QStringLiteral("adb")}}, this,
                [this](const RustResult &probe) {
                    m_refreshing = false;
                    if (m_stopped) return;
                    m_manual = false;
                    m_pluginMissing = !probe.ok;
                    m_devices.clear();
                    reconcileSelection();
                    emit stateChanged();
                });
            return;
        }
        m_devices = next;
        reconcileSelection();
        emit stateChanged();
    });
}
void AndroidController::reconcileSelection() {
    const auto available = [this](const QString &serial) {
        return !serial.isEmpty() && deviceState(serial).value("available").toBool();
    };
    const bool selectionLost = !m_selected.isEmpty() && !available(m_selected);
    if (selectionLost) m_selected.clear();
    if (selectionLost) {
        ++m_processGeneration;
        m_processes.clear();
        m_processSerial.clear();
        m_processError.clear();
        m_processRefreshing = false;
        emit processesChanged();
    }
    if (m_selected.isEmpty()) {
        if (available(m_preferredSerial)) {
            m_selected = m_preferredSerial;
            const auto config = m_bridge->invoke(QStringLiteral("get_config"));
            if (config.ok && config.object().value("android").toObject().value("selected_device").toString() != m_preferredSerial)
                persist({}, m_preferredSerial);
        } else if (deviceState({}).value("availableCount").toInt() == 1)
            selectAndroidDevice(m_devices.first().toMap().value("serial").toString());
    }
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
    if (toolId.isEmpty()) {
        m_preferredSerial = serial;
        m_selected = serial;
    }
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
