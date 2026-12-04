#pragma once

#include <QJsonObject>
#include <QLockFile>
#include <QObject>
#include <memory>

class SingleInstanceLock : public QObject {
    Q_OBJECT
public:
    explicit SingleInstanceLock(const QString &lockPath, QObject *parent = nullptr);
    ~SingleInstanceLock() override;
    bool tryAcquire();
    bool startActivationServer();
    bool activateRunningInstance(const QJsonObject &payload);

signals:
    void activationReceived(const QJsonObject &payload);

private:
    QString m_identity;
    std::unique_ptr<QLockFile> m_lock;
    quintptr m_mutex = 0;
    quintptr m_server = 0;
    bool m_acquired = false;
};
