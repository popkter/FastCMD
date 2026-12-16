#pragma once
#include <QObject>
#include <QVariant>
#include <QTimer>
#include <QJsonObject>

class RustBridge;
class AndroidController : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList androidDevices READ androidDevices NOTIFY stateChanged)
    Q_PROPERTY(QVariantList androidProcesses READ androidProcesses NOTIFY processesChanged)
    Q_PROPERTY(QVariantList processes READ androidProcesses NOTIFY processesChanged)
    Q_PROPERTY(QString processSerial READ processSerial NOTIFY processesChanged)
    Q_PROPERTY(QString processError READ processError NOTIFY processesChanged)
    Q_PROPERTY(bool processRefreshing READ processRefreshing NOTIFY processesChanged)
    Q_PROPERTY(QVariantMap selectedAndroidDevice READ selectedAndroidDevice NOTIFY stateChanged)
    Q_PROPERTY(bool androidDeviceRefreshing READ androidDeviceRefreshing NOTIFY stateChanged)
public:
    explicit AndroidController(RustBridge *bridge, QObject *parent = nullptr);
    QVariantList androidDevices() const { return m_devices; }
    QVariantList androidProcesses() const { return m_processes; }
    QString processSerial() const { return m_processSerial; }
    QString processError() const { return m_processError; }
    bool processRefreshing() const { return m_processRefreshing; }
    QVariantMap selectedAndroidDevice() const;
    bool androidDeviceRefreshing() const { return m_manual && m_refreshing; }
    QString selectedSerial() const { return m_selected; }
    Q_INVOKABLE QVariantMap deviceForTool(const QString &toolId) const;
    Q_INVOKABLE QString availableDeviceForTool(const QString &toolId) const;
    Q_INVOKABLE void refreshDevices();
    Q_INVOKABLE void refreshAndroidDevices();
    Q_INVOKABLE void refreshAndroidProcesses(const QString &serial);
    Q_INVOKABLE void refreshProcesses(const QString &serial) { refreshAndroidProcesses(serial); }
    Q_INVOKABLE void selectAndroidDevice(const QString &serial);
    Q_INVOKABLE void selectDeviceForTool(const QString &toolId, const QString &serial);
    Q_INVOKABLE void forgetTool(const QString &toolId);
    Q_INVOKABLE void stopAutoRefresh();
    Q_INVOKABLE void refreshPluginAvailability();
    Q_INVOKABLE void managePlugins() { emit pluginManagementRequested(); }
signals:
    void stateChanged();
    void processesChanged();
    void pluginManagementRequested();
private:
    friend struct AndroidControllerTestAccess;
    void poll();
    void reconcileSelection();
    QVariantMap deviceState(const QString &serial) const;
    bool persist(const QString &toolId, const QString &serial);
    RustBridge *m_bridge;
    QTimer m_timer;
    QVariantList m_devices, m_processes;
    quint64 m_processGeneration = 0;
    QString m_preferredSerial, m_selected, m_processSerial, m_processError;
    bool m_processRefreshing = false;
    QJsonObject m_toolDevices;
    bool m_refreshing = false, m_manual = false, m_pluginMissing = false, m_stopped = false;
};
