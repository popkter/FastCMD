#include "rust_bridge.h"

#include <QMetaObject>
#include <QPointer>
#include <QRunnable>
#include <QScopeGuard>
#include <QSet>

#include <utility>
#include <vector>

namespace {
QString pluginInstallKey(const QJsonObject &args) {
    // Invalid requests must reach Rust's argument validation, including cancel.
    static const QSet<QString> kinds{
        QStringLiteral("python"), QStringLiteral("powershell"),
        QStringLiteral("android"), QStringLiteral("ffmpeg")};
    const auto kind = args.value(QStringLiteral("kind")).toString();
    return kinds.contains(kind) ? QStringLiteral("install_plugin:") + kind : QString{};
}

QString cancellableOpKey(const QString &method, const QJsonObject &args) {
    if (method == QLatin1String("update_download")) {
        return QStringLiteral("update_download");
    }
    if (method == QLatin1String("install_plugin")) {
        return pluginInstallKey(args);
    }
    if (method == QLatin1String("python_install_dependencies")) {
        return QStringLiteral("python_install_dependencies");
    }
    return {};
}

QString cancelTargetKey(const QString &method, const QJsonObject &args) {
    if (method == QLatin1String("update_cancel_download")) {
        return QStringLiteral("update_download");
    }
    if (method == QLatin1String("plugin_cancel_install")) {
        return pluginInstallKey(args);
    }
    if (method == QLatin1String("python_cancel_install")) {
        return QStringLiteral("python_install_dependencies");
    }
    return {};
}

QString cancelledMessageForKey(const QString &key) {
    if (key == QLatin1String("update_download")) {
        return QStringLiteral("下载已取消");
    }
    if (key == QLatin1String("python_install_dependencies")) {
        return QStringLiteral("依赖安装已取消");
    }
    if (key.startsWith(QLatin1String("install_plugin:"))) {
        return QStringLiteral("安装已取消");
    }
    return QStringLiteral("已取消");
}
} // namespace

RustBridge::RustBridge(QObject *parent) : QObject(parent) {
    m_rpcPool.setMaxThreadCount(8);
    m_controlPool.setMaxThreadCount(4);
    m_mediaPool.setMaxThreadCount(4);
    connect(this, &RustBridge::appEventReceived, this, [this](const QString &type, const QJsonValue &payload) {
        if (type != QLatin1String("plugin_state_changed")) return;
        const auto event = payload.toObject();
        const auto plugin = event.value(QStringLiteral("plugin")).toString();
        const bool busy = event.value(QStringLiteral("busy")).toBool();
        if (!busy) {
            m_cancellingByActivePlugin.remove(plugin);
        } else {
            // A progress event queued before cancellation may arrive after it.
            auto &cancelling = m_cancellingByActivePlugin[plugin];
            if (cancelling) return;
            std::lock_guard<std::mutex> lock(m_pendingOpsMutex);
            const auto cancelled = [this](const QString &key) {
                const auto op = m_pendingOps.constFind(key);
                return op != m_pendingOps.cend() && fastcmd_cancellation_is_cancelled(op->token.get());
            };
            cancelling = cancelled(QStringLiteral("install_plugin:") + plugin)
                || (plugin == QLatin1String("python") && cancelled(QStringLiteral("python_install_dependencies")));
        }
        emit pluginStatusChanged(plugin, busy, m_cancellingByActivePlugin.value(plugin)
            ? QStringLiteral("正在取消…") : event.value(QStringLiteral("status")).toString());
    });
}

RustBridge::~RustBridge() {
    shutdown();
}

bool RustBridge::initialize(const QString &resourcesDir, const QString &dataDir, QString *errorOut) {
    shutdown();
    m_cancellingByActivePlugin.clear();
    std::unique_lock<std::shared_mutex> lock(m_handleMutex);
    m_shuttingDown.store(false, std::memory_order_release);
    const QByteArray resUtf8 = resourcesDir.toUtf8();
    const QByteArray dataUtf8 = dataDir.toUtf8();
    char *err = nullptr;
    m_handle = fastcmd_create(
        resUtf8.constData(),
        dataUtf8.isEmpty() ? nullptr : dataUtf8.constData(),
        &RustBridge::handleEventCallback,
        this,
        &err);
    if (!m_handle) {
        if (errorOut) {
            *errorOut = err ? QString::fromUtf8(err) : QStringLiteral("Failed to initialize Rust backend");
        }
        if (err) {
            fastcmd_free_string(err);
        }
        return false;
    }
    if (err) {
        fastcmd_free_string(err);
    }
    fastcmd_set_session_callbacks(
        m_handle,
        &RustBridge::handleConsoleDeltaCallback,
        &RustBridge::handleTerminalDataCallback,
        this);
    return true;
}

