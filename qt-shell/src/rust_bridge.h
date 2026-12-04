#pragma once

#include <QImage>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonValue>
#include <QObject>
#include <QString>

#include <atomic>
#include <functional>
#include <shared_mutex>

#include "poptools_ffi.h"

struct RustResult {
    bool ok = false;
    QJsonValue value;
    QString errorCode;
    QString errorMessage;

    QJsonObject object() const { return value.toObject(); }
    QJsonArray array() const { return value.toArray(); }
    QString stringValue() const { return value.toString(); }
    bool boolValue(bool fallback = false) const { return value.isBool() ? value.toBool() : fallback; }
};

class RustBridge : public QObject {
    Q_OBJECT

public:
    explicit RustBridge(QObject *parent = nullptr);
    ~RustBridge() override;

    bool initialize(const QString &resourcesDir, const QString &dataDir = QString(), QString *errorOut = nullptr);
    void shutdown();
    bool isReady() const { return m_handle != nullptr; }

    /// Synchronous RPC call (thread-safe; may be called from Qt main thread for fast ops
    /// or worker threads for long-running ops).
    RustResult invoke(const QString &method, const QJsonObject &args = QJsonObject()) const;

    /// Asynchronous RPC call executed on a background thread; `callback` runs on the Qt main thread.
    void invokeAsync(
        const QString &method,
        const QJsonObject &args,
        QObject *context,
        std::function<void(const RustResult &)> callback) const;

    /// Fast-path binary PNG lookup from Rust VideoFrameCache.
    QImage videoFrame(const QString &frameId) const;

signals:
    void appEventReceived(const QString &eventType, const QJsonValue &payload);

private:
    static void handleEventCallback(void *userData, const char *eventJson);
    mutable std::shared_mutex m_handleMutex;
    std::atomic<bool> m_shuttingDown{false};
    PopToolsHandle *m_handle = nullptr;
};
