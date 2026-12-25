#pragma once

#include <QHash>
#include <QImage>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonValue>
#include <QObject>
#include <QString>
#include <QThreadPool>
#include <QVector>

#include <atomic>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <shared_mutex>

#include "fastcmd_ffi.h"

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

struct RustConsoleLine {
    qint64 seq = -1;
    QString text;
};

struct RustFilmstripFrame {
    double time = 0.0;
    QImage image;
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

    /// `callback` is queued on the context's thread. An optional `onRegistered`
    /// runs synchronously after admission and before the worker may start.
    void invokeAsync(
        const QString &method,
        const QJsonObject &args,
        QObject *context,
        std::function<void(const RustResult &)> callback,
        std::function<void()> onRegistered = {}) const;

    /// Binary fast-path filmstrip request: PNG bytes are decoded on the media pool thread.
    void requestFilmstripAsync(
        const QVector<double> &times,
        quint32 height,
        QObject *context,
        std::function<void(bool ok, const QVector<RustFilmstripFrame> &frames, const QString &errorMessage)> callback,
        std::shared_ptr<std::atomic<bool>> cancelled = {}) const;

    /// Fast-path binary PNG lookup from Rust VideoFrameCache.
    QImage videoFrame(const QString &frameId) const;

signals:
    void appEventReceived(const QString &eventType, const QJsonValue &payload);
    void pluginStatusChanged(const QString &plugin, bool busy, const QString &status);
    void consoleDeltaReceived(const QString &toolId, bool reset, qsizetype trimmedCount, const QVector<RustConsoleLine> &lines);
    void terminalDataReceived(const QString &tabId, const QString &data, quint64 generation);

private:
    friend struct RustBridgeTestAccess;
    using Cancellation = std::shared_ptr<FastCmdCancellation>;
    struct Invocation {
        QString key;
        Cancellation token;
    };
    using Delivery = std::function<void(RustResult)>;
    struct PendingOperation {
        Cancellation token;
        // Only a queued async operation has a reply. The worker and the
        // cancelling thread claim it exclusively under m_pendingOpsMutex.
        Delivery queuedReply;
        QRunnable *task = nullptr;
    };
    // Register or cancel on the submitting thread. An immediate result skips the pool.
    std::optional<RustResult> prepareInvocation(
        const QString &method, const QJsonObject &args, Invocation &op, Delivery *reply = nullptr) const;
    RustResult invokePrepared(
        const QString &method, const QJsonObject &args, const Invocation &op) const;
    QThreadPool &poolForMethod(const QString &method) const;
    static void handleEventCallback(void *userData, const char *eventJson);
    static void handleConsoleDeltaCallback(
        void *userData,
        const char *toolId,
        size_t toolIdLen,
        int32_t reset,
        size_t trimmedCount,
        const FastCmdConsoleLine *lines,
        size_t lineCount);
    static void handleTerminalDataCallback(
        void *userData,
        const char *tabId,
        size_t tabIdLen,
        uint64_t generation,
        const uint8_t *data,
        size_t dataLen);
    mutable std::shared_mutex m_handleMutex;
    mutable std::mutex m_pendingOpsMutex;
    mutable QHash<QString, PendingOperation> m_pendingOps;
    // Bridge-thread only. Entries exist between Rust's busy and idle events.
    QHash<QString, bool> m_cancellingByActivePlugin;
    mutable QThreadPool m_rpcPool;
    mutable QThreadPool m_controlPool;
    mutable QThreadPool m_mediaPool;
    std::atomic<bool> m_shuttingDown{false};
    FastCmdHandle *m_handle = nullptr;
};
