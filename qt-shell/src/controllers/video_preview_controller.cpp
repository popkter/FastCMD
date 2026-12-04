#include "video_preview_controller.h"
#include "rust_bridge.h"
#include <QQuickImageProvider>
#include <QClipboard>
#include <QGuiApplication>
#include <QFileDialog>
#include <QFileInfo>
#include <QUrl>
#include <QMutex>
#include <QMutexLocker>
#include <QHash>
#include <QSet>
#include <QByteArray>
#include <algorithm>
#include <cmath>

struct VideoFrameStore {
    mutable QMutex mutex;
    QHash<QString, QImage> images;
    QStringList order;
    qsizetype bytes = 0;
    static constexpr qsizetype budget = 96 * 1024 * 1024;
    void put(const QString &id, const QImage &image) {
        if (image.isNull()) return;
        QMutexLocker lock(&mutex);
        if (images.contains(id)) { bytes -= images.value(id).sizeInBytes(); order.removeAll(id); }
        images.insert(id, image);
        bytes += image.sizeInBytes();
        order.append(id);
        while (bytes > budget && order.size() > 1) {
            // Prefer evicting obsolete playback frames so filmstrip entries remain available.
            qsizetype victim = -1;
            for (qsizetype i = 0; i + 1 < order.size(); ++i) {
                if (order.at(i).startsWith(QStringLiteral("frame-"))) { victim = i; break; }
            }
            if (victim < 0) victim = 0;
            const auto oldest = order.takeAt(victim);
            bytes -= images.take(oldest).sizeInBytes();
        }
    }
    QImage get(const QString &id) const {
        QMutexLocker lock(&mutex);
        return images.value(id);
    }
    void clear() {
        QMutexLocker lock(&mutex);
        images.clear(); order.clear(); bytes = 0;
    }
};
namespace {
class VideoImageProvider final : public QQuickImageProvider {
public:
    explicit VideoImageProvider(std::shared_ptr<VideoFrameStore> store)
        : QQuickImageProvider(QQuickImageProvider::Image), m_store(std::move(store)) {}
    QImage requestImage(const QString &id, QSize *size, const QSize &requestedSize) override {
        auto image = m_store->get(id);
        if (size) *size = image.size();
        if (!image.isNull() && requestedSize.isValid() && !requestedSize.isEmpty())
            image = image.scaled(requestedSize, Qt::KeepAspectRatio, Qt::SmoothTransformation);
        return image;
    }
private:
    std::shared_ptr<VideoFrameStore> m_store;
};
const auto sourcePrefix = QStringLiteral("image://video/");
QImage decodeThumbnail(const QJsonObject &value) {
    return QImage::fromData(QByteArray::fromBase64(value.value(QStringLiteral("png_base64")).toString().toLatin1()), "PNG");
}
}
VideoPreviewController::VideoPreviewController(RustBridge *bridge, QObject *parent)
    : QObject(parent), m_bridge(bridge), m_store(std::make_shared<VideoFrameStore>()) {
    m_timer.setTimerType(Qt::PreciseTimer);
    connect(&m_timer, &QTimer::timeout, this, &VideoPreviewController::tick);
    connect(bridge, &RustBridge::appEventReceived, this, [this](const QString &type, const QJsonValue &) {
        if (!m_closed && type == QStringLiteral("video_state_changed")) refreshState();
    });
    updateResolutions(0);
    QTimer::singleShot(0, this, &VideoPreviewController::refreshState);
}
QQuickImageProvider *VideoPreviewController::createImageProvider() const { return new VideoImageProvider(m_store); }
void VideoPreviewController::updatePosition(double position) {
    if (!qFuzzyCompare(1 + m_position, 1 + position)) { m_position = position; emit positionChanged(); }
}
void VideoPreviewController::refreshState() {
    if (m_closed) return;
    const auto result = m_bridge->invoke(QStringLiteral("video_get_state"));
    if (!result.ok) { m_message = result.errorMessage; emit changed(); return; }
    const auto state = result.object();
    const auto list = state.value(QStringLiteral("playlist")).toObject();
    const auto selection = list.value(QStringLiteral("selected")).toString();
    QVariantList playlist;
    QString name;
    for (const auto &entry : list.value(QStringLiteral("playlist")).toArray()) {
        auto map = entry.toObject().toVariantMap();
        const bool selected = map.value(QStringLiteral("path")).toString() == selection;
        map.insert(QStringLiteral("selected"), selected);
        if (selected) name = map.value(QStringLiteral("name")).toString();
        playlist.append(map);
    }
    bool playlistChangedFlag = m_playlist.size() != playlist.size();
    if (!playlistChangedFlag) {
        for (qsizetype i = 0; i < playlist.size(); ++i) {
            auto old = m_playlist.at(i).toMap();
            auto next = playlist.at(i).toMap();
            old.remove(QStringLiteral("position"));
            next.remove(QStringLiteral("position"));
            if (old != next) { playlistChangedFlag = true; break; }
        }
    }
    m_playlist = playlist;
    if (playlistChangedFlag) emit playlistChanged();
    const bool selectedChanged = m_selected != selection;
    if (selectedChanged) { m_selected = selection; resetSelection(); }
    m_fileName = name.isEmpty() ? QFileInfo(selection).fileName() : name;
    const auto playback = state.value(QStringLiteral("playback")).toObject();
    m_duration = playback.value(QStringLiteral("duration")).toDouble();
    m_fps = std::max(1.0, playback.value(QStringLiteral("fps")).toDouble(30));
    m_rate = playback.value(QStringLiteral("rate")).toDouble(1);
    m_volume = playback.value(QStringLiteral("volume")).toDouble(1);
    m_resolution = playback.value(QStringLiteral("resolution")).toInt();
    if (selectedChanged || (!m_framePending && !m_queuedFrame)) updatePosition(playback.value(QStringLiteral("position")).toDouble());
    const bool playing = playback.value(QStringLiteral("playing")).toBool() && m_loaded;
    if (playing != m_playing) {
        m_playing = playing;
        if (playing) resetClock(); else m_timer.stop();
    }
    emit changed();
    if (selectedChanged && !selection.isEmpty()) probe();
}
void VideoPreviewController::resetSelection() {
    ++m_generation;
    ++m_thumbnailGeneration;
    m_timer.stop(); m_playing = false; m_loaded = false; m_probing = false;
    m_queuedFrame.reset(); m_frameSource.clear(); m_message.clear();
    m_thumbnails.clear(); m_thumbQueued = false; m_detailed = false;
    clearPreview();
    m_store->clear();
    emit thumbnailsChanged(); emit frameChanged();
    fit();
}
bool VideoPreviewController::edit(const QString &method, const QJsonObject &args) {
    if (m_closed) return false;
    const auto result = m_bridge->invoke(method, args);
    if (!result.ok) { m_message = result.errorMessage; emit changed(); return false; }
    refreshState();
    return true;
}
bool VideoPreviewController::setting(const QString &key, const QJsonValue &value) {
    return edit(QStringLiteral("video_set_playback"), {{QStringLiteral("setting"), QJsonObject{{key, value}}}});
}
QStringList VideoPreviewController::localVideos(const QStringList &values) {
    static const QSet<QString> extensions{QStringLiteral("mp4"), QStringLiteral("mkv"), QStringLiteral("mov"),
        QStringLiteral("avi"), QStringLiteral("webm"), QStringLiteral("m4v"), QStringLiteral("ts")};
    QStringList result;
    for (const auto &value : values) {
        const auto url = QUrl(value);
        const QFileInfo info(url.isLocalFile() ? url.toLocalFile() : value);
        if (info.isFile() && extensions.contains(info.suffix().toLower())) {
            const auto path = info.absoluteFilePath();
            if (!result.contains(path)) result.append(path);
        }
    }
    return result;
}
bool VideoPreviewController::acceptsVideoDrop(const QStringList &values) const { return !localVideos(values).isEmpty(); }
void VideoPreviewController::chooseFiles() {
    addFiles(QFileDialog::getOpenFileNames(nullptr, QStringLiteral("打开视频"), {},
        QStringLiteral("视频文件 (*.mp4 *.mkv *.mov *.avi *.webm *.m4v *.ts);;所有文件 (*)")));
}
void VideoPreviewController::openDroppedFiles(const QStringList &values) { addFiles(values); }
void VideoPreviewController::addFiles(const QStringList &values) {
    const auto files = localVideos(values);
    if (!files.isEmpty()) edit(QStringLiteral("video_add_files"), {{QStringLiteral("files"), QJsonArray::fromStringList(files)}});
}
void VideoPreviewController::selectVideo(int index) { if (index >= 0 && index < m_playlist.size()) { pause(); edit(QStringLiteral("video_select"), {{QStringLiteral("index"), index}}); } }
void VideoPreviewController::removeVideo(int index) { if (index >= 0 && index < m_playlist.size()) edit(QStringLiteral("video_remove"), {{QStringLiteral("index"), index}}); }
void VideoPreviewController::reorderVideo(int from, int to) {
    if (from >= 0 && to >= 0 && from < m_playlist.size() && to < m_playlist.size())
        edit(QStringLiteral("video_reorder"), {{QStringLiteral("from"), from}, {QStringLiteral("to"), to}});
}
void VideoPreviewController::clearPlaylist() { pause(); edit(QStringLiteral("video_clear")); }
void VideoPreviewController::probe() {
    if (m_closed || m_probing || m_selected.isEmpty()) return;
    m_probing = true;
    m_message.clear();
    emit changed();
    const auto generation = m_generation;
    m_bridge->invokeAsync(QStringLiteral("video_probe"), {}, this, [this, generation](const RustResult &result) {
        if (m_closed || generation != m_generation) return;
        m_probing = false;
        m_loaded = result.ok;
        if (result.ok) {
            const auto metadata = result.object();
            m_duration = metadata.value(QStringLiteral("duration_secs")).toDouble(m_duration);
            m_fps = std::max(1.0, metadata.value(QStringLiteral("fps")).toDouble(m_fps));
            updateResolutions(metadata.value(QStringLiteral("height")).toInt());
            refreshState();
            requestFrame(m_position);
        } else { m_message = result.errorMessage; }
        emit changed();
    });
}
void VideoPreviewController::updateResolutions(int height) {
    QVariantList options{QVariantMap{{QStringLiteral("label"), QStringLiteral("原始")}, {QStringLiteral("value"), 0}}};
    for (const int value : {240, 360, 480, 720, 1080, 1440, 2160}) {
        if (height > 0 && value >= height) continue;
        options.append(QVariantMap{{QStringLiteral("label"), QString::number(value) + QStringLiteral("p")}, {QStringLiteral("value"), value}});
    }
    m_resolutions = options;
    emit resolutionOptionsChanged();
}
void VideoPreviewController::requestFrame(double position) {
    if (m_closed || !m_loaded || !std::isfinite(position)) return;
    position = std::clamp(position, 0.0, std::max(0.0, m_duration - 0.5 / m_fps));
    if (m_framePending) {
        m_queuedFrame = position;
        if (!m_playing) updatePosition(position);
        return;
    }
    m_framePending = true;
    m_queuedFrame.reset();
    if (!m_playing) updatePosition(position);
    const auto generation = m_generation;
    emit changed();
    m_bridge->invokeAsync(QStringLiteral("video_scrub"), {{QStringLiteral("position"), position}}, this,
        [this, generation, position](const RustResult &result) {
            m_framePending = false;
            if (m_closed) return;
            if (generation == m_generation) {
                if (result.ok && !m_queuedFrame) {
                    const auto image = m_bridge->videoFrame(result.stringValue());
                    if (!image.isNull()) {
                        const auto id = QStringLiteral("frame-%1").arg(++m_imageId);
                        m_store->put(id, image);
                        m_frameSource = sourcePrefix + id;
                        updatePosition(position);
                        emit frameChanged();
                    } else m_message = QStringLiteral("无法读取视频帧");
                } else if (!result.ok && !m_queuedFrame) m_message = result.errorMessage;
            }
            if (m_queuedFrame) {
                const auto next = *m_queuedFrame;
                m_queuedFrame.reset();
                requestFrame(next);
            }
            emit changed();
        });
}
void VideoPreviewController::seek(double position) {
    if (!m_loaded || !std::isfinite(position)) return;
    pause();
    requestFrame(position);
}
void VideoPreviewController::scrub(double position) { requestFrame(position); }
void VideoPreviewController::beginScrub() { pause(); m_scrubbing = true; clearPreview(); }
void VideoPreviewController::endScrub(double position) { m_scrubbing = false; seek(position); }
void VideoPreviewController::step(int direction) {
    if (!m_loaded) return;
    pause();
    if (m_framePending) { requestFrame(m_queuedFrame.value_or(m_position) + direction / m_fps); return; }
    if (edit(QStringLiteral("video_step"), {{QStringLiteral("frames"), direction}})) requestFrame(m_position);
}
void VideoPreviewController::resetClock() {
    m_playOrigin = m_position;
    m_clock.restart();
    m_timer.start(std::max(10, static_cast<int>(std::round(1000.0 / (m_fps * m_rate)))));
}
void VideoPreviewController::tick() {
    if (!m_playing || !m_loaded || !m_previewActive || m_closed) return;
    const auto target = m_playOrigin + static_cast<double>(m_clock.elapsed()) * m_rate / 1000.0;
    if (target >= m_duration) {
        pause(); requestFrame(m_duration); return;
    }
    if (!m_framePending) requestFrame(std::floor(target * m_fps) / m_fps);
}
void VideoPreviewController::play() {
    if (!m_loaded || m_playing || m_closed) return;
    if (m_position >= m_duration - 1.0 / m_fps) {
        if (!edit(QStringLiteral("video_seek"), {{QStringLiteral("seconds"), 0}})) return;
    }
    setting(QStringLiteral("playing"), true);
}
void VideoPreviewController::pause() {
    m_timer.stop();
    if (m_playing) setting(QStringLiteral("playing"), false);
}
void VideoPreviewController::togglePlayback() { if (m_playing) pause(); else play(); }
void VideoPreviewController::setRate(double rate) {
    if (!std::isfinite(rate) || rate <= 0) return;
    if (setting(QStringLiteral("rate"), std::clamp(rate, 0.25, 4.0)) && m_playing) resetClock();
}
void VideoPreviewController::setVolume(double volume) {
    if (std::isfinite(volume)) setting(QStringLiteral("volume"), std::clamp(volume, 0.0, 1.0));
}
void VideoPreviewController::setResolution(int value) {
    if (value < 0 || !m_loaded) return;
    if (setting(QStringLiteral("resolution"), value == 0 ? QJsonValue(QJsonValue::Null) : QJsonValue(value))) requestFrame(m_position);
}
void VideoPreviewController::toggleList() { m_listVisible = !m_listVisible; emit changed(); }
void VideoPreviewController::closeList() { if (m_listVisible) { m_listVisible = false; emit changed(); } }
void VideoPreviewController::zoom(double factor) {
    if (!std::isfinite(factor) || factor <= 0) return;
    m_zoom = std::clamp(m_zoom * factor, 1.0, 32.0);
    emit transformChanged(); emit zoomRequested(factor);
}
void VideoPreviewController::pan(double x, double y) {
    if (!std::isfinite(x) || !std::isfinite(y)) return;
    m_pan += QPointF(x, y); emit transformChanged();
}
void VideoPreviewController::fit() { m_zoom = 1; m_pan = {}; emit transformChanged(); emit fitRequested(); }
bool VideoPreviewController::copyViewportImage(const QImage &image) {
    if (image.isNull()) return false;
    QGuiApplication::clipboard()->setImage(image);
    return true;
}
bool VideoPreviewController::copyFrameToClipboard() { return copyViewportImage(m_store->get(m_frameSource.mid(sourcePrefix.size()))); }
void VideoPreviewController::setPreviewViewport(double width, double height) {
    Q_UNUSED(width);
    if (std::isfinite(height)) m_viewHeight = static_cast<int>(std::clamp(height, 80.0, 1080.0));
}
void VideoPreviewController::setPreviewActive(bool active) {
    m_previewActive = active;
    if (!active) { pause(); clearPreview(); }
}
void VideoPreviewController::requestPreview(double position) {
    if (m_closed || !m_loaded || !std::isfinite(position)) return;
    m_previewTarget = std::clamp(position, 0.0, m_duration);
    m_previewSource.clear();
    if (m_previewPending) { m_previewQueued = true; emit previewChanged(); return; }
    const auto generation = m_generation;
    const auto previewGeneration = ++m_previewGeneration;
    const auto time = m_previewTarget;
    m_previewPending = true;
    m_previewQueued = false;
    emit previewChanged();
    // Filmstrip extraction does not mutate the playback position, unlike video_scrub.
    m_bridge->invokeAsync(QStringLiteral("video_request_filmstrip"),
        {{QStringLiteral("times"), QJsonArray{time}}, {QStringLiteral("height"), std::min(m_viewHeight, 240)}}, this,
        [this, generation, previewGeneration, time](const RustResult &result) {
            m_previewPending = false;
            if (m_closed) return;
            if (!m_previewQueued && generation == m_generation && previewGeneration == m_previewGeneration && result.ok && !result.array().isEmpty()) {
                const auto image = decodeThumbnail(result.array().first().toObject());
                if (!image.isNull()) {
                    const auto id = QStringLiteral("preview-%1").arg(++m_imageId);
                    m_store->put(id, image);
                    m_previewSource = sourcePrefix + id;
                    m_previewTime = time;
                }
            }
            if (m_previewQueued) requestPreview(m_previewTarget);
            emit previewChanged();
        });
}
void VideoPreviewController::clearPreview() {
    ++m_previewGeneration;
    m_previewQueued = false;
    m_previewSource.clear();
    m_previewTarget = -1;
    emit previewChanged();
}
void VideoPreviewController::requestThumbnails(double start, double end, double pixelsPerSecond) {
    if (m_closed || !m_loaded || !std::isfinite(start) || !std::isfinite(end) ||
        !std::isfinite(pixelsPerSecond) || pixelsPerSecond <= 0 || end <= start) return;
    if (m_thumbPending) {
        m_thumbQueued = true; m_thumbStart = start; m_thumbEnd = end; m_thumbScale = pixelsPerSecond; return;
    }
    start = std::clamp(start, 0.0, m_duration);
    end = std::clamp(end, start, m_duration);
    if (end <= start) return;
    const double interval = std::max(1.0 / m_fps, 80.0 / pixelsPerSecond);
    const int count = static_cast<int>(std::clamp(std::ceil((end - start) / interval), 1.0, 48.0));
    const double span = (end - start) / count;
    QJsonArray times;
    for (int i = 0; i < count; ++i) times.append(start + i * span);
    const auto generation = m_generation;
    const auto thumbnailGeneration = ++m_thumbnailGeneration;
    m_thumbPending = true;
    m_thumbQueued = false;
    m_detailed = interval <= 1.01 / m_fps;
    emit thumbnailsChanged();
    m_bridge->invokeAsync(QStringLiteral("video_request_filmstrip"),
        {{QStringLiteral("times"), times}, {QStringLiteral("height"), 80}}, this,
        [this, generation, thumbnailGeneration, span, end](const RustResult &result) {
            m_thumbPending = false;
            if (m_closed) return;
            if (generation == m_generation && thumbnailGeneration == m_thumbnailGeneration && result.ok) {
                QVariantList next;
                for (const auto &entry : result.array()) {
                    const auto object = entry.toObject();
                    const double time = object.value(QStringLiteral("time")).toDouble();
                    const auto image = decodeThumbnail(object);
                    if (image.isNull()) continue;
                    const auto id = QStringLiteral("thumb-%1").arg(++m_imageId);
                    m_store->put(id, image);
                    next.append(QVariantMap{{QStringLiteral("start"), time}, {QStringLiteral("end"), std::min(end, time + span)}, {QStringLiteral("source"), sourcePrefix + id}});
                }
                m_thumbnails = next;
            }
            if (m_thumbQueued) requestThumbnails(m_thumbStart, m_thumbEnd, m_thumbScale);
            emit thumbnailsChanged();
        });
}
void VideoPreviewController::shutdown() {
    if (m_closed) return;
    pause();
    m_closed = true;
    m_timer.stop();
    ++m_generation;
    m_queuedFrame.reset();
    m_store->clear();
}




