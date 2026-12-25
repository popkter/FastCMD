#include "video_preview_controller.h"
#include "plugin_controller.h"
#include "rust_bridge.h"
#include <QQuickImageProvider>
#include <QClipboard>
#include <QGuiApplication>
#include <QFileDialog>
#include <QFileInfo>
#include <QDir>
#include <QUrl>
#include <QMutex>
#include <QMutexLocker>
#include <QHash>
#include <QSet>
#include <QByteArray>
#include <QDebug>
#include <algorithm>
#include <cmath>
#include <QProcess>
#include <condition_variable>
#include <cstring>
#include <deque>
#include <list>
#include <map>
#include <mutex>
#include <utility>
#include <array>
#include <atomic>
#include <chrono>
#include <cstdint>
#include <thread>
#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <mmsystem.h>
#endif

namespace {
QString userMessage(QString message) {
    static const QStringList prefixes{QStringLiteral("invalid data: "), QStringLiteral("resource busy: "),
                                      QStringLiteral("resource is busy: "), QStringLiteral("invalid request: "),
                                      QStringLiteral("invalid value: ")};
    message = message.trimmed();
    bool removed;
    do {
        removed = false;
        for (const auto &prefix : prefixes) {
            if (message.startsWith(prefix, Qt::CaseInsensitive)) {
                message = message.mid(prefix.size()).trimmed();
                removed = true;
                break;
            }
        }
    } while (removed);
    return message;
}

QString nativePath(QString path) {
    if (path.startsWith(QStringLiteral("\\\\?\\UNC\\")))
        return QStringLiteral("\\\\") + path.mid(8);
    if (path.startsWith(QStringLiteral("\\\\?\\"))) return path.mid(4);
    return path;
}

void configureDecoder(QProcess &process) {
    // Drain stderr separately from the raw RGB/PCM pipe, even on long streams.
    QObject::connect(&process, &QProcess::readyReadStandardError, &process,
                     [&process, remaining = qsizetype(1024)]() mutable {
        const auto bytes = process.readAllStandardError();
        if (remaining <= 0 || bytes.isEmpty()) return;
        const auto excerpt = bytes.left(remaining);
        remaining -= excerpt.size();
        qWarning().noquote() << "FFmpeg:" << QString::fromUtf8(excerpt).trimmed();
    });
#ifdef _WIN32
    process.setCreateProcessArgumentsModifier([](QProcess::CreateProcessArguments *args) {
        args->flags |= CREATE_NO_WINDOW;
    });
#endif
}

void stopDecoder(QProcess &process) {
    if (process.state() != QProcess::NotRunning) {
        process.kill();
        process.waitForFinished(250);
    }
}

QStringList rawArguments(const QString &path, double position, QSize size,
                         double fps, const QString &colorFilter, bool single, bool fromEnd = false) {
    const auto scale = QStringLiteral("scale=%1:%2:flags=bilinear").arg(size.width()).arg(size.height());
    QStringList args{QStringLiteral("-hide_banner"), QStringLiteral("-loglevel"),
        QStringLiteral("error"), QStringLiteral("-nostdin"), QStringLiteral("-threads"),
        QStringLiteral("2"), QStringLiteral("-filter_threads"), QStringLiteral("2"),
        fromEnd ? QStringLiteral("-sseof") : QStringLiteral("-ss"),
        QString::number(fromEnd ? -0.25 : position, 'f', 9),
        QStringLiteral("-i"), nativePath(path), QStringLiteral("-map"), QStringLiteral("0:V:0"),
        QStringLiteral("-vf"), colorFilter.isEmpty() ? scale : colorFilter + ',' + scale};
    if (single) args << QStringLiteral("-frames:v") << QStringLiteral("1");
    else args << QStringLiteral("-fps_mode") << QStringLiteral("cfr")
              << QStringLiteral("-r") << QString::number(fps, 'g', 12);
    args << QStringLiteral("-threads:v") << QStringLiteral("1")
         << QStringLiteral("-f") << QStringLiteral("rawvideo") << QStringLiteral("-pix_fmt")
         << QStringLiteral("rgb24") << QStringLiteral("pipe:1");
    return args;
}

template<class Cancelled>
QImage readRawFrame(QProcess &process, QSize size, Cancelled cancelled) {
    const qsizetype rowBytes = qsizetype(size.width()) * 3;
    const qsizetype frameBytes = rowBytes * size.height();
    QByteArray bytes;
    bytes.reserve(frameBytes);
    QElapsedTimer deadline;
    deadline.start();
    while (bytes.size() < frameBytes && !cancelled()) {
        bytes += process.read(frameBytes - bytes.size());
        if (bytes.size() == frameBytes) break;
        if (process.state() == QProcess::NotRunning || deadline.elapsed() > 15000) return {};
        if (process.state() == QProcess::Starting) process.waitForStarted(10);
        else process.waitForReadyRead(10);
    }
    if (bytes.size() != frameBytes || cancelled()) return {};
    QImage image(size, QImage::Format_RGB888);
    if (image.isNull()) return {};
    for (int y = 0; y < size.height(); ++y)
        std::memcpy(image.scanLine(y), bytes.constData() + y * rowBytes, size_t(rowBytes));
    return image;
}

struct DecodedFrame {
    double position = 0;
    QImage image;
    bool approximate = false;
};
}

// The stream queue has a single producer and consumer. Waiting for a free slot
// also stops draining FFmpeg's pipe, so decoding cannot grow ahead of playback.
class VideoStreamDecoder {
public:
    ~VideoStreamDecoder() { stop(); }
    void start(const QString &ffmpeg, const QString &path, QSize size, double origin, double fps,
               const QString &colorFilter) {
        stop();
        m_worker = std::jthread([this, ffmpeg, path, size, origin, fps, colorFilter](std::stop_token stop) {
            QProcess process;
            configureDecoder(process);
            process.start(nativePath(ffmpeg), rawArguments(path, origin, size, fps, colorFilter, false),
                          QIODevice::ReadOnly);
            quint64 index = 0;
            while (!stop.stop_requested()) {
                {
                    std::unique_lock lock(m_mutex);
                    m_space.wait(lock, [&] { return stop.stop_requested() || m_frames.size() < 14; });
                    if (stop.stop_requested()) break;
                }
                auto image = readRawFrame(process, size, [&] { return stop.stop_requested(); });
                if (image.isNull()) break;
                std::lock_guard lock(m_mutex);
                m_frames.push_back({origin + double(index++) / fps, std::move(image)});
            }
            const bool failed = !stop.stop_requested() &&
                (process.state() != QProcess::NotRunning || process.exitCode() != 0 ||
                 process.exitStatus() != QProcess::NormalExit || index == 0);
            stopDecoder(process);
            std::lock_guard lock(m_mutex);
            m_finished = true;
            m_failed = failed;
        });
    }
    void stop() { stopAndDrain(); }
    std::deque<DecodedFrame> stopAndDrain() {
        if (m_worker.joinable()) {
            {
                std::lock_guard lock(m_mutex);
                m_worker.request_stop();
            }
            m_space.notify_all();
            m_worker.join();
        }
        std::lock_guard lock(m_mutex);
        m_finished = m_failed = false;
        return std::exchange(m_frames, {});
    }
    std::optional<DecodedFrame> take(double target) {
        std::lock_guard lock(m_mutex);
        if (m_frames.empty() || m_frames.front().position > target + 0.001) return {};
        auto frame = std::move(m_frames.front());
        m_frames.pop_front();
        m_space.notify_one();
        return frame;
    }
    bool drained() const {
        std::lock_guard lock(m_mutex);
        return m_finished && m_frames.empty();
    }
    bool failed() const {
        std::lock_guard lock(m_mutex);
        return m_failed;
    }
private:
    mutable std::mutex m_mutex;
    std::condition_variable m_space;
    std::deque<DecodedFrame> m_frames;
    bool m_finished = false, m_failed = false;
    std::jthread m_worker;
};

