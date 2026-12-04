#pragma once
#include <QObject>
#include <QColor>
#include <QVariant>
#include <QPointer>

class RustBridge;
class QWidget;
class AndroidController;
class PresetController : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool recording READ recording NOTIFY recordingChanged)
    Q_PROPERTY(bool exporting READ exporting NOTIFY exportingChanged)
    Q_PROPERTY(QString recordingStatus READ recordingStatus NOTIFY recordingStatusChanged)
    Q_PROPERTY(QString recordingOutputDirectory READ recordingOutputDirectory NOTIFY recordingOutputDirectoryChanged)
public:
    explicit PresetController(RustBridge *bridge, AndroidController *androidController, QObject *parent = nullptr);
    ~PresetController() override;
    bool recording() const { return m_recording; }
    bool exporting() const { return m_exporting; }
    QString recordingStatus() const { return m_status; }
    QString recordingOutputDirectory() const { return m_directory; }
    Q_INVOKABLE bool startScreenColorPicking(QObject *sourceWindow);
    Q_INVOKABLE QColor fromHex(const QString &text) const;
    Q_INVOKABLE QVariantMap toRgb(const QColor &color) const;
    Q_INVOKABLE QVariantMap toHsv(const QColor &color) const;
    Q_INVOKABLE QString toHex(const QColor &color) const;
    Q_INVOKABLE QString toArgb(const QColor &color) const;
    Q_INVOKABLE QColor fromRgb(int r, int g, int b, int a = 255) const;
    Q_INVOKABLE QColor fromHsv(int h, int s, int v, int a = 255) const;
    Q_INVOKABLE void copyToClipboard(const QString &text);
    Q_INVOKABLE bool startRecording(const QString &serial);
    Q_INVOKABLE void stopRecording();
    Q_INVOKABLE void saveRecording(const QString &parentPath);
    Q_INVOKABLE bool chooseRecordingDirectory();
    Q_INVOKABLE bool chooseRecordingOutputDirectory() { return chooseRecordingDirectory(); }
    Q_INVOKABLE void setRecordingOutputDirectory(const QString &path);
signals:
    void recordingChanged();
    void recordingError(const QString &message);
    void recordingSaved(const QString &folder);
    void exportingChanged();
    void recordingStatusChanged();
    void recordingOutputDirectoryChanged();
    void screenColorPicked(const QString &color);
    void screenColorPickingCancelled();
private:
    void setState(bool recording, bool exporting, const QString &message);
    void exportCapture();
    QPointer<QWidget> m_screenPicker;
    RustBridge *m_bridge;
    AndroidController *m_android;
    QString m_directory, m_status;
    bool m_recording = false, m_exporting = false, m_pending = false, m_exportPending = false;
};