void RustBridge::shutdown() {
    m_shuttingDown.store(true, std::memory_order_release);
    {
        // A proxy or filmstrip holds a shared lock through its blocking FFI
        // call. Signal it now, before waiting for exclusive handle ownership.
        std::shared_lock lock(m_handleMutex);
        if (m_handle) fastcmd_video_request_shutdown(m_handle);
    }
    QHash<QString, PendingOperation> pending;
    {
        std::lock_guard<std::mutex> lock(m_pendingOpsMutex);
        pending.swap(m_pendingOps);
        for (const auto &operation : std::as_const(pending)) {
            fastcmd_cancellation_cancel(operation.token.get());
        }
    }
    for (auto it = pending.begin(); it != pending.end(); ++it) {
        if (it->queuedReply)
            it->queuedReply({false, {}, QStringLiteral("cancelled"), cancelledMessageForKey(it.key())});
    }
    m_controlPool.clear();
    m_mediaPool.clear();
    m_rpcPool.clear();
    FastCmdHandle *handle = nullptr;
    {
        std::unique_lock<std::shared_mutex> lock(m_handleMutex);
        handle = m_handle;
        if (handle) {
            fastcmd_set_stream_callbacks(handle, nullptr, nullptr, nullptr);
        }
        m_handle = nullptr;
    }
    if (handle) {
        fastcmd_destroy(handle);
    }
    m_controlPool.waitForDone();
    m_mediaPool.waitForDone();
    m_rpcPool.waitForDone();
}

QThreadPool &RustBridge::poolForMethod(const QString &method) const {
    static const QSet<QString> controlMethods{
        QStringLiteral("stop_tool"),
        QStringLiteral("stop_scrcpy_window_session"),
        QStringLiteral("cancel_replacement"),
        QStringLiteral("recording_stop"),
        QStringLiteral("recording_discard"),
        QStringLiteral("android_stop_services"),
    };
    static const QSet<QString> mediaMethods{
        QStringLiteral("video_probe"),
        QStringLiteral("video_prepare_proxy"),
        QStringLiteral("video_scrub"),
        QStringLiteral("video_request_filmstrip"),
    };
    if (controlMethods.contains(method)) {
        return m_controlPool;
    }
    if (mediaMethods.contains(method)) {
        return m_mediaPool;
    }
    return m_rpcPool;
}

std::optional<RustResult> RustBridge::prepareInvocation(
    const QString &method, const QJsonObject &args, Invocation &op, Delivery *reply) const {
    const QString cancelKey = cancelTargetKey(method, args);
    if (!cancelKey.isEmpty()) {
        Delivery cancelled;
        Cancellation running;
        {
            std::lock_guard<std::mutex> lock(m_pendingOpsMutex);
            auto target = m_pendingOps.find(cancelKey);
            if (target == m_pendingOps.end()) {
                return RustResult{true, false, {}, {}};
            }
            fastcmd_cancellation_cancel(target->token.get());
            if (target->queuedReply) {
                // The worker clears task under this lock before it can finish
                // and auto-delete. If already dequeued, it will see no match.
                if (target->task && m_rpcPool.tryTake(target->task)) {
                    delete target->task;
                }
                cancelled = std::move(target->queuedReply);
                m_pendingOps.erase(target);
            } else if (method != QLatin1String("update_cancel_download")) {
                running = target->token;
            }
        }
        if (cancelled) {
            cancelled({false, {}, QStringLiteral("cancelled"), cancelledMessageForKey(cancelKey)});
        } else if (running) {
            const auto plugin = method == QLatin1String("python_cancel_install")
                ? QStringLiteral("python") : args.value(QStringLiteral("kind")).toString();
            auto *bridge = const_cast<RustBridge *>(this);
            // Signal only an already visible mutation. Cancellation during
            // handoff may never generate a Rust busy/idle event pair.
            QMetaObject::invokeMethod(bridge, [bridge, plugin, cancelKey, running] {
                auto active = bridge->m_cancellingByActivePlugin.find(plugin);
                if (active == bridge->m_cancellingByActivePlugin.end() || active.value()) return;
                {
                    std::lock_guard<std::mutex> lock(bridge->m_pendingOpsMutex);
                    const auto current = bridge->m_pendingOps.constFind(cancelKey);
                    if (current == bridge->m_pendingOps.cend() || current->token != running) return;
                }
                active.value() = true;
                emit bridge->pluginStatusChanged(plugin, true, QStringLiteral("正在取消…"));
            });
        }
        return RustResult{true, true, {}, {}};
    }
    op.key = cancellableOpKey(method, args);
    if (!op.key.isEmpty()) {
        std::lock_guard<std::mutex> lock(m_pendingOpsMutex);
        if (m_shuttingDown.load(std::memory_order_acquire)) {
            return RustResult{false, {}, QStringLiteral("closed"), QStringLiteral("RustBridge is closing")};
        }
        // Both Python operations mutate the same runtime and share one status
        // row. Reserve it before queueing, but keep distinct cancellation keys.
        const auto runtime = QStringLiteral("install_plugin:python");
        const auto dependencies = QStringLiteral("python_install_dependencies");
        const bool pythonConflict = (op.key == runtime && m_pendingOps.contains(dependencies))
            || (op.key == dependencies && m_pendingOps.contains(runtime));
        if (m_pendingOps.contains(op.key) || pythonConflict) {
            return RustResult{false, {}, QStringLiteral("busy"), QStringLiteral("同类任务正在进行中")};
        }
        op.token = Cancellation(fastcmd_cancellation_create(), fastcmd_cancellation_free);
        m_pendingOps.insert(op.key, PendingOperation{op.token, reply ? std::move(*reply) : Delivery{}});
    }
    return std::nullopt;
}