// Superseding a request interrupts its pipe read. Only the newest request and
// newest result can be retained, even during rapid pointer movement.
class VideoSeekDecoder {
public:
    struct Request {
        QString ffmpeg, path;
        QSize size;
        double position, duration, fps;
        bool approximate;
        QString colorFilter;
    };
    VideoSeekDecoder() : m_worker([this](std::stop_token stop) { run(stop); }) {}
    ~VideoSeekDecoder() {
        {
            std::lock_guard lock(m_mutex);
            m_worker.request_stop();
        }
        m_ready.notify_all();
        m_worker.join();
    }
    void request(Request request) {
        std::lock_guard lock(m_mutex);
        ++m_sequence;
        m_request = std::move(request);
        m_result.reset();
        m_ready.notify_one();
    }
    void cancel() {
        std::lock_guard lock(m_mutex);
        ++m_sequence;
        m_request.reset();
        m_result.reset();
    }
    void cancelAndWait() {
        cancel();
        std::unique_lock lock(m_mutex);
        m_idle.wait(lock, [&] { return !m_active; });
    }
    std::optional<DecodedFrame> take() {
        std::lock_guard lock(m_mutex);
        return std::exchange(m_result, std::nullopt);
    }
private:
    void run(std::stop_token stop) {
        while (!stop.stop_requested()) {
            Request job;
            quint64 sequence;
            {
                std::unique_lock lock(m_mutex);
                m_ready.wait(lock, [&] { return stop.stop_requested() || m_request.has_value(); });
                if (stop.stop_requested()) return;
                job = std::move(*m_request);
                m_request.reset();
                sequence = m_sequence.load();
                m_active = true;
            }
            auto cancelled = [&] { return stop.stop_requested() || sequence != m_sequence.load(); };
            const auto time = std::min(job.position, std::max(0.0, job.duration - 1.0 / job.fps));
            auto decode = [&](bool fromEnd) {
                QProcess process;
                configureDecoder(process);
                const auto args = rawArguments(job.path, time, job.size, job.fps, job.colorFilter, true, fromEnd);
                process.start(nativePath(job.ffmpeg), args, QIODevice::ReadOnly);
                auto image = readRawFrame(process, job.size, cancelled);
                stopDecoder(process);
                return image;
            };
            auto image = decode(false);
            if (image.isNull() && !cancelled()) image = decode(true);
            std::lock_guard lock(m_mutex);
            if (!cancelled()) m_result = DecodedFrame{job.position, std::move(image), job.approximate};
            m_active = false;
            m_idle.notify_all();
        }
    }
    std::mutex m_mutex;
    std::condition_variable m_ready;
    std::condition_variable m_idle;
    bool m_active = false;
    std::atomic<quint64> m_sequence{0};
    std::optional<Request> m_request;
    std::optional<DecodedFrame> m_result;
    std::jthread m_worker;
};

class ScrubCache {
public:
    static constexpr qsizetype budget = 128 * 1024 * 1024;

    std::optional<DecodedFrame> get(double position, QSize size, bool allowProxy, double tolerance) {
        std::lock_guard lock(m_mutex);
        auto it = nearest(position, size, allowProxy, tolerance);
        if (it == m_index.end()) return {};
        m_frames.splice(m_frames.begin(), m_frames, it->second);
        return m_frames.front();
    }
    bool contains(double position, QSize size, bool allowProxy, double tolerance) const {
        std::lock_guard lock(m_mutex);
        return nearest(position, size, allowProxy, tolerance) != m_index.end();
    }
    bool hasDirectionalCoverage(double position, QSize size, double fps, int direction, int minFrames) const {
        std::lock_guard lock(m_mutex);
        for (int i = 1; i <= minFrames; ++i) {
            const double target = position + (direction < 0 ? -i : i) / fps;
            if (nearest(target, size, false, 0.45 / fps) == m_index.end()) return false;
        }
        return true;
    }
    void put(const DecodedFrame &frame) {
        if (frame.image.isNull() || frame.image.sizeInBytes() > budget) return;
        std::lock_guard lock(m_mutex);
        const auto key = timestamp(frame.position);
        auto it = m_index.find(key);
        if (it != m_index.end()) {
            if (frame.approximate && !it->second->approximate && frame.image.size() == it->second->image.size()) return;
            m_bytes -= it->second->image.sizeInBytes();
            m_frames.erase(it->second);
            m_index.erase(it);
        }
        m_frames.push_front(frame);
        m_index.emplace(key, m_frames.begin());
        m_bytes += frame.image.sizeInBytes();
        while (m_bytes > budget) {
            m_bytes -= m_frames.back().image.sizeInBytes();
            m_index.erase(timestamp(m_frames.back().position));
            m_frames.pop_back();
        }
    }
    void clear() {
        std::lock_guard lock(m_mutex);
        m_index.clear(); m_frames.clear(); m_bytes = 0;
    }
private:
    using Index = std::map<qint64, std::list<DecodedFrame>::iterator>;
    static qint64 timestamp(double position) { return qRound64(position * 1000000); }
    Index::const_iterator nearest(double position, QSize size, bool allowProxy, double tolerance) const {
        auto best = m_index.end();
        double distance = tolerance;
        auto consider = [&](Index::const_iterator it) {
            const auto &frame = *it->second;
            const double delta = std::abs(frame.position - position);
            if (delta <= distance && frame.image.size() == size && (allowProxy || !frame.approximate)) {
                best = it;
                distance = delta;
            }
        };
        const auto middle = m_index.lower_bound(timestamp(position));
        for (auto it = middle; it != m_index.end() && it->second->position <= position + distance; ++it)
            consider(it);
        for (auto it = middle; it != m_index.begin();) {
            --it;
            if (it->second->position < position - distance) break;
            consider(it);
        }
        return best;
    }
    mutable std::mutex m_mutex;
    std::list<DecodedFrame> m_frames;
    Index m_index;
    qsizetype m_bytes = 0;
};

class ScrubCacheWarmer {
public:
    struct Request {
        QString ffmpeg, path;
        QSize size;
        double anchor, duration, fps;
        int direction;
        QString colorFilter;
    };

