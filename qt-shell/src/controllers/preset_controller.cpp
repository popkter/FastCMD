#include "preset_controller.h"
#include "android_controller.h"
#include "rust_bridge.h"
#include <QClipboard>
#include <QColorDialog>
#include <QDir>
#include <QFileDialog>
#include <QGuiApplication>
#include <QStandardPaths>
#include <algorithm>

PresetController::PresetController(RustBridge *bridge, AndroidController *androidController, QObject *parent)
    : QObject(parent), m_bridge(bridge), m_android(androidController) {
    const auto status = bridge->invoke(QStringLiteral("recording_status")).object();
    m_recording = status.value(QStringLiteral("recording")).toBool();
    m_directory = status.value(QStringLiteral("default_output_directory")).toString(
        QStandardPaths::writableLocation(QStandardPaths::MoviesLocation));
    connect(bridge, &RustBridge::appEventReceived, this, [this](const QString &type, const QJsonValue &payload) {
        if (type != QStringLiteral("recording_state_changed")) return;
        const auto state = payload.toObject();
        const bool wasRecording = m_recording;
        const auto message = state.value(QStringLiteral("message")).toString();
        setState(state.value(QStringLiteral("recording")).toBool(),
                 m_pending || m_exportPending || state.value(QStringLiteral("exporting")).toBool(),
                 message);
        if (!m_recording && !m_pending && !m_exportPending && !m_exporting && wasRecording) {
            if (message == QStringLiteral("ready to export")) exportCapture();
            else if (!message.isEmpty()) emit recordingError(message);
        }
    });
}
void PresetController::setState(bool recording, bool exporting, const QString &message) {
    if (m_recording != recording) { m_recording = recording; emit recordingChanged(); }
    if (m_exporting != exporting) { m_exporting = exporting; emit exportingChanged(); }
    if (m_status != message) { m_status = message; emit recordingStatusChanged(); }
}
bool PresetController::startScreenColorPicking(QObject *sourceWindow) {
    Q_UNUSED(sourceWindow);
    auto *dialog = new QColorDialog;
    dialog->setAttribute(Qt::WA_DeleteOnClose);
    dialog->setOption(QColorDialog::DontUseNativeDialog);
    dialog->setWindowTitle(QStringLiteral("选择颜色"));
    connect(dialog, &QColorDialog::colorSelected, this, [this](const QColor &color) {
        emit screenColorPicked(color.name(QColor::HexRgb).toUpper());
    });
    connect(dialog, &QColorDialog::rejected, this, &PresetController::screenColorPickingCancelled);
    connect(this, &QObject::destroyed, dialog, &QObject::deleteLater);
    dialog->open();
    return true;
}
QColor PresetController::fromHex(const QString &text) const {
    auto value = text.trimmed();
    if (!value.startsWith(QLatin1Char('#'))) value.prepend(QLatin1Char('#'));
    return QColor::fromString(value);
}
QVariantMap PresetController::toRgb(const QColor &color) const {
    if (!color.isValid()) return {};
    return {{QStringLiteral("r"), color.red()}, {QStringLiteral("g"), color.green()},
            {QStringLiteral("b"), color.blue()}, {QStringLiteral("a"), color.alpha()}};
}
QVariantMap PresetController::toHsv(const QColor &color) const {
    if (!color.isValid()) return {};
    return {{QStringLiteral("h"), std::max(0, color.hsvHue())}, {QStringLiteral("s"), color.hsvSaturation()},
            {QStringLiteral("v"), color.value()}, {QStringLiteral("a"), color.alpha()}};
}
QString PresetController::toHex(const QColor &color) const { return color.name(QColor::HexRgb).toUpper(); }
QString PresetController::toArgb(const QColor &color) const { return color.name(QColor::HexArgb).toUpper(); }
QColor PresetController::fromRgb(int r, int g, int b, int a) const {
    return QColor(std::clamp(r, 0, 255), std::clamp(g, 0, 255), std::clamp(b, 0, 255), std::clamp(a, 0, 255));
}
QColor PresetController::fromHsv(int h, int s, int v, int a) const {
    return QColor::fromHsv(((h % 360) + 360) % 360, std::clamp(s, 0, 255), std::clamp(v, 0, 255), std::clamp(a, 0, 255));
}
void PresetController::copyToClipboard(const QString &text) { QGuiApplication::clipboard()->setText(text); }
bool PresetController::startRecording(const QString &serial) {
    if (m_recording || m_exporting || m_pending) return false;
    const auto existing = m_bridge->invoke(QStringLiteral("recording_status")).object();
    if (!existing.value(QStringLiteral("recording")).toBool() &&
        !existing.value(QStringLiteral("capture_directory")).toString().isEmpty()) {
        exportCapture(); // Retry a previous failed export rather than losing the capture.
        return true;
    }
    const auto target = serial.isEmpty() ? m_android->selectedSerial() : serial;
    if (target.isEmpty() || m_directory.isEmpty()) { emit recordingError(QStringLiteral("请选择设备和输出目录")); return false; }
    m_pending = true;
    setState(false, true, QStringLiteral("正在开始记录…"));
    m_bridge->invokeAsync(QStringLiteral("recording_start"), {{QStringLiteral("serial"), target}}, this, [this](const RustResult &result) {
        m_pending = false;
        if (!result.ok) {
            setState(false, false, result.errorMessage);
            emit recordingError(result.errorMessage);
            return;
        }
        const auto state = m_bridge->invoke(QStringLiteral("recording_status")).object();
        const bool active = state.value(QStringLiteral("recording")).toBool();
        setState(active, false, active ? QStringLiteral("正在记录") : QStringLiteral("记录已结束"));
        if (!active && !state.value(QStringLiteral("capture_directory")).toString().isEmpty()) exportCapture();
    });
    return true;
}
void PresetController::stopRecording() {
    if (!m_recording || m_pending || m_exporting) return;
    m_pending = true;
    setState(true, true, QStringLiteral("正在结束记录…"));
    m_bridge->invokeAsync(QStringLiteral("recording_stop"), {}, this, [this](const RustResult &result) {
        m_pending = false;
        if (!result.ok) {
            const auto state = m_bridge->invoke(QStringLiteral("recording_status")).object();
            setState(state.value(QStringLiteral("recording")).toBool(), false, result.errorMessage);
            emit recordingError(result.errorMessage);
            return;
        }
        setState(false, true, QStringLiteral("正在导出…"));
        exportCapture();
    });
}
void PresetController::exportCapture() {
    if (m_exportPending || m_recording) return;
    if (m_directory.isEmpty()) {
        setState(false, false, QStringLiteral("请选择输出目录"));
        emit recordingError(m_status);
        return;
    }
    m_exportPending = true;
    setState(false, true, QStringLiteral("正在导出…"));
    m_bridge->invokeAsync(QStringLiteral("recording_export"), {{QStringLiteral("parent"), m_directory}}, this, [this](const RustResult &result) {
        m_exportPending = false;
        setState(false, false, result.ok ? QStringLiteral("记录已保存") : result.errorMessage);
        if (result.ok) emit recordingSaved(result.stringValue()); else emit recordingError(result.errorMessage);
    });
}
void PresetController::saveRecording(const QString &parentPath) {
    if (m_recording || m_pending || m_exportPending) return;
    setRecordingOutputDirectory(parentPath);
    if (!m_directory.isEmpty()) exportCapture();
}
bool PresetController::chooseRecordingDirectory() {
    const auto path = QFileDialog::getExistingDirectory(nullptr, QStringLiteral("选择记录目录"), m_directory);
    if (path.isEmpty()) return false;
    setRecordingOutputDirectory(path);
    return true;
}
void PresetController::setRecordingOutputDirectory(const QString &path) {
    if (m_recording || m_exporting) return;
    const auto normalized = path.trimmed().isEmpty() ? QString() : QDir::cleanPath(path.trimmed());
    if (m_directory == normalized) return;
    m_directory = normalized;
    emit recordingOutputDirectoryChanged();
}