RustResult RustBridge::invoke(const QString &method, const QJsonObject &args) const {
    Invocation op;
    if (auto result = prepareInvocation(method, args, op)) {
        return *result;
    }
    return invokePrepared(method, args, op);
}

RustResult RustBridge::invokePrepared(
    const QString &method, const QJsonObject &args, const Invocation &op) const {
    const auto unregister = qScopeGuard([this, &op] {
        if (op.token) {
            std::lock_guard<std::mutex> lock(m_pendingOpsMutex);
            auto current = m_pendingOps.find(op.key);
            if (current != m_pendingOps.end() && current->token == op.token) {
                m_pendingOps.erase(current);
            }
        }
    });
    if (op.token && fastcmd_cancellation_is_cancelled(op.token.get())) {
        return {false, {}, QStringLiteral("cancelled"), cancelledMessageForKey(op.key)};
    }
    RustResult out;
    std::shared_lock<std::shared_mutex> lock(m_handleMutex);
    if (!m_handle) {
        out.errorCode = QStringLiteral("closed");
        out.errorMessage = QStringLiteral("Rust backend is not initialized");
        return out;
    }
    const QByteArray methodUtf8 = method.toUtf8();
    const QByteArray argsUtf8 = QJsonDocument(args).toJson(QJsonDocument::Compact);
    char *raw = op.token
        ? fastcmd_invoke_cancellable(m_handle, methodUtf8.constData(), argsUtf8.constData(), op.token.get())
        : fastcmd_invoke(m_handle, methodUtf8.constData(), argsUtf8.constData());
    if (!raw) {
        out.errorCode = QStringLiteral("ffi");
        out.errorMessage = QStringLiteral("Null response from fastcmd_invoke");
        return out;
    }
    const QByteArray bytes(raw);
    fastcmd_free_string(raw);

    QJsonParseError parseError{};
    const QJsonDocument doc = QJsonDocument::fromJson(bytes, &parseError);
    if (parseError.error != QJsonParseError::NoError || !doc.isObject()) {
        out.errorCode = QStringLiteral("json");
        out.errorMessage = parseError.errorString();
        return out;
    }
    const QJsonObject obj = doc.object();
    if (obj.contains(QStringLiteral("ok"))) {
        out.ok = true;
        out.value = obj.value(QStringLiteral("ok"));
        return out;
    }
    const QJsonObject errObj = obj.value(QStringLiteral("error")).toObject();
    out.ok = false;
    out.errorCode = errObj.value(QStringLiteral("code")).toString(QStringLiteral("error"));
    out.errorMessage = errObj.value(QStringLiteral("message")).toString(QStringLiteral("Unknown Rust error"));
    return out;
}

