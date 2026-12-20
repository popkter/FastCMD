#pragma once
#include <QObject>
#include <QVariant>
#include <QHash>
#include <QSize>

class RustBridge;
class AndroidController;
class ScrcpyDisplayController : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList displays READ displays NOTIFY changed)
    Q_PROPERTY(QString selectedId READ selectedId NOTIFY changed)
    Q_PROPERTY(bool loading READ loading NOTIFY changed)
    Q_PROPERTY(QString error READ error NOTIFY changed)
    Q_PROPERTY(bool deviceAvailable READ deviceAvailable NOTIFY changed)
    Q_PROPERTY(QString deviceSerial READ deviceSerial NOTIFY changed)
    Q_PROPERTY(QString projectionState READ projectionState NOTIFY changed)
public:
    explicit ScrcpyDisplayController(RustBridge *bridge, AndroidController *androidController, QObject *parent = nullptr);
    QVariantList displays() const { return m_displays; }
    QString selectedId() const { return QString::number(selectedDisplayId()); }
    int selectedDisplayId() const { return m_selections.value(m_serial, 0); }
    bool loading() const { return m_loading; }
    QString error() const { return m_error; }
    bool deviceAvailable() const { return !m_serial.isEmpty(); }
    QString deviceSerial() const { return m_serial; }
    QString projectionState() const { return m_projectionState; }
    QSize selectedDisplayResolution() const;
    void beginProjection();
    void projectionEmbedded();
    void projectionStopped();
    bool restorePreviousSelection();
    Q_INVOKABLE void setEnabled(bool enabled);
    Q_INVOKABLE bool selectAndroidDevice(const QString &serial);
    Q_INVOKABLE bool selectDisplay(const QString &value);
    Q_INVOKABLE void refreshDisplays();
    Q_INVOKABLE void refresh() { refreshDisplays(); }
    Q_INVOKABLE void shutdown();
signals:
    void changed();
    void projectionDeviceLost();
    void projectionRestored();
    void displayRequested(const QString &serial, int displayId);
private:
    void deviceChanged();
    bool applyDeviceSelection(const QString &serial);
    RustBridge *m_bridge;
    AndroidController *m_android;
    QVariantList m_displays;
    QHash<QString, int> m_selections;
    QString m_serial, m_error;
    QString m_projectionState, m_liveSerial, m_requestedSerial;
    int m_liveDisplayId = 0;
    bool m_enabled = false, m_loading = false, m_closed = false;
    quint64 m_generation = 0;
};

