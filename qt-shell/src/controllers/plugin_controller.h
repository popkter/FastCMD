#pragma once
#include <QObject>
#include <QVariant>
#include <QJsonObject>
#include <QSet>
class RustBridge;
class PluginController : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList plugins READ plugins NOTIFY changed)
public:
    explicit PluginController(RustBridge *bridge, QObject *parent = nullptr);
    QVariantList plugins() const { return m_plugins; }
    Q_INVOKABLE bool operate(const QString &plugin, const QString &action);
    Q_INVOKABLE QString browseExecutable(const QString &current) const;
    Q_INVOKABLE bool configureRuntime(const QString &plugin, const QString &provider,
        const QString &executable, const QString &scrcpy);
    Q_INVOKABLE void cancel(const QString &plugin);
    Q_INVOKABLE void shutdown();
    void refresh();
    bool mutating() const { return !m_busy.isEmpty(); }
signals:
    void changed();
    void completed(const QString &plugin, bool success, const QString &message);
private:
    void finish(const QString &id, bool ok, const QString &message);
    void updateRow(const QString &id, const QString &status, int progress, bool busy);
    RustBridge *m_bridge;
    QVariantList m_plugins;
    QHash<QString,QJsonObject> m_records;
    QSet<QString> m_busy;
    bool m_closed = false;
};

