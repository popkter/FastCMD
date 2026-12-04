#include "preset_controller.h"
#include "android_controller.h"
#include "rust_bridge.h"
#include <QClipboard>
#include <QApplication>
#include <QCursor>
#include <QKeyEvent>
#include <QMouseEvent>
#include <QPainter>
#include <QScreen>
#include <QTimer>
#include <QWidget>
#include <QWindow>
#include <QSet>
#include <functional>
#include <QDir>
#include <QFileDialog>
#include <QGuiApplication>
#include <QStandardPaths>
#include <algorithm>

namespace {
class ScreenColorPickerOverlay final : public QWidget {
public:
    ScreenColorPickerOverlay(QObject *source, std::function<void(QColor)> completed)
        : QWidget(nullptr, Qt::FramelessWindowHint | Qt::WindowStaysOnTopHint | Qt::Tool),
          m_sourceWindow(qobject_cast<QWindow *>(source)),
          m_sourceWidget(qobject_cast<QWidget *>(source)), m_completed(std::move(completed)) {
        if (!m_sourceWindow && !m_sourceWidget) {
            m_sourceWindow = QGuiApplication::focusWindow();
            if (!m_sourceWindow) m_sourceWidget = QApplication::activeWindow();
        }
        setMouseTracking(true);
        setFocusPolicy(Qt::StrongFocus);
        setCursor(Qt::CrossCursor);
        setAttribute(Qt::WA_DeleteOnClose);
    }
    ~ScreenColorPickerOverlay() override { restore(); }