void RustBridge::invokeAsync(
    const QString &method,
    const QJsonObject &args,
    QObject *context,
    std::function<void(const RustResult &)> callback,
    std::function<void()> onRegistered) const {
    QPointer<QObject> guard(context ? context : const_cast<RustBridge *>(this));
    Delivery deliver = [guard, cb = std::move(callback)](RustResult result) mutable {
        if (!guard || !cb) {
            return;
        }
        QMetaObject::invokeMethod(
            guard.data(),
            [guard, cb = std::move(cb), result = std::move(result)] {
                if (guard) {
                    cb(result);
                }
            },
            Qt::QueuedConnection);
    };
    Invocation op;
    if (auto result = prepareInvocation(method, args, op, &deliver)) {
        deliver(std::move(*result));
        return;
    }
    QPointer<const RustBridge> self(this);
    if (onRegistered) {
        onRegistered();
        if (!self) return;
    }
    if (op.token) {
        std::lock_guard<std::mutex> lock(m_pendingOpsMutex);
        auto pending = m_pendingOps.find(op.key);
        // A direct signal handler may have cancelled or even retried already.
        if (pending == m_pendingOps.end() || pending->token != op.token) return;
        pending->task = QRunnable::create([this, method, args, op = std::move(op)] {
            Delivery reply;
            {
                std::lock_guard<std::mutex> claim(m_pendingOpsMutex);
                auto current = m_pendingOps.find(op.key);
                if (current == m_pendingOps.end() || current->token != op.token) return;
                current->task = nullptr;
                reply = std::exchange(current->queuedReply, {});
            }
            reply(invokePrepared(method, args, op));
        });
        m_rpcPool.start(pending->task);
        return;
    }
    poolForMethod(method).start(
        [self, method, args, op = std::move(op), deliver = std::move(deliver)]() mutable {
            if (self) {
                deliver(self->invokePrepared(method, args, op));
            } else {
                deliver({false, {}, QStringLiteral("closed"), QStringLiteral("RustBridge destroyed")});
            }
        });
}

void RustBridge::requestFilmstripAsync(
    const QVector<double> &times,
    quint32 height,
    QObject *context,
    std::function<void(bool ok, const QVector<RustFilmstripFrame> &frames, const QString &errorMessage)> callback,
    std::shared_ptr<std::atomic<bool>> cancelled) const {
    QPointer<QObject> guard(context ? context : const_cast<RustBridge *>(this));
    QPointer<const RustBridge> self(this);
    m_mediaPool.start([self, guard, times, height, cb = std::move(callback),
                       cancelled = std::move(cancelled)]() mutable {
        const auto isCancelled = [&cancelled]() {
            return cancelled && cancelled->load(std::memory_order_acquire);
        };
        bool ok = false;
        QVector<RustFilmstripFrame> frames;
        QString error;
        if (isCancelled()) {
            error = QStringLiteral("Cancelled");
        } else if (!self) {
            error = QStringLiteral("RustBridge destroyed");
        } else {
            std::vector<double> input;
            input.reserve(static_cast<size_t>(times.size()));
            for (double time : times) input.push_back(time);
            FastCmdFilmstripFrame *rawFrames = nullptr;
            size_t frameCount = 0;
            char *rawError = nullptr;
            int32_t status = -1;
            {
                std::shared_lock<std::shared_mutex> lock(self->m_handleMutex);
                if (self->m_handle && !isCancelled()) {
                    status = fastcmd_video_request_filmstrip(
                        self->m_handle, input.data(), input.size(), height,
                        &rawFrames, &frameCount, &rawError);
                }
            }
            if (status == 1) {
                if (isCancelled()) {
                    error = QStringLiteral("Cancelled");
                } else {
                    ok = true;
                    frames.reserve(static_cast<qsizetype>(frameCount));
                    for (size_t i = 0; i < frameCount; ++i) {
                        if (isCancelled()) {
                            ok = false;
                            frames.clear();
                            error = QStringLiteral("Cancelled");
                            break;
                        }
                        RustFilmstripFrame frame;
                        frame.time = rawFrames[i].time;
                        if (rawFrames[i].bytes && rawFrames[i].len > 0) {
                            frame.image.loadFromData(
                                rawFrames[i].bytes, static_cast<int>(rawFrames[i].len), "PNG");
                        }
                        frames.append(std::move(frame));
                    }
                }
                fastcmd_free_filmstrip(rawFrames, frameCount);
            } else if (status == 0) {
                error = rawError ? QString::fromUtf8(rawError)
                                 : QStringLiteral("Failed to generate filmstrip");
            } else {
                error = isCancelled() ? QStringLiteral("Cancelled") : QStringLiteral("Rust backend is not initialized");
            }
            if (rawError) {
                fastcmd_free_string(rawError);
            }
        }
        if (!guard) {
            return;
        }
        QMetaObject::invokeMethod(
            guard.data(),
            [guard, cb = std::move(cb), ok, frames = std::move(frames), error = std::move(error)]() mutable {
                if (guard && cb) {
                    cb(ok, frames, error);
                }
            },
            Qt::QueuedConnection);
    });
}

