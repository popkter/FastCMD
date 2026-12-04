#pragma once
#include <QObject>
#include <QVariant>
#include <QTimer>
#include <QJsonObject>

class RustBridge;
class AndroidController : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList androidDevices READ androidDevices NOTIFY stateChanged)
    Q_PROPERTY(QVariantList androidProcesses READ androidProcesses NOTIFY stateChanged)
    Q_PROPERTY(QVariantMap selectedAndroidDevice READ selectedAndroidDevice NOTIFY stateChanged)
    Q_PROPERTY(bool androidDeviceRefreshing READ androidDeviceRefreshing NOTIFY stateChanged)
public:
    explicit AndroidController(RustBridge *bridge, QObject *parent = nullptr);
    QVariantList androidDevices() const { return m_devices; }
    QVariantList androidProcesses() const { return {}; }
    QVariantMap selectedAndroidDevice() const;
    bool androidDeviceRefreshing() const { return m_manual && m_refreshing; }
    QString selectedSerial() const { return m_selected; }
    Q_INVOKABLE QVariantMap deviceForTool(const QString &toolId) const;
    Q_INVOKABLE QString availableDeviceForTool(const QString &toolId) const;
    Q_INVOKABLE void refreshDevices();
    Q_INVOKABLE void refreshAndroidDevices();
    Q_INVOKABLE void refreshAndroidProcesses(const QString &serial);
    Q_INVOKABLE void selectAndroidDevice(const QString &serial);
    Q_INVOKABLE void selectDeviceForTool(const QString &toolId, const QString &serial);
    Q_INVOKABLE void forgetTool(const QString &toolId);
    Q_INVOKABLE void stopAutoRefresh();
    Q_INVOKABLE void refreshPluginAvailability();
    Q_INVOKABLE void managePlugins() { emit pluginManagementRequested(); }
signals:
    void stateChanged();
    void pluginManagementRequested();
private:
    void poll();
    QVariantMap deviceState(const QString &serial) const;
    bool persist(const QString &toolId, const QString &serial);
    RustBridge *m_bridge;
    QTimer m_timer;
    QVariantList m_devices;
    QString m_selected;
    QJsonObject m_toolDevices;
    bool m_refreshing = false, m_manual = false, m_pluginMissing = false, m_stopped = false;
};