    void begin() {
        QSet<QWindow *> widgetWindows;
        for (auto *widget : QApplication::topLevelWidgets()) {
            if (widget == this || !widget->isVisible()) continue;
            m_widgets.append({widget, widget->windowState()});
            if (widget->windowHandle()) widgetWindows.insert(widget->windowHandle());
        }
        for (auto *window : QGuiApplication::topLevelWindows()) {
            if (window->isVisible() && !widgetWindows.contains(window))
                m_windows.append({window, window->visibility()});
        }
        for (const auto &entry : m_widgets) if (entry.widget) entry.widget->hide();
        for (const auto &entry : m_windows) if (entry.window) entry.window->hide();
        QTimer::singleShot(120, this, [this] { capture(); });
    }
protected:
    void paintEvent(QPaintEvent *) override {
        QPainter painter(this);
        painter.drawImage(QPoint(), m_desktop);
        const auto global = QCursor::pos();
        const auto *screen = screenAt(global);
        if (!screen) return;
        const QPoint pixel = pixelAt(*screen, global);
        const QColor color = screen->image.pixelColor(pixel);
        constexpr int cells = 11, zoom = 12, side = cells * zoom;
        constexpr int badgeHeight = 44, margin = 8, width = 176, height = side + badgeHeight + margin * 2;
        const QRect bounds = screen->geometry.translated(-geometry().topLeft());
        QPoint origin = global - geometry().topLeft() + QPoint(20, 20);
        if (origin.x() + width > bounds.right()) origin.setX(global.x() - geometry().x() - width - 20);
        if (origin.y() + height > bounds.bottom()) origin.setY(global.y() - geometry().y() - height - 20);
        origin.setX(std::clamp(origin.x(), bounds.left(), std::max(bounds.left(), bounds.right() - width + 1)));
        origin.setY(std::clamp(origin.y(), bounds.top(), std::max(bounds.top(), bounds.bottom() - height + 1)));
        painter.setRenderHint(QPainter::Antialiasing);
        painter.setPen(QPen(Qt::white, 1));
        painter.setBrush(QColor(28, 28, 32, 245));
        painter.drawRoundedRect(QRect(origin, QSize(width, height)), 9, 9);
        const QPoint grid = origin + QPoint((width - side) / 2, margin);
        painter.setRenderHint(QPainter::Antialiasing, false);
        for (int y = 0; y < cells; ++y) {
            for (int x = 0; x < cells; ++x) {
                const auto sample = QPoint(std::clamp(pixel.x() + x - cells / 2, 0, screen->image.width() - 1),
                    std::clamp(pixel.y() + y - cells / 2, 0, screen->image.height() - 1));
                const QRect rect(grid + QPoint(x * zoom, y * zoom), QSize(zoom, zoom));
                painter.fillRect(rect, screen->image.pixelColor(sample));
                painter.setPen(QColor(0, 0, 0, 85));
                painter.drawRect(rect.adjusted(0, 0, -1, -1));
            }
        }
        const QRect center(grid + QPoint(cells / 2 * zoom, cells / 2 * zoom), QSize(zoom, zoom));
        painter.setBrush(Qt::NoBrush);
        painter.setPen(QPen(Qt::black, 3)); painter.drawRect(center);
        painter.setPen(QPen(Qt::white, 1)); painter.drawRect(center);
        const QRect badge(origin + QPoint(margin, side + margin), QSize(width - margin * 2, badgeHeight));
        painter.setRenderHint(QPainter::Antialiasing);
        painter.setPen(Qt::NoPen);
        painter.setBrush(QColor(48, 48, 54));
        painter.drawRoundedRect(badge, 16, 16);
        painter.setPen(Qt::white);
        painter.drawText(badge, Qt::AlignCenter, color.name(QColor::HexRgb).toUpper() + QLatin1Char('\n')
            + QStringLiteral("RGB(%1, %2, %3)").arg(color.red()).arg(color.green()).arg(color.blue()));
    }
    void mouseMoveEvent(QMouseEvent *) override { update(); }
    void mousePressEvent(QMouseEvent *event) override {
        if (event->button() == Qt::RightButton) { finish({}); return; }
        if (event->button() == Qt::LeftButton) {
            const auto global = event->globalPosition().toPoint();
            if (const auto *screen = screenAt(global)) finish(screen->image.pixelColor(pixelAt(*screen, global)));
        }
    }
    void keyPressEvent(QKeyEvent *event) override {
        if (event->key() == Qt::Key_Escape) finish({});
        else QWidget::keyPressEvent(event);
    }
    void closeEvent(QCloseEvent *event) override {
        complete({});
        QWidget::closeEvent(event);
    }
private:
    struct Screenshot { QRect geometry; QImage image; qreal dpr; };
    struct HiddenWindow { QPointer<QWindow> window; QWindow::Visibility visibility; };
    struct HiddenWidget { QPointer<QWidget> widget; Qt::WindowStates state; };
    void capture() {
        QRect virtualGeometry;
        for (auto *screen : QGuiApplication::screens()) {
            const auto pixmap = screen->grabWindow(0);
            if (pixmap.isNull()) continue;
            auto image = pixmap.toImage();
            image.setDevicePixelRatio(1);
            m_screens.append({screen->geometry(), image, pixmap.devicePixelRatio()});
            virtualGeometry = virtualGeometry.united(screen->geometry());
        }
        if (m_screens.isEmpty() || virtualGeometry.isEmpty()) { finish({}); return; }
        m_desktop = QImage(virtualGeometry.size(), QImage::Format_RGB32);
        if (m_desktop.isNull()) { finish({}); return; }
        m_desktop.fill(Qt::black);
        {
            QPainter painter(&m_desktop);
            for (const auto &screen : m_screens)
                painter.drawImage(screen.geometry.translated(-virtualGeometry.topLeft()), screen.image);
        }
        setGeometry(virtualGeometry);
        show(); raise(); activateWindow(); setFocus();
        grabMouse(); grabKeyboard();
    }
    const Screenshot *screenAt(const QPoint &global) const {
        for (const auto &screen : m_screens) if (screen.geometry.contains(global)) return &screen;
        return nullptr;
    }
    static QPoint pixelAt(const Screenshot &screen, const QPoint &global) {
        const QPointF offset = QPointF(global - screen.geometry.topLeft()) * screen.dpr;
        return QPoint(std::clamp(qRound(offset.x()), 0, screen.image.width() - 1),
            std::clamp(qRound(offset.y()), 0, screen.image.height() - 1));
    }
    void restore() {
        if (m_restored) return;
        m_restored = true;
        for (const auto &entry : m_windows) if (entry.window) entry.window->setVisibility(entry.visibility);
        for (const auto &entry : m_widgets) if (entry.widget) { entry.widget->setWindowState(entry.state); entry.widget->show(); }
        if (m_sourceWindow) { m_sourceWindow->raise(); m_sourceWindow->requestActivate(); }
        else if (m_sourceWidget) { m_sourceWidget->raise(); m_sourceWidget->activateWindow(); }
    }
    void complete(const QColor &color) {
        if (m_finished) return;
        m_finished = true;
        releaseKeyboard(); releaseMouse(); hide();
        restore();
        m_completed(color);
    }
    void finish(const QColor &color) { complete(color); close(); }
    QList<Screenshot> m_screens;
    QList<HiddenWindow> m_windows;
    QList<HiddenWidget> m_widgets;
    QImage m_desktop;
    QPointer<QWindow> m_sourceWindow;
    QPointer<QWidget> m_sourceWidget;
    std::function<void(QColor)> m_completed;
    bool m_finished = false, m_restored = false;
};
}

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
PresetController::~PresetController() { delete m_screenPicker.data(); }
bool PresetController::startScreenColorPicking(QObject *sourceWindow) {
    if (m_screenPicker) return false;
    auto *overlay = new ScreenColorPickerOverlay(sourceWindow, [this](const QColor &color) {
        m_screenPicker.clear();
        if (color.isValid()) emit screenColorPicked(color.name(QColor::HexRgb).toUpper());
        else emit screenColorPickingCancelled();
    });
    m_screenPicker = overlay;
    overlay->begin();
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