QImage RustBridge::videoFrame(const QString &frameId) const {
    std::shared_lock<std::shared_mutex> lock(m_handleMutex);
    if (!m_handle || frameId.isEmpty()) {
        return {};
    }
    const QByteArray idUtf8 = frameId.toUtf8();
    uint8_t *bytes = nullptr;
    size_t len = 0;
    uint32_t width = 0;
    uint32_t height = 0;
    if (!fastcmd_video_get_frame(m_handle, idUtf8.constData(), &bytes, &len, &width, &height)) {
        return {};
    }
    QImage image;
    if (bytes && len > 0) {
        image.loadFromData(bytes, static_cast<int>(len), "PNG");
        fastcmd_free_bytes(bytes, len);
    }
    return image;
}

void RustBridge::handleEventCallback(void *userData, const char *eventJson) {
    if (!userData || !eventJson) {
        return;
    }
    auto *bridge = static_cast<RustBridge *>(userData);
    if (bridge->m_shuttingDown.load(std::memory_order_acquire)) {
        return;
    }
    QByteArray copy(eventJson);
    QMetaObject::invokeMethod(
        bridge,
        [bridge, copy = std::move(copy)]() {
            QJsonParseError err{};
            const QJsonDocument doc = QJsonDocument::fromJson(copy, &err);
            if (err.error != QJsonParseError::NoError || !doc.isObject()) {
                return;
            }
            const QJsonObject obj = doc.object();
            const QString type = obj.value(QStringLiteral("type")).toString();
            const QJsonValue payload = obj.value(QStringLiteral("payload"));
            if (!type.isEmpty()) {
                emit bridge->appEventReceived(type, payload);
            }
        },
        Qt::QueuedConnection);
}

void RustBridge::handleConsoleDeltaCallback(
    void *userData,
    const char *toolId,
    size_t toolIdLen,
    int32_t reset,
    size_t trimmedCount,
    const FastCmdConsoleLine *lines,
    size_t lineCount) {
    if (!userData || (!toolId && toolIdLen != 0) || (!lines && lineCount != 0)) {
        return;
    }
    auto *bridge = static_cast<RustBridge *>(userData);
    if (bridge->m_shuttingDown.load(std::memory_order_acquire)) {
        return;
    }
    const QString toolIdString = (toolId && toolIdLen > 0)
        ? QString::fromUtf8(toolId, static_cast<qsizetype>(toolIdLen))
        : QString();
    QVector<RustConsoleLine> copied;
    copied.reserve(static_cast<qsizetype>(lineCount));
    for (size_t i = 0; i < lineCount; ++i) {
        const FastCmdConsoleLine &line = lines[i];
        RustConsoleLine entry;
        entry.seq = static_cast<qint64>(line.seq);
        if (line.text && line.text_len > 0) {
            entry.text = QString::fromUtf8(line.text, static_cast<qsizetype>(line.text_len));
        }
        copied.append(std::move(entry));
    }
    const bool resetFlag = reset != 0;
    QMetaObject::invokeMethod(
        bridge,
        [bridge, toolIdString, resetFlag, trimmedCount, copied = std::move(copied)]() {
            emit bridge->consoleDeltaReceived(
                toolIdString, resetFlag, static_cast<qsizetype>(trimmedCount), copied);
        },
        Qt::QueuedConnection);
}

void RustBridge::handleTerminalDataCallback(
    void *userData,
    const char *tabId,
    size_t tabIdLen,
    uint64_t generation,
    const uint8_t *data,
    size_t dataLen) {
    if (!userData || (!tabId && tabIdLen != 0) || (!data && dataLen != 0)) {
        return;
    }
    auto *bridge = static_cast<RustBridge *>(userData);
    if (bridge->m_shuttingDown.load(std::memory_order_acquire)) {
        return;
    }
    const QString tab = (tabId && tabIdLen > 0)
        ? QString::fromUtf8(tabId, static_cast<qsizetype>(tabIdLen))
        : QString();
    const QString payload = (data && dataLen > 0)
        ? QString::fromUtf8(reinterpret_cast<const char *>(data), static_cast<qsizetype>(dataLen))
        : QString();
    QMetaObject::invokeMethod(
        bridge,
        [bridge, tab, payload, generation]() {
            emit bridge->terminalDataReceived(tab, payload, generation);
        },
        Qt::QueuedConnection);
}