    explicit ScrubCacheWarmer(ScrubCache &cache)
        : m_cache(cache), m_worker([this](std::stop_token stop) { run(stop); }) {}
    ~ScrubCacheWarmer() {
        {
            std::lock_guard lock(m_mutex);
            m_worker.request_stop();
        }
        m_ready.notify_all();
        m_worker.join();
    }
    void request(Request job) {
        std::lock_guard lock(m_mutex);
        // Keep an in-flight pass useful during repeated steps within its neighborhood.
        if (m_request && m_request->direction == job.direction && m_request->size == job.size &&
            m_request->path == job.path) {
            const double advance = (job.anchor - m_request->anchor) * job.direction;
            const double span = std::min(1.6, double(std::max(0, frameLimit(job.size) - 1)) / job.fps);
            if (advance >= 0 && advance <= span / 2) return;
        }
        ++m_sequence;
        m_request = std::move(job);
        m_ready.notify_one();
    }
    void cancel() {
        std::lock_guard lock(m_mutex);
        ++m_sequence;
        m_request.reset();
    }
    void cancelAndWait() {
        cancel();
        std::unique_lock lock(m_mutex);
        m_idle.wait(lock, [&] { return !m_active; });
    }
private:
    static int frameLimit(QSize size) {
        const qsizetype bytes = ((qsizetype(size.width()) * 3 + 3) & ~qsizetype(3)) * size.height();
        return bytes > 0 ? int(ScrubCache::budget / 2 / bytes) : 0;
    }
    template<class Cancelled>
    void warmPass(const Request &job, bool backward, double seconds, Cancelled cancelled) {
        const int limit = frameLimit(job.size);
        if (limit == 0 || cancelled()) return;
        const double span = backward ? std::min(seconds, job.anchor) : std::min(seconds, job.duration - job.anchor);
        const int intervals = int(std::min(double(limit - 1), std::floor(std::max(0.0, span) * job.fps + 1e-8)));
        double start = backward ? std::max(0.0, job.anchor - intervals / job.fps) : job.anchor;
        int count = intervals + 1;
        const double tolerance = 0.45 / job.fps;
        // Trim cached ends so rolling warming decodes only the remaining interval.
        while (count > 0 && m_cache.contains(start, job.size, false, tolerance)) {
            start += 1.0 / job.fps;
            --count;
        }
        while (count > 0 && m_cache.contains(start + (count - 1) / job.fps, job.size, false, tolerance))
            --count;
        if (count == 0 || cancelled()) return;
        auto args = rawArguments(job.path, start, job.size, job.fps, job.colorFilter, false);
        args.insert(args.size() - 1, QStringLiteral("-frames:v"));
        args.insert(args.size() - 1, QString::number(count));
        QProcess process;
        configureDecoder(process);
        process.start(nativePath(job.ffmpeg), args, QIODevice::ReadOnly);
        for (int i = 0; i < count && !cancelled(); ++i) {
            auto image = readRawFrame(process, job.size, cancelled);
            if (image.isNull()) break;
            std::lock_guard lock(m_mutex);
            if (cancelled()) break;
            m_cache.put({start + i / job.fps, std::move(image)});
        }
        stopDecoder(process);
    }
    void run(std::stop_token stop) {
        quint64 sequence = 0;
        while (!stop.stop_requested()) {
            Request job;
            {
                std::unique_lock lock(m_mutex);
                m_ready.wait(lock, [&] { return stop.stop_requested() || (m_request && sequence != m_sequence.load()); });
                if (stop.stop_requested()) return;
                job = *m_request;
                sequence = m_sequence.load();
                m_active = true;
            }
            auto cancelled = [&] { return stop.stop_requested() || sequence != m_sequence.load(); };
            const bool backward = job.direction < 0;
            warmPass(job, backward, 1.6, cancelled);
            warmPass(job, !backward, backward ? 0.8 : 1.0, cancelled);
            std::lock_guard lock(m_mutex);
            if (!cancelled()) m_request.reset();
            m_active = false;
            m_idle.notify_all();
        }
    }
    ScrubCache &m_cache;
    std::mutex m_mutex;
    std::condition_variable m_ready;
    std::condition_variable m_idle;
    bool m_active = false;
    std::atomic<quint64> m_sequence{0};
    std::optional<Request> m_request;
    std::jthread m_worker;
};

// The decoder and WinMM buffers live on one worker thread. Blocking pipe reads
// are short and only occur when the device has room, providing backpressure.
class WinMmAudioPlayer {
public:
    ~WinMmAudioPlayer() { stop(); }
    void setVolume(double volume, bool muted = false) {
        m_volume.store(muted ? 0.0 : std::clamp(volume, 0.0, 1.0));
    }
    bool isRunning() const { return m_running.load(); }
    bool isReady() const { return m_ready.load(); }
    void release() { m_released.store(true); }
    std::optional<double> elapsedSeconds() const {
        const auto seconds = m_elapsed.load();
        return seconds >= 0 ? std::optional<double>(seconds) : std::nullopt;
    }
    void start(const QString &ffmpeg, const QString &path, double seconds, double rate) {
        stop();
#ifdef _WIN32
        QStringList args{QStringLiteral("-hide_banner"), QStringLiteral("-loglevel"),
            QStringLiteral("error"), QStringLiteral("-nostdin"), QStringLiteral("-ss"),
            QString::number(seconds, 'f', 6), QStringLiteral("-i"), nativePath(path),
            QStringLiteral("-vn"), QStringLiteral("-sn"), QStringLiteral("-dn")};
        const auto filter = tempoChain(rate);
        if (!filter.isEmpty()) args << QStringLiteral("-filter:a") << filter;
        args << QStringLiteral("-f") << QStringLiteral("s16le") << QStringLiteral("-ac")
             << QStringLiteral("2") << QStringLiteral("-ar") << QStringLiteral("44100") << QStringLiteral("pipe:1");
        m_elapsed.store(-1);
        m_ready.store(false);
        m_released.store(false);
        m_running.store(true);
        m_worker = std::jthread([this, ffmpeg, args, rate](std::stop_token stop) {
            run(ffmpeg, args, rate, stop);
            m_running.store(false);
        });
#else
        Q_UNUSED(ffmpeg); Q_UNUSED(path); Q_UNUSED(seconds); Q_UNUSED(rate);
#endif
    }
    void stop() {
#ifdef _WIN32
        if (m_worker.joinable()) {
            m_worker.request_stop();
            m_worker.join();
        }
#endif
        m_running.store(false);
        m_elapsed.store(-1);
    }
private:
    std::atomic<double> m_volume{1.0}, m_elapsed{-1.0};
    std::atomic<bool> m_running{false}, m_ready{false}, m_released{false};
#ifdef _WIN32
    static QString tempoChain(double rate) {
        rate = std::clamp(rate, 0.1, 8.0);
        if (std::abs(rate - 1.0) < 0.001) return {};
        QStringList filters;
        while (rate < 0.5) { filters << QStringLiteral("atempo=0.5"); rate /= 0.5; }
        while (rate > 2.0) { filters << QStringLiteral("atempo=2.0"); rate /= 2.0; }
        filters << QStringLiteral("atempo=") + QString::number(rate, 'g', 12);
        return filters.join(QLatin1Char(','));
    }
    struct Buffer {
        std::array<int16_t, 1024> samples{};
        WAVEHDR header{};
        bool prepared = false;
    };
    struct Output {
        HWAVEOUT device = nullptr;
        std::array<Buffer, 8> buffers{};
        ~Output() {
            if (!device) return;
            waveOutReset(device);
            for (auto &buffer : buffers) {
                if (buffer.prepared) waveOutUnprepareHeader(device, &buffer.header, sizeof(WAVEHDR));
            }
            waveOutClose(device);
        }
    };
    void run(const QString &ffmpeg, const QStringList &args, double rate, std::stop_token stop) {
        Output output;
        WAVEFORMATEX format{};
        format.wFormatTag = WAVE_FORMAT_PCM;
        format.nChannels = 2;
        format.nSamplesPerSec = 44100;
        format.wBitsPerSample = 16;
        format.nBlockAlign = 4;
        format.nAvgBytesPerSec = format.nSamplesPerSec * format.nBlockAlign;
        if (waveOutOpen(&output.device, WAVE_MAPPER, &format, 0, 0, CALLBACK_NULL) != MMSYSERR_NOERROR) {
            output.device = nullptr;
            return;
        }
        // Prebuffer PCM while video decodes its first frame.
        if (waveOutPause(output.device) != MMSYSERR_NOERROR) return;
        QProcess process;
        configureDecoder(process);
        process.start(nativePath(ffmpeg), args, QIODevice::ReadOnly);
        QByteArray pending;
        bool started = false;
        QElapsedTimer startup;
        startup.start();
        QElapsedTimer lastProgressTimer;
        DWORD lastBytes = 0;
        quint64 playedBytes = 0;
        while (!stop.stop_requested()) {
            if (!m_ready.load() && startup.elapsed() > 15000) break;
            if (!started && m_ready.load() && m_released.load()) {
                if (waveOutRestart(output.device) != MMSYSERR_NOERROR) break;
                started = true;
                lastProgressTimer.start();
            }
            if (started) {
                MMTIME time{};
                time.wType = TIME_BYTES;
                if (waveOutGetPosition(output.device, &time, sizeof(time)) == MMSYSERR_NOERROR &&
                    (time.wType == TIME_BYTES || time.wType == TIME_SAMPLES || time.wType == TIME_MS)) {
                    // Some WinMM drivers report samples or milliseconds instead.
                    DWORD bytes = time.u.cb;
                    if (time.wType == TIME_SAMPLES) bytes = time.u.sample * 4;
                    else if (time.wType == TIME_MS) bytes = DWORD(quint64(time.u.ms) * 176400 / 1000);
                    const auto delta = DWORD(bytes - lastBytes);
                    lastBytes = bytes;
                    if (delta > 0) {
                        playedBytes += delta;
                        lastProgressTimer.restart();
                        m_elapsed.store(double(playedBytes) / (44100.0 * 4.0) * rate);
                    }
                } else {
                    m_elapsed.store(-1);
                }
                // A running device need not have a working hardware clock.
                if (lastProgressTimer.elapsed() > 250) m_elapsed.store(-1);
            }
            bool queued = false;
            for (auto &buffer : output.buffers) {
                if (buffer.prepared && (buffer.header.dwFlags & WHDR_DONE)) {
                    if (waveOutUnprepareHeader(output.device, &buffer.header, sizeof(WAVEHDR)) == MMSYSERR_NOERROR)
                        buffer.prepared = false;
                }
                if (buffer.prepared) { queued = true; continue; }
                const auto capacity = static_cast<qsizetype>(sizeof(buffer.samples));
                if (pending.size() < capacity && process.bytesAvailable() > 0)
                    pending += process.read(capacity - pending.size());
                // Preserve incomplete stereo samples across pipe reads.
                const auto count = pending.size() - pending.size() % 4;
                if (count == 0) continue;
                const auto gain = m_volume.load();
                for (qsizetype i = 0; i < count / 2; ++i) {
                    const auto low = static_cast<unsigned char>(pending.at(i * 2));
                    const auto high = static_cast<unsigned char>(pending.at(i * 2 + 1));
                    const auto sample = static_cast<int16_t>(low | (high << 8));
                    buffer.samples[static_cast<size_t>(i)] = static_cast<int16_t>(std::lround(sample * gain));
                }
                pending.remove(0, count);
                buffer.header = {};
                buffer.header.lpData = reinterpret_cast<LPSTR>(buffer.samples.data());
                buffer.header.dwBufferLength = static_cast<DWORD>(count);
                if (waveOutPrepareHeader(output.device, &buffer.header, sizeof(WAVEHDR)) != MMSYSERR_NOERROR) return;
                buffer.prepared = true;
                if (waveOutWrite(output.device, &buffer.header, sizeof(WAVEHDR)) != MMSYSERR_NOERROR) return;
                m_ready.store(true);
                queued = true;
            }
            if (process.state() == QProcess::NotRunning && process.bytesAvailable() == 0 && !queued) break;
            if (process.state() == QProcess::Starting) process.waitForStarted(10);
            else if (!queued || pending.size() < 4) {
                // Never drain the pipe while every output slot is occupied.
                const bool free = std::any_of(output.buffers.begin(), output.buffers.end(),
                    [](const Buffer &b) { return !b.prepared; });
                if (free && process.state() != QProcess::NotRunning) process.waitForReadyRead(10);
                else std::this_thread::sleep_for(std::chrono::milliseconds(5));
            } else std::this_thread::sleep_for(std::chrono::milliseconds(5));
        }
        waveOutReset(output.device);
        stopDecoder(process);
    }
    std::jthread m_worker;
#endif
};

