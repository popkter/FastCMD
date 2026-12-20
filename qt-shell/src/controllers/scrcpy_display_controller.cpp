#include "scrcpy_display_controller.h"
#include "android_controller.h"
#include "rust_bridge.h"
#include <QRegularExpression>
#include <QCoreApplication>
#include <QScopedValueRollback>
#include <algorithm>

namespace {
QVariantList fallbackDisplays() {
    return {QVariantMap{{QStringLiteral("id"), QStringLiteral("0")}, {QStringLiteral("label"), QStringLiteral("0 · 主屏幕")}}};
}
}
ScrcpyDisplayController::ScrcpyDisplayController(RustBridge *bridge, AndroidController *androidController, QObject *parent)
    : QObject(parent), m_bridge(bridge), m_android(androidController), m_displays(fallbackDisplays()) {
    connect(m_android, &AndroidController::stateChanged, this, &ScrcpyDisplayController::deviceChanged);
    if (auto *app = QCoreApplication::instance())
        connect(app, &QCoreApplication::aboutToQuit, this, &ScrcpyDisplayController::shutdown);
    deviceChanged();
}
void ScrcpyDisplayController::deviceChanged() {
    const auto device = m_android->selectedAndroidDevice();
    const auto serial = device.value(QStringLiteral("available")).toBool()
        ? device.value(QStringLiteral("serial")).toString() : QString();
    if (serial == m_serial) return;
    const bool lostPreviousDevice = !m_serial.isEmpty();
    ++m_generation;
    m_serial = serial;
    m_loading = false;
    m_error.clear();
    m_displays = fallbackDisplays();
    if (lostPreviousDevice && (serial.isEmpty() || serial != m_requestedSerial))
        emit projectionDeviceLost();
    emit changed();
    if (m_enabled) refreshDisplays();
}
bool ScrcpyDisplayController::applyDeviceSelection(const QString &serial) {
    // AndroidController publishes stateChanged synchronously after saving the
    // device. Only this selection may bypass the normal disconnect/stop path.
    QScopedValueRollback<QString> requested(m_requestedSerial, serial);
    m_android->selectAndroidDevice(serial);
    return m_serial == serial;
}
bool ScrcpyDisplayController::selectAndroidDevice(const QString &serial) {
    if (m_closed || serial.isEmpty()) return false;
    if (serial == m_serial) return true;
    if (!applyDeviceSelection(serial)) return false;
    if (!m_projectionState.isEmpty()) emit displayRequested(m_serial, selectedDisplayId());
    return true;
}
void ScrcpyDisplayController::beginProjection() {
    m_projectionState = m_liveSerial.isEmpty() ? QStringLiteral("connecting") : QStringLiteral("switching");
    emit changed();
}
void ScrcpyDisplayController::projectionEmbedded() {
    if (m_projectionState.isEmpty() || m_projectionState == QStringLiteral("live")) return;
    const bool restored = m_projectionState == QStringLiteral("restoring");
    m_liveSerial = m_serial;
    m_liveDisplayId = selectedDisplayId();
    m_projectionState = QStringLiteral("live");
    emit changed();
    if (restored) emit projectionRestored();
}
void ScrcpyDisplayController::projectionStopped() {
    m_liveSerial.clear();
    m_projectionState.clear();
    emit changed();
}
bool ScrcpyDisplayController::restorePreviousSelection() {
    // Only a failed switch may retry, and only the last successfully embedded target.
    if (m_closed || m_projectionState != QStringLiteral("switching") || m_liveSerial.isEmpty()
        || (m_serial == m_liveSerial && selectedDisplayId() == m_liveDisplayId)) return false;
    if (m_serial != m_liveSerial && !applyDeviceSelection(m_liveSerial)) {
        // A failed launch can leave the previous process running. Never keep
        // showing its surface against a different selected device.
        emit projectionDeviceLost();
        return false;
    }
    m_selections.insert(m_serial, m_liveDisplayId);
    m_projectionState = QStringLiteral("restoring");
    emit changed();
    return true;
}
void ScrcpyDisplayController::setEnabled(bool enabled) {
    if (m_enabled == enabled || m_closed) return;
    m_enabled = enabled;
    if (enabled) refreshDisplays();
    else { ++m_generation; m_loading = false; emit changed(); }
}
bool ScrcpyDisplayController::selectDisplay(const QString &value) {
    bool ok = false;
    const int id = value.trimmed().toInt(&ok);
    if (!ok || id < 0 || !QRegularExpression(QStringLiteral("^[0-9]+$")).match(value.trimmed()).hasMatch()) {
        m_error = QStringLiteral("displayId 必须是非负整数。");
        emit changed();
        return false;
    }
    if (m_closed || !deviceAvailable()) return false;
    const bool unchanged = !m_projectionState.isEmpty() && selectedDisplayId() == id;
    m_selections.insert(m_serial, id);
    m_error.clear();
    emit changed();
    if (!unchanged) emit displayRequested(m_serial, id);
    return true;
}
void ScrcpyDisplayController::refreshDisplays() {
    if (m_closed || m_loading || !deviceAvailable()) return;
    const auto generation = ++m_generation;
    m_loading = true;
    m_error.clear();
    emit changed();
    m_bridge->invokeAsync(QStringLiteral("android_list_displays"), {{QStringLiteral("serial"), m_serial}}, this,
        [this, generation](const RustResult &result) {
            if (generation != m_generation || m_closed) return;
            m_loading = false;
            m_displays = fallbackDisplays();
            if (!result.ok) m_error = result.errorMessage;
            else {
                for (const auto &entry : result.array()) {
                    const auto object = entry.toObject();
                    const int id = object.value(QStringLiteral("id")).toInt(-1);
                    if (id < 0) continue;
                    auto label = QString::number(id) + QStringLiteral(" · ") +
                        object.value(QStringLiteral("name")).toString(id == 0 ? QStringLiteral("主屏幕") : QStringLiteral("屏幕"));
                    const auto size = object.value(QStringLiteral("resolution")).toArray();
                    QVariantMap row{{QStringLiteral("id"), QString::number(id)}};
                    if (size.size() == 2) {
                        const int w = size.at(0).toInt();
                        const int h = size.at(1).toInt();
                        label += QStringLiteral(" · %1×%2").arg(w).arg(h);
                        if (w > 0 && h > 0) {
                            row.insert(QStringLiteral("width"), w);
                            row.insert(QStringLiteral("height"), h);
                        }
                    }
                    row.insert(QStringLiteral("label"), label);
                    if (id == 0) m_displays[0] = row; else m_displays.append(row);
                }
                std::sort(m_displays.begin(), m_displays.end(), [](const QVariant &a, const QVariant &b) {
                    return a.toMap().value(QStringLiteral("id")).toInt() < b.toMap().value(QStringLiteral("id")).toInt();
                });
            }
            emit changed();
        });
}
void ScrcpyDisplayController::shutdown() { m_closed = true; ++m_generation; m_loading = false; emit changed(); }

QSize ScrcpyDisplayController::selectedDisplayResolution() const {
    const QString targetId = selectedId();
    for (const auto &item : m_displays) {
        const auto map = item.toMap();
        if (map.value(QStringLiteral("id")).toString() == targetId) {
            const int w = map.value(QStringLiteral("width")).toInt();
            const int h = map.value(QStringLiteral("height")).toInt();
            if (w > 0 && h > 0)
                return QSize(w, h);
        }
    }
    return {};
}


