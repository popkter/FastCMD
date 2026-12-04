#include "rust_bridge.h"

#include <QMetaObject>
#include <QPointer>
#include <QThread>

#include <thread>

RustBridge::RustBridge(QObject *parent) : QObject(parent) {}

RustBridge::~RustBridge() {
    shutdown();
}

bool RustBridge::initialize(const QString &resourcesDir, const QString &dataDir, QString *errorOut) {
    shutdown();
    std::unique_lock<std::shared_mutex> lock(m_handleMutex);
    m_shuttingDown.store(false, std::memory_order_release);
    const QByteArray resUtf8 = resourcesDir.toUtf8();
    const QByteArray dataUtf8 = dataDir.toUtf8();
    char *err = nullptr;
    m_handle = poptools_create(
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
            poptools_free_string(err);
        }
        return false;
    }
    if (err) {
        poptools_free_string(err);
    }
    return true;
}

void RustBridge::shutdown() {
    m_shuttingDown.store(true, std::memory_order_release);
    PopToolsHandle *handle = nullptr;
    {
        std::unique_lock<std::shared_mutex> lock(m_handleMutex);
        handle = m_handle;
        m_handle = nullptr;
    }
    if (handle) {
        poptools_destroy(handle);
    }
}

RustResult RustBridge::invoke(const QString &method, const QJsonObject &args) const {
    RustResult out;
    std::shared_lock<std::shared_mutex> lock(m_handleMutex);
    if (!m_handle) {
        out.errorCode = QStringLiteral("closed");
        out.errorMessage = QStringLiteral("Rust backend is not initialized");
        return out;
    }
    const QByteArray methodUtf8 = method.toUtf8();
    const QByteArray argsUtf8 = QJsonDocument(args).toJson(QJsonDocument::Compact);
    char *raw = poptools_invoke(m_handle, methodUtf8.constData(), argsUtf8.constData());
    if (!raw) {
        out.errorCode = QStringLiteral("ffi");
        out.errorMessage = QStringLiteral("Null response from poptools_invoke");
        return out;
    }
    const QByteArray bytes(raw);
    poptools_free_string(raw);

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
    std::function<void(const RustResult &)> callback) const {
    QPointer<QObject> guard(context ? context : const_cast<RustBridge *>(this));
    QPointer<const RustBridge> self(this);
    std::thread([self, guard, method, args, cb = std::move(callback)]() mutable {
        RustResult res;
        if (self) {
            res = self->invoke(method, args);
        } else {
            res.errorCode = QStringLiteral("closed");
            res.errorMessage = QStringLiteral("RustBridge destroyed");
        }
        if (!guard) {
            return;
        }
        QMetaObject::invokeMethod(
            guard.data(),
            [guard, cb = std::move(cb), res = std::move(res)]() mutable {
                if (guard && cb) {
                    cb(res);
                }
            },
            Qt::QueuedConnection);
    }).detach();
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
    if (!poptools_video_get_frame(m_handle, idUtf8.constData(), &bytes, &len, &width, &height)) {
        return {};
    }
    QImage image;
    if (bytes && len > 0) {
        image.loadFromData(bytes, static_cast<int>(len), "PNG");
        poptools_free_bytes(bytes, len);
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