struct VideoFrameStore {
    mutable QMutex mutex;
    QHash<QString, QImage> images;
    QImage m_live;
    void putLive(const QImage &image) {
        QMutexLocker lock(&mutex);
        m_live = image;
    }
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
            const auto oldest = order.takeFirst();
            bytes -= images.take(oldest).sizeInBytes();
        }
    }
    QImage get(const QString &id) const {
        QMutexLocker lock(&mutex);
        if (id.startsWith(QStringLiteral("live/"))) return m_live;
        return images.value(id);
    }
    void clear() {
        QMutexLocker lock(&mutex);
        images.clear(); order.clear(); bytes = 0; m_live = {};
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
}
VideoPreviewController::VideoPreviewController(RustBridge *bridge, PluginController *plugins, QObject *parent)
    : QObject(parent), m_bridge(bridge), m_plugins(plugins), m_store(std::make_shared<VideoFrameStore>()),
      m_audio(std::make_unique<WinMmAudioPlayer>()),
      m_stream(std::make_unique<VideoStreamDecoder>()),
      m_seekDecoder(std::make_unique<VideoSeekDecoder>()),
      m_cache(std::make_unique<ScrubCache>()),
      m_warmer(std::make_unique<ScrubCacheWarmer>(*m_cache)) {
    m_writer.setMaxThreadCount(1);
    m_timer.setTimerType(Qt::PreciseTimer);
    m_timer.setInterval(8);
    m_proxyTimer.setSingleShot(true);
    m_proxyTimer.setInterval(1500);
    m_refineTimer.setSingleShot(true);
    m_refineTimer.setInterval(80);
    m_positionTimer.setSingleShot(true);
    m_positionTimer.setInterval(500);
    m_warmTimer.setSingleShot(true);
    m_warmTimer.setInterval(150);
    connect(&m_warmTimer, &QTimer::timeout, this, [this] { warmNeighborhood(1); });
    connect(&m_proxyTimer, &QTimer::timeout, this, &VideoPreviewController::prepareProxy);
    connect(&m_refineTimer, &QTimer::timeout, this, [this] {
        if (m_scrubbing) requestFrame(m_position);
    });
    connect(&m_positionTimer, &QTimer::timeout, this, &VideoPreviewController::persistPosition);
    connect(&m_timer, &QTimer::timeout, this, &VideoPreviewController::tick);
    connect(bridge, &RustBridge::appEventReceived, this, [this](const QString &type, const QJsonValue &) {
        // The writer may still hold the Rust state lock. Its completion refreshes
        // the final state, so do not read an intermediate snapshot here.
        if (m_closed || type != QStringLiteral("video_state_changed")) return;
        if (m_persisting) m_refreshAfterWrite = true;
        else refreshState();
    });
    connect(m_plugins, &PluginController::changed, this, &VideoPreviewController::refreshMediaState);
    connect(m_plugins, &PluginController::completed, this,
        [this](const QString &id, bool success, const QString &message) {
            if (!m_closed && id == QStringLiteral("ffmpeg"))
                emit mediaInstallFinished(success, userMessage(message));
        });
    const QDir dataDir(bridge->invoke(QStringLiteral("get_app_info")).object().value(QStringLiteral("data_dir")).toString());
    m_defaultMediaPluginDirectory = dataDir.filePath(QStringLiteral("plugins/ffmpeg"));
    m_mediaLatestVersion = bridge->invoke(QStringLiteral("plugin_latest_package"),
        {{QStringLiteral("kind"), QStringLiteral("ffmpeg")}}).object().value(QStringLiteral("version")).toString();
    updateResolutions(0);
    refreshMediaState();
    QTimer::singleShot(0, this, [this] { refreshState(true); });
}
VideoPreviewController::~VideoPreviewController() { shutdown(); }
QQuickImageProvider *VideoPreviewController::createImageProvider() const { return new VideoImageProvider(m_store); }
void VideoPreviewController::refreshMediaState() {
    if (m_closed) return;
    const bool wasAvailable = m_mediaAvailable;
    const bool wasInstalling = m_mediaInstalling;
    for (const auto &entry : m_plugins->plugins()) {
        const auto row = entry.toMap();
        if (row.value(QStringLiteral("id")).toString() != QStringLiteral("ffmpeg")) continue;
        m_mediaAvailable = row.value(QStringLiteral("available")).toBool();
        m_mediaRepairable = !m_mediaAvailable && row.value(QStringLiteral("recorded")).toBool();
        m_mediaInstalling = row.value(QStringLiteral("busy")).toBool();
        m_mediaInstallProgress = row.value(QStringLiteral("progress")).toInt();
        m_mediaInstallStatus = userMessage(row.value(QStringLiteral("status")).toString());
        const auto version = row.value(QStringLiteral("version")).toString();
        m_mediaPluginVersion = QStringLiteral("FFmpeg %1").arg(version.isEmpty() ? m_mediaLatestVersion : version).trimmed();
        const auto path = row.value(QStringLiteral("path")).toString();
        m_mediaPluginDirectory = path.isEmpty() ? m_defaultMediaPluginDirectory : QFileInfo(nativePath(path)).absolutePath();
        break;
    }
    if (wasAvailable && !m_mediaAvailable) {
        const bool hadSelection = !m_selected.isEmpty();
        resetSelection();
        if (hadSelection && m_mediaRepairable) {
            const auto runtime = m_bridge->invoke(QStringLiteral("get_media_runtime"));
            m_message = runtime.ok ? QStringLiteral("视频插件不完整，请修复视频插件。") : userMessage(runtime.errorMessage);
        }
        emit changed();
    }
    emit mediaChanged();
    // Install events arrive through PluginController even when installation was
    // started in Settings. Keep the selected video and retry without restarting.
    if ((!wasAvailable || wasInstalling) && m_mediaAvailable && !m_mediaInstalling &&
        !m_loaded && !m_selected.isEmpty())
        QTimer::singleShot(0, this, &VideoPreviewController::probe);
}
bool VideoPreviewController::installMediaRuntime() {
    if (m_closed || m_mediaInstalling || m_mediaAvailable) return false;
    bool recorded = false;
    for (const auto &entry : m_plugins->plugins()) {
        const auto row = entry.toMap();
        if (row.value(QStringLiteral("id")).toString() == QStringLiteral("ffmpeg"))
            recorded = row.value(QStringLiteral("recorded")).toBool();
    }
    const bool started = m_plugins->operate(QStringLiteral("ffmpeg"),
        recorded ? QStringLiteral("repair") : QStringLiteral("install"));
    if (!started) {
        m_mediaInstallStatus = QStringLiteral("请等待当前插件操作完成后重试。");
        emit mediaChanged();
    }
    return started;
}
bool VideoPreviewController::cancelMediaInstall() {
    if (m_closed || !m_mediaInstalling) return false;
    m_plugins->cancel(QStringLiteral("ffmpeg"));
    return true;
}
void VideoPreviewController::releaseMediaRuntime() {
    if (!m_mediaLease) return;
    m_bridge->invoke(QStringLiteral("video_release_runtime"));
    m_mediaLease = false;
    m_ffmpeg.clear();
}
void VideoPreviewController::updatePosition(double position) {
    if (!qFuzzyCompare(1 + m_position, 1 + position)) { m_position = position; emit positionChanged(); }
}
bool VideoPreviewController::checkMediaRuntimeAfterFailure() {
    if (m_closed || !m_mediaAvailable) return false;
    const auto runtime = m_bridge->invoke(QStringLiteral("get_media_runtime"));
    if (runtime.ok) return false;
    m_plugins->refresh();
    m_message = userMessage(runtime.errorMessage);
    emit changed();
    return true;
}
void VideoPreviewController::refreshState(bool startup) {
    if (m_closed) return;
    const auto result = m_bridge->invoke(QStringLiteral("video_get_state"));
    if (!result.ok) { m_message = userMessage(result.errorMessage); emit changed(); return; }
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
    // Once probed, playback position and controls are owned by the desktop.
    // Queued persistence events may describe an earlier local position.
    if (selectedChanged || !m_loaded) {
        m_duration = playback.value(QStringLiteral("duration")).toDouble();
        m_fps = std::max(1.0, playback.value(QStringLiteral("fps")).toDouble(30));
        m_rate = playback.value(QStringLiteral("rate")).toDouble(1);
        m_volume = playback.value(QStringLiteral("volume")).toDouble(1);
        if (m_volume > 0) m_unmutedVolume = m_volume;
        m_audio->setVolume(m_volume);
        m_resolution = playback.value(QStringLiteral("resolution")).toInt();
        updatePosition(playback.value(QStringLiteral("position")).toDouble());
    }
    emit changed();
    if (selectedChanged && !selection.isEmpty() && !(startup && !m_mediaAvailable)) probe();
}
void VideoPreviewController::resetSelection() {
    ++m_generation;
    ++m_thumbnailGeneration;
    if (m_previewCancel) m_previewCancel->store(true, std::memory_order_release);
    if (m_thumbCancel) m_thumbCancel->store(true, std::memory_order_release);
    cancelWarm();
    m_audio->stop();
    m_stream->stop();
    cancelFrame();
    m_seekDecoder->cancelAndWait();
    m_warmer->cancelAndWait();
    releaseMediaRuntime();
    m_proxyTimer.stop();
    m_positionTimer.stop();
    m_refineTimer.stop();
    m_scrubbing = m_scrubResume = false;
    m_proxyPending = false; m_proxyReady = false; m_hasAudio = false;
    m_proxyPath.clear();
    m_previewColorFilter.clear();
    m_timer.stop(); m_playing = false; m_loaded = false; m_probing = false;
    m_videoWidth = m_videoHeight = 0;
    m_approximate = false;
    m_frameSource.clear(); m_message.clear();
    m_thumbnails.clear(); m_thumbQueued = false; m_detailed = false;
    clearPreview();
    m_cache->clear();
    m_store->clear();
    updateResolutions(0);
    emit thumbnailsChanged(); emit frameChanged();
    fit();
}
std::optional<QJsonObject> VideoPreviewController::PlaylistEdit::resolve(const QVariantList &playlist) const {
    if (path.isEmpty()) return args; // Add and clear do not refer to rows.
    const auto indexOf = [&playlist](const QString &file) {
        for (int i = 0; i < playlist.size(); ++i)
            if (playlist.at(i).toMap().value(QStringLiteral("path")).toString() == file) return i;
        return -1;
    };
    const int from = indexOf(path);
    if (from < 0) return std::nullopt;
    if (targetPath.isEmpty()) return QJsonObject{{QStringLiteral("index"), from}};
    const int to = indexOf(targetPath);
    if (to < 0) return std::nullopt;
    return QJsonObject{{QStringLiteral("from"), from}, {QStringLiteral("to"), to}};
}
void VideoPreviewController::edit(PlaylistEdit command) {
    if (m_closed) return;
    // Keep the old selection until its last seek has committed. Never spin
    // the GUI event loop waiting for a write or an unrelated RPC worker.
    if (m_positionTimer.isActive()) persistPosition();
    if (m_persisting || !m_deferredEdits.isEmpty()) {
        m_deferredEdits.enqueue(std::move(command));
        emit changed();
        return;
    }
    applyEdit(command);
}
void VideoPreviewController::applyEdit(const PlaylistEdit &command) {
    const auto args = command.resolve(m_playlist);
    // An earlier command already removed this file or its drop target.
    if (!args) { emit changed(); return; }
    const auto result = m_bridge->invoke(command.method, *args);
    if (!result.ok) { m_message = userMessage(result.errorMessage); emit changed(); return; }
    const auto previousSelection = m_selected;
    refreshState(false);
    if ((command.method == QStringLiteral("video_add_files") || command.method == QStringLiteral("video_select")) &&
        m_selected == previousSelection && !m_selected.isEmpty() && !m_loaded)
        probe();
}
void VideoPreviewController::setting(const QString &key, const QJsonValue &value) {
    persist(QStringLiteral("video_set_playback"), {{QStringLiteral("setting"), QJsonObject{{key, value}}}});
}
void VideoPreviewController::persist(const QString &method, const QJsonObject &args) {
    if (m_closed) return;
    // Coalesce adjacent writes for the same setting (e.g. the volume slider).
    if (!m_persistence.isEmpty() && m_persistence.back().first == method &&
        m_persistence.back().second.value(QStringLiteral("setting")).toObject().keys() ==
            args.value(QStringLiteral("setting")).toObject().keys()) {
        m_persistence.back().second = args;
    } else {
        m_persistence.enqueue({method, args});
    }
    dispatchPersistence();
}
void VideoPreviewController::dispatchPersistence() {
    if (m_closed || m_persisting || m_persistence.isEmpty()) return;
    const auto command = m_persistence.dequeue();
    m_persisting = true;
    // The controller drains this pool before destruction. Only the posted
    // completion touches UI state, and it is discarded with the QObject.
    m_writer.start([this, bridge = m_bridge, command] {
        const auto result = bridge->invoke(command.first, command.second);
        QMetaObject::invokeMethod(this, [this, result] {
            if (m_closed) return;
            m_persisting = false;
            if (!result.ok) { m_message = userMessage(result.errorMessage); emit changed(); }
            if (!m_persistence.isEmpty()) {
                dispatchPersistence();
                return;
            }
            if (m_deferredEdits.isEmpty()) {
                if (std::exchange(m_refreshAfterWrite, false)) refreshState();
                return;
            }
            // The user may have scrubbed again while the previous write ran.
            if (m_positionTimer.isActive()) persistPosition();
            while (!m_closed && !m_persisting && !m_deferredEdits.isEmpty()) {
                m_refreshAfterWrite = false; // applyEdit refreshes the resulting state.
                applyEdit(m_deferredEdits.dequeue());
            }
        }, Qt::QueuedConnection);
    });
}
void VideoPreviewController::persistPosition() {
    m_positionTimer.stop();
    if (m_loaded) persist(QStringLiteral("video_seek"), {{QStringLiteral("seconds"), m_position}});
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
    if (m_closed) return;
    if (!m_mediaAvailable) {
        if (!m_mediaInstalling) emit mediaInstallPromptRequested({});
        return;
    }
    addFiles(QFileDialog::getOpenFileNames(nullptr, QStringLiteral("打开视频"), {},
        QStringLiteral("视频文件 (*.mp4 *.mkv *.mov *.avi *.webm *.m4v *.ts);;所有文件 (*)")));
}
void VideoPreviewController::openDroppedFiles(const QStringList &values) {
    if (m_closed) return;
    const auto files = localVideos(values);
    if (files.isEmpty()) return;
    if (!m_mediaAvailable) {
        emit mediaInstallPromptRequested(files);
        return;
    }
    addFiles(files);
}
void VideoPreviewController::addFiles(const QStringList &values) {
    const auto files = localVideos(values);
    if (!files.isEmpty()) edit({QStringLiteral("video_add_files"), {{QStringLiteral("files"), QJsonArray::fromStringList(files)}}});
}
void VideoPreviewController::selectVideo(int index) {
    if (index < 0 || index >= m_playlist.size()) return;
    const auto path = m_playlist.at(index).toMap().value(QStringLiteral("path")).toString();
    pause();
    edit({QStringLiteral("video_select"), {}, path});
}
void VideoPreviewController::removeVideo(int index) {
    if (index < 0 || index >= m_playlist.size()) return;
    const auto entry = m_playlist.at(index).toMap();
    if (entry.value(QStringLiteral("selected")).toBool()) pause();
    edit({QStringLiteral("video_remove"), {}, entry.value(QStringLiteral("path")).toString()});
}
void VideoPreviewController::reorderVideo(int from, int to) {
    if (from >= 0 && to >= 0 && from < m_playlist.size() && to < m_playlist.size())
        edit({QStringLiteral("video_reorder"), {},
              m_playlist.at(from).toMap().value(QStringLiteral("path")).toString(),
              m_playlist.at(to).toMap().value(QStringLiteral("path")).toString()});
}
void VideoPreviewController::clearPlaylist() { pause(); edit({QStringLiteral("video_clear")}); }
void VideoPreviewController::probe() {
    if (m_closed || m_probing || m_selected.isEmpty()) return;
    if (m_mediaInstalling) {
        m_message = QStringLiteral("正在安装视频插件，安装完成后将自动打开视频。");
        emit changed();
        return;
    }
    // Rust resolves the same paired runtime for metadata, proxies and every
    // desktop decoder. Refresh on each open so a repaired installation can retry.
    const auto runtime = m_bridge->invoke(QStringLiteral("video_acquire_runtime"));
    m_mediaLease = m_mediaLease || runtime.ok;
    m_ffmpeg = runtime.object().value(QStringLiteral("ffmpeg")).toString();
    if (!runtime.ok || !QFileInfo(m_ffmpeg).isAbsolute() || m_ffmpeg.isEmpty()) {
        resetSelection();
        m_plugins->refresh();
        m_message = runtime.ok ? QStringLiteral("视频插件路径不可用，请修复视频插件。") : userMessage(runtime.errorMessage);
        emit changed();
        return;
    }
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
            m_videoWidth = metadata.value(QStringLiteral("width")).toInt();
            m_videoHeight = metadata.value(QStringLiteral("height")).toInt();
            m_hasAudio = metadata.value(QStringLiteral("has_audio")).toBool();
            m_previewColorFilter = metadata.value(QStringLiteral("preview_color_filter")).toString();
            updateResolutions(std::min(m_videoWidth, m_videoHeight));
            updatePosition(std::clamp(m_position, 0.0, m_duration));
            requestFrame(m_position);
            scheduleProxy();
        } else {
            resetSelection();
            m_message = userMessage(result.errorMessage);
        }
        emit changed();
    });
}
void VideoPreviewController::scheduleProxy() {
    if (!m_playing && m_loaded && !m_proxyReady && !m_proxyPending && !m_closed)
        m_proxyTimer.start();
}
void VideoPreviewController::scheduleWarm() {
    cancelWarm();
    if (m_loaded && !m_playing && !m_scrubbing && !m_closed && m_previewActive)
        m_warmTimer.start();
}
void VideoPreviewController::cancelWarm() {
    m_warmTimer.stop();
    m_warmer->cancel();
}
void VideoPreviewController::warmNeighborhood(int direction) {
    if (!m_loaded || m_playing || m_scrubbing || m_closed || !m_previewActive) return;
    m_warmTimer.stop();
    m_warmer->request({m_ffmpeg, m_selected, outputSize(), m_position, m_duration, m_fps,
                       direction < 0 ? -1 : 1, m_previewColorFilter});
}
void VideoPreviewController::prepareProxy() {
    const int height = std::min({m_videoWidth, m_videoHeight, 720});
    if (height < 2 || m_proxyPending || m_proxyReady || m_closed || m_playing) return;
    const auto generation = m_generation;
    m_proxyPending = true;
    emit changed();
    m_bridge->invokeAsync(QStringLiteral("video_prepare_proxy"), {{QStringLiteral("height"), height}}, this,
        [this, generation](const RustResult &result) {
            if (m_closed || generation != m_generation) return;
            m_proxyPending = false;
            m_proxyPath = result.ok ? nativePath(result.stringValue()) : QString();
            m_proxyReady = !m_proxyPath.isEmpty();
            if (!result.ok) checkMediaRuntimeAfterFailure();
            emit changed();
        });
}
void VideoPreviewController::startAudio() {
    if (!m_hasAudio || !m_playing) return;
    m_audio->setVolume(m_volume);
    m_audio->start(m_ffmpeg, m_selected, m_playOrigin, m_rate);
}
void VideoPreviewController::updateResolutions(int shortSide) {
    QVariantList options{QVariantMap{{QStringLiteral("label"), QStringLiteral("原生")}, {QStringLiteral("value"), 0}}};
    const std::array<int, 4> sizes{720, 1080, 1440, 2160};
    const std::array<QString, 4> labels{QStringLiteral("720P"), QStringLiteral("1080P"),
                                       QStringLiteral("2K"), QStringLiteral("4K")};
    for (size_t i = 0; i < sizes.size(); ++i) {
        if (sizes[i] <= shortSide)
            options.append(QVariantMap{{QStringLiteral("label"), labels[i]}, {QStringLiteral("value"), sizes[i]}});
    }
    m_resolutions = options;
    emit resolutionOptionsChanged();
}
QSize VideoPreviewController::outputSize() const {
    const double aspect = double(m_videoWidth) / std::max(1, m_videoHeight);
    const double fittedHeight = std::min(double(m_viewHeight), m_viewWidth / std::max(0.001, aspect));
    constexpr std::array<int, 6> buckets{600, 720, 1080, 1440, 2160, 4320};
    const auto bucket = std::lower_bound(buckets.begin(), buckets.end(), fittedHeight);
    double scale = std::min(1.0, double(bucket == buckets.end() ? buckets.back() : *bucket) /
                                 std::max(1, m_videoHeight));
    if (m_resolution > 0)
        scale = std::min(scale, double(m_resolution) / std::max(1, std::min(m_videoWidth, m_videoHeight)));
    return {std::max(2, int(m_videoWidth * scale) & ~1), std::max(2, int(m_videoHeight * scale) & ~1)};
}
void VideoPreviewController::presentFrame(double position, const QImage &image, bool approximate) {
    m_store->putLive(image);
    m_frameSource = sourcePrefix + QStringLiteral("live/%1").arg(++m_imageId);
    m_approximate = approximate;
    m_message.clear();
    updatePosition(std::min(position, m_duration));
    emit frameChanged();
}
void VideoPreviewController::cancelFrame() {
    m_seekDecoder->cancel();
    m_framePending = false;
    m_resumeAfterFrame = false;
}
void VideoPreviewController::requestFrame(double position, bool allowProxy) {
    if (m_closed || !m_loaded || !std::isfinite(position)) return;
    position = std::clamp(position, 0.0, std::max(0.0, m_duration));
    m_seekDecoder->cancel();
    m_framePending = false;
    updatePosition(position);
    if (auto cached = m_cache->get(position, outputSize(), allowProxy, 0.45 / m_fps)) {
        presentFrame(position, cached->image, cached->approximate);
        emit changed();
        if (m_resumeAfterFrame) {
            m_resumeAfterFrame = false;
            play();
        }
        return;
    }
    const bool proxy = allowProxy && m_proxyReady;
    m_framePending = true;
    m_seekDecoder->request({m_ffmpeg, proxy ? m_proxyPath : m_selected, outputSize(),
                            position, m_duration, m_fps, proxy, proxy ? QString() : m_previewColorFilter});
    m_timer.start();
    emit changed();
}
void VideoPreviewController::seek(double position) {
    if (!m_loaded || !std::isfinite(position)) return;
    pause();
    m_refineTimer.stop();
    requestFrame(position);
    persistPosition();
    scheduleWarm();
}
void VideoPreviewController::scrub(double position) {
    if (!m_loaded || !std::isfinite(position)) return;
    if (m_playing) pause();
    cancelWarm();
    requestFrame(position, m_scrubbing);
    if (m_scrubbing) m_refineTimer.start();
    else m_positionTimer.start();
}
void VideoPreviewController::beginScrub() {
    if (m_scrubbing || !m_loaded) return;
    m_scrubResume = m_playing;
    pause();
    cancelWarm();
    m_scrubbing = true;
    clearPreview();
}
void VideoPreviewController::endScrub(double position) {
    if (!m_loaded || !std::isfinite(position)) return;
    m_scrubbing = false;
    m_refineTimer.stop();
    m_resumeAfterFrame = std::exchange(m_scrubResume, false);
    requestFrame(position);
    persistPosition();
    if (!m_resumeAfterFrame && !m_playing) scheduleWarm();
}
void VideoPreviewController::step(int direction) {
    if (!m_loaded || m_closed || direction == 0) return;
    pause();
    m_refineTimer.stop();
    const double nextPos = std::clamp(m_position + direction / m_fps, 0.0, m_duration);
    requestFrame(nextPos);
    m_warmTimer.stop();
    if (!m_cache->hasDirectionalCoverage(nextPos, outputSize(), m_fps, direction, 12))
        warmNeighborhood(direction);
    m_positionTimer.start();
}
void VideoPreviewController::startStream() {
    cancelWarm();
    cancelFrame();
    m_proxyTimer.stop();
    m_refineTimer.stop();
    m_audio->stop();
    m_playOrigin = std::min(m_position, std::max(0.0, m_duration - 1.0 / m_fps));
    m_clockOffset = 0;
    m_lastTarget = m_playOrigin;
    m_clock.invalidate();
    m_streamStartup.start();
    m_stream->start(m_ffmpeg, m_selected, outputSize(), m_playOrigin, m_fps, m_previewColorFilter);
    startAudio();
    m_timer.start();
}
void VideoPreviewController::tick() {
    if (m_closed) return;
    if (!m_playing) {
        if (auto frame = m_seekDecoder->take()) {
            m_framePending = false;
            if (!frame->image.isNull()) {
                const bool initial = m_frameSource.isEmpty();
                m_cache->put(*frame);
                presentFrame(frame->position, frame->image, frame->approximate);
                if (initial) scheduleWarm();
            }
            else {
                m_message = QStringLiteral("无法读取视频帧");
                checkMediaRuntimeAfterFailure();
            }
            const bool resume = std::exchange(m_resumeAfterFrame, false);
            emit changed();
            if (resume && !frame->image.isNull()) play();
        }
        if (!m_playing && !m_framePending) m_timer.stop();
        return;
    }
    if (!m_loaded || !m_previewActive) return;
    if (!m_clock.isValid()) {
        if (m_audio->isRunning() && !m_audio->isReady() && m_streamStartup.elapsed() < 300) return;
        if (auto first = m_stream->take(m_playOrigin)) {
            m_cache->put(*first);
            presentFrame(first->position, first->image);
            m_clock.start();
            m_audio->release();
        } else if (m_stream->drained()) {
            pause();
            m_message = QStringLiteral("无法读取视频帧");
            checkMediaRuntimeAfterFailure();
            emit changed();
        }
        return;
    }
    // Only advanced hardware readings re-anchor the wall clock. Interpolate
    // between DMA updates, or continue on wall time if the audio clock stalls.
    const auto elapsed = m_audio->elapsedSeconds();
    if (elapsed && *elapsed > m_clockOffset + 1e-6) {
        m_clockOffset = *elapsed;
        m_clock.restart();
    }
    const auto sinceProgress = m_clock.elapsed();
    double extrapolation = double(sinceProgress) * m_rate / 1000.0;
    if (elapsed && m_audio->isRunning() && m_clockOffset > 0 && sinceProgress <= 300)
        extrapolation = std::min(extrapolation, 0.1 * m_rate);
    // A new audio reading may lag the previous extrapolation, but video must
    // never move backward within a stream.
    const double target = std::max(m_lastTarget, m_playOrigin + m_clockOffset + extrapolation);
    m_lastTarget = target;
    std::optional<DecodedFrame> latest;
    while (auto frame = m_stream->take(target)) {
        m_cache->put(*frame);
        latest = std::move(frame);
    }
    if (latest) presentFrame(latest->position, latest->image);
    if (m_stream->drained()) {
        if (m_stream->failed()) {
            pause();
            m_message = QStringLiteral("无法读取视频帧");
            checkMediaRuntimeAfterFailure();
            emit changed();
        } else if (target >= m_duration) {
            updatePosition(m_duration);
            pause();
        }
    }
}
void VideoPreviewController::play() {
    if (!m_loaded || m_playing || m_closed || !m_previewActive || !m_deferredEdits.isEmpty()) return;
    if (m_positionTimer.isActive()) persistPosition();
    if (m_position >= m_duration) {
        updatePosition(0);
        persistPosition();
    }
    m_playing = true;
    m_message.clear();
    startStream();
    setting(QStringLiteral("playing"), true);
    emit changed();
}
void VideoPreviewController::pause() {
    m_resumeAfterFrame = false;
    if (!m_playing) return;
    m_playing = false;
    m_timer.stop();
    for (const auto &frame : m_stream->stopAndDrain()) m_cache->put(frame);
    m_audio->stop();
    setting(QStringLiteral("playing"), false);
    persistPosition();
    scheduleProxy();
    scheduleWarm();
    emit changed();
}
void VideoPreviewController::togglePlayback() { if (m_playing) pause(); else play(); }
void VideoPreviewController::setRate(double rate) {
    if (!std::isfinite(rate) || rate <= 0) return;
    m_rate = std::clamp(rate, 0.1, 8.0);
    setting(QStringLiteral("rate"), m_rate);
    if (m_playing) startStream();
    emit changed();
}
void VideoPreviewController::setVolume(double volume) {
    if (!std::isfinite(volume)) return;
    m_volume = std::clamp(volume, 0.0, 1.0);
    if (m_volume > 0) m_unmutedVolume = m_volume;
    m_audio->setVolume(m_volume);
    setting(QStringLiteral("volume"), m_volume);
    emit changed();
}
void VideoPreviewController::toggleMute() {
    setVolume(m_volume > 0 ? 0 : m_unmutedVolume);
}
void VideoPreviewController::setResolution(int value) {
    if (value < 0 || !m_loaded || value == m_resolution) return;
    cancelWarm();
    m_resolution = value;
    m_cache->clear();
    setting(QStringLiteral("resolution"), value == 0 ? QJsonValue(QJsonValue::Null) : QJsonValue(value));
    if (m_playing) startStream();
    else requestFrame(m_position);
    emit changed();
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
    const auto previousSize = outputSize();
    if (std::isfinite(width)) m_viewWidth = static_cast<int>(std::clamp(width, 80.0, 16384.0));
    if (std::isfinite(height)) m_viewHeight = static_cast<int>(std::clamp(height, 80.0, 4320.0));
    if (m_loaded && outputSize() != previousSize) scheduleWarm();
}
void VideoPreviewController::setPreviewActive(bool active) {
    m_previewActive = active;
    if (!active) { pause(); clearPreview(); }
    else if (!m_loaded && !m_selected.isEmpty() && m_mediaAvailable) probe();
}
void VideoPreviewController::requestPreview(double position) {
    if (m_closed || !m_loaded || !std::isfinite(position)) return;
    const auto target = std::clamp(position, 0.0, m_duration);
    if (m_previewPending && target == m_previewTarget) return;
    m_previewTarget = target;
    m_previewSource.clear();
    if (m_previewPending) {
        ++m_previewGeneration;
        m_previewCancel->store(true, std::memory_order_release);
        m_previewQueued = true;
        emit previewChanged();
        return;
    }
    const auto generation = m_generation;
    const auto previewGeneration = ++m_previewGeneration;
    const auto time = m_previewTarget;
    m_previewPending = true;
    m_previewQueued = false;
    m_previewCancel = std::make_shared<std::atomic<bool>>(false);
    emit previewChanged();
    // Filmstrip extraction does not mutate the playback position, unlike video_scrub.
    m_bridge->requestFilmstripAsync(QVector<double>{time}, static_cast<quint32>(std::min(m_viewHeight, 240)), this,
        [this, generation, previewGeneration, time](bool ok, const QVector<RustFilmstripFrame> &frames, const QString &errorMessage) {
            Q_UNUSED(errorMessage);
            m_previewPending = false;
            if (m_closed) return;
            if (!ok && generation == m_generation && previewGeneration == m_previewGeneration)
                checkMediaRuntimeAfterFailure();
            if (!m_previewQueued && generation == m_generation && previewGeneration == m_previewGeneration && ok && !frames.isEmpty()) {
                const auto &image = frames.first().image;
                if (!image.isNull()) {
                    const auto id = QStringLiteral("preview-%1").arg(++m_imageId);
                    m_store->put(id, image);
                    m_previewSource = sourcePrefix + id;
                    m_previewTime = time;
                }
            }
            if (std::exchange(m_previewQueued, false)) {
                requestPreview(m_previewTarget);
                if (m_previewPending) return;
            }
            emit previewChanged();
        }, m_previewCancel);
}
void VideoPreviewController::clearPreview() {
    if (m_previewCancel) m_previewCancel->store(true, std::memory_order_release);
    ++m_previewGeneration;
    m_previewQueued = false;
    m_previewSource.clear();
    m_previewTarget = -1;
    emit previewChanged();
}
void VideoPreviewController::requestThumbnails(double start, double end, double pixelsPerSecond) {
    if (m_closed || !m_loaded || !std::isfinite(start) || !std::isfinite(end) ||
        !std::isfinite(pixelsPerSecond) || pixelsPerSecond <= 0 || end <= start) return;
    start = std::clamp(start, 0.0, m_duration);
    end = std::clamp(end, start, m_duration);
    if (end <= start) return;
    if (m_thumbPending && (m_thumbQueued || !m_thumbCancel->load(std::memory_order_acquire)) &&
        m_thumbStart == start && m_thumbEnd == end && m_thumbScale == pixelsPerSecond) return;
    m_thumbStart = start;
    m_thumbEnd = end;
    m_thumbScale = pixelsPerSecond;
    if (m_thumbPending) {
        // Invalidate even an already decoded batch whose GUI callback is queued.
        // Its completion will start only the newest requested range.
        ++m_thumbnailGeneration;
        m_thumbCancel->store(true, std::memory_order_release);
        m_thumbQueued = true;
        return;
    }
    const double interval = std::max(1.0 / m_fps, 80.0 / pixelsPerSecond);
    const int count = static_cast<int>(std::clamp(std::ceil((end - start) / interval), 1.0, 48.0));
    const double span = (end - start) / count;
    QVector<double> times;
    times.reserve(count);
    for (int i = 0; i < count; ++i) times.append(start + i * span);
    const auto generation = m_generation;
    const auto thumbnailGeneration = ++m_thumbnailGeneration;
    m_thumbPending = true;
    m_thumbQueued = false;
    m_detailed = interval <= 1.01 / m_fps;
    m_thumbCancel = std::make_shared<std::atomic<bool>>(false);
    emit thumbnailsChanged();
    m_bridge->requestFilmstripAsync(times, 80u, this,
        [this, generation, thumbnailGeneration, span, end](bool ok, const QVector<RustFilmstripFrame> &frames, const QString &errorMessage) {
            Q_UNUSED(errorMessage);
            m_thumbPending = false;
            if (m_closed) return;
            if (!ok && generation == m_generation && thumbnailGeneration == m_thumbnailGeneration)
                checkMediaRuntimeAfterFailure();
            if (generation == m_generation && thumbnailGeneration == m_thumbnailGeneration && ok) {
                QVariantList next;
                for (const auto &frame : frames) {
                    const double time = frame.time;
                    const auto &image = frame.image;
                    if (image.isNull()) continue;
                    const auto id = QStringLiteral("thumb-%1").arg(++m_imageId);
                    m_store->put(id, image);
                    next.append(QVariantMap{{QStringLiteral("start"), time}, {QStringLiteral("end"), std::min(end, time + span)}, {QStringLiteral("source"), sourcePrefix + id}});
                }
                m_thumbnails = next;
            }
            if (std::exchange(m_thumbQueued, false)) {
                requestThumbnails(m_thumbStart, m_thumbEnd, m_thumbScale);
                if (m_thumbPending) return;
            }
            emit thumbnailsChanged();
        }, m_thumbCancel);
}
void VideoPreviewController::shutdown() {
    if (m_closed) return;
    pause();
    if (m_positionTimer.isActive()) persistPosition();
    m_closed = true;
    if (m_previewCancel) m_previewCancel->store(true, std::memory_order_release);
    if (m_thumbCancel) m_thumbCancel->store(true, std::memory_order_release);
    cancelWarm();
    m_timer.stop();
    m_proxyTimer.stop();
    m_refineTimer.stop();
    m_positionTimer.stop();
    m_audio->stop();
    m_stream->stop();
    cancelFrame();
    ++m_generation;
    m_seekDecoder->cancelAndWait();
    m_warmer->cancelAndWait();
    releaseMediaRuntime();
    // The application event loop may already be stopped. Finish this
    // controller's writes without waiting for callbacks or the general pool.
    if (!m_persistence.isEmpty() || !m_deferredEdits.isEmpty()) {
        m_writer.start([bridge = m_bridge, writes = std::move(m_persistence), edits = std::move(m_deferredEdits)] {
            for (const auto &command : writes) bridge->invoke(command.first, command.second);
            // GUI callbacks no longer refresh m_playlist during shutdown.
            for (const auto &command : edits) {
                QVariantList rows;
                if (!command.path.isEmpty()) {
                    const auto state = bridge->invoke(QStringLiteral("video_get_state"));
                    if (!state.ok) continue;
                    rows = state.object().value(QStringLiteral("playlist")).toObject()
                        .value(QStringLiteral("playlist")).toArray().toVariantList();
                }
                if (const auto args = command.resolve(rows)) bridge->invoke(command.method, *args);
            }
        });
    }
    m_writer.waitForDone();
    m_cache->clear();
    m_store->clear();
}
