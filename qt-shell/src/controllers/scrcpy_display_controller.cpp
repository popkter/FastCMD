#include "scrcpy_display_controller.h"
#include "android_controller.h"
#include "rust_bridge.h"
#include <QRegularExpression>
#include <QCoreApplication>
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
    if (lostPreviousDevice) emit projectionDeviceLost();
    emit changed();
    if (m_enabled) refreshDisplays();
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
    m_selections.insert(m_serial, id);
    m_error.clear();
    emit changed();
    emit displayRequested(m_serial, id);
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
                    if (size.size() == 2) label += QStringLiteral(" · %1×%2").arg(size.at(0).toInt()).arg(size.at(1).toInt());
                    QVariantMap row{{QStringLiteral("id"), QString::number(id)}, {QStringLiteral("label"), label}};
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


