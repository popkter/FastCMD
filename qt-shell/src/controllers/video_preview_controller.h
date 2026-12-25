#pragma once
#include <atomic>
#include <QObject>
#include <QVariant>
#include <QJsonObject>
#include <QImage>
#include <QTimer>
#include <QElapsedTimer>
#include <QPointF>
#include <QQueue>
#include <QThreadPool>
#include <memory>
#include <optional>

class RustBridge;
class PluginController;
class QQuickImageProvider;
struct VideoFrameStore;
class WinMmAudioPlayer;
class VideoStreamDecoder;
class VideoSeekDecoder;
class ScrubCache;
class ScrubCacheWarmer;
class VideoPreviewController : public QObject {
    Q_OBJECT
    Q_PROPERTY(QVariantList playlist READ playlist NOTIFY playlistChanged)
    Q_PROPERTY(QVariantList thumbnails READ thumbnails NOTIFY thumbnailsChanged)
    Q_PROPERTY(bool playing READ playing NOTIFY changed)
    Q_PROPERTY(bool busy READ busy NOTIFY changed)
    Q_PROPERTY(bool thumbnailBusy READ thumbnailBusy NOTIFY thumbnailsChanged)
    Q_PROPERTY(bool detailed READ detailed NOTIFY thumbnailsChanged)
    Q_PROPERTY(bool loaded READ loaded NOTIFY changed)
    Q_PROPERTY(bool mediaAvailable READ mediaAvailable NOTIFY mediaChanged)
    Q_PROPERTY(bool mediaRepairable READ mediaRepairable NOTIFY mediaChanged)
    Q_PROPERTY(bool mediaInstalling READ mediaInstalling NOTIFY mediaChanged)
    Q_PROPERTY(int mediaInstallProgress READ mediaInstallProgress NOTIFY mediaChanged)
    Q_PROPERTY(QString mediaInstallStatus READ mediaInstallStatus NOTIFY mediaChanged)
    Q_PROPERTY(QString mediaPluginVersion READ mediaPluginVersion NOTIFY mediaChanged)
    Q_PROPERTY(QString mediaPluginDirectory READ mediaPluginDirectory NOTIFY mediaChanged)
    Q_PROPERTY(double duration READ duration NOTIFY changed)
    Q_PROPERTY(double nominalFps READ nominalFps NOTIFY changed)
    Q_PROPERTY(double position READ position NOTIFY positionChanged)
    Q_PROPERTY(QString frameSource READ frameSource NOTIFY frameChanged)
    Q_PROPERTY(bool previewApproximate READ previewApproximate NOTIFY frameChanged)
    Q_PROPERTY(QString fileName READ fileName NOTIFY changed)
    Q_PROPERTY(QString message READ message NOTIFY changed)
    Q_PROPERTY(bool listVisible READ listVisible NOTIFY changed)
    Q_PROPERTY(double rate READ rate NOTIFY changed)
    Q_PROPERTY(double volume READ volume NOTIFY changed)
    Q_PROPERTY(int resolution READ resolution NOTIFY changed)
    Q_PROPERTY(bool previewOptimizing READ previewOptimizing NOTIFY changed)
    Q_PROPERTY(bool previewReady READ previewReady NOTIFY changed)
    Q_PROPERTY(QVariantList resolutionOptions READ resolutionOptions NOTIFY resolutionOptionsChanged)
    Q_PROPERTY(QString previewSource READ previewSource NOTIFY previewChanged)
    Q_PROPERTY(double previewTime READ previewTime NOTIFY previewChanged)
    Q_PROPERTY(double previewTarget READ previewTarget NOTIFY previewChanged)
    Q_PROPERTY(bool previewBusy READ previewBusy NOTIFY previewChanged)
    Q_PROPERTY(double zoomFactor READ zoomFactor NOTIFY transformChanged)
    Q_PROPERTY(QPointF panOffset READ panOffset NOTIFY transformChanged)
public:
    explicit VideoPreviewController(RustBridge *bridge, PluginController *plugins, QObject *parent = nullptr);
    ~VideoPreviewController() override;
    QQuickImageProvider *createImageProvider() const;
    QVariantList playlist() const { return m_playlist; }
    QVariantList thumbnails() const { return m_thumbnails; }
    bool playing() const { return m_playing; }
    bool busy() const { return !m_deferredEdits.isEmpty() || m_probing || (!m_playing && m_framePending); }
    bool thumbnailBusy() const { return m_thumbPending; }
    bool detailed() const { return m_detailed; }
    bool loaded() const { return m_loaded; }
    bool mediaAvailable() const { return m_mediaAvailable; }
    bool mediaRepairable() const { return m_mediaRepairable; }
    bool mediaInstalling() const { return m_mediaInstalling; }
    int mediaInstallProgress() const { return m_mediaInstallProgress; }
    QString mediaInstallStatus() const { return m_mediaInstallStatus; }
    QString mediaPluginVersion() const { return m_mediaPluginVersion; }
    QString mediaPluginDirectory() const { return m_mediaPluginDirectory; }
    Q_INVOKABLE bool installMediaRuntime();
    Q_INVOKABLE bool cancelMediaInstall();
    double duration() const { return m_duration; }
    double nominalFps() const { return m_fps; }
    double position() const { return m_position; }
    QString frameSource() const { return m_frameSource; }
    bool previewApproximate() const { return m_approximate; }
    QString fileName() const { return m_fileName; }
    QString message() const { return m_message; }
    bool listVisible() const { return m_listVisible; }
    double rate() const { return m_rate; }
    double volume() const { return m_volume; }
    int resolution() const { return m_resolution; }
    bool previewOptimizing() const { return m_proxyPending; }
    bool previewReady() const { return m_proxyReady; }
    QVariantList resolutionOptions() const { return m_resolutions; }
    QString previewSource() const { return m_previewSource; }
    double previewTime() const { return m_previewTime; }
    double previewTarget() const { return m_previewTarget; }
    bool previewBusy() const { return m_previewPending; }
    double zoomFactor() const { return m_zoom; }
    QPointF panOffset() const { return m_pan; }
    Q_INVOKABLE void chooseFiles();
    Q_INVOKABLE bool acceptsVideoDrop(const QStringList &values) const;
    Q_INVOKABLE void openDroppedFiles(const QStringList &values);
    Q_INVOKABLE void addFiles(const QStringList &values);
    Q_INVOKABLE void selectVideo(int index);
    Q_INVOKABLE void removeVideo(int index);
    Q_INVOKABLE void reorderVideo(int from, int to);
    Q_INVOKABLE void clearPlaylist();
    Q_INVOKABLE void probe();
    Q_INVOKABLE void toggleList();
    Q_INVOKABLE void closeList();
    Q_INVOKABLE void zoom(double factor);
    Q_INVOKABLE void pan(double x, double y);
    Q_INVOKABLE void fit();
    Q_INVOKABLE void resetZoom() { fit(); }
    Q_INVOKABLE bool copyViewportImage(const QImage &image);
    Q_INVOKABLE bool copyFrameToClipboard();
    Q_INVOKABLE void setRate(double rate);
    Q_INVOKABLE void setVolume(double volume);
    Q_INVOKABLE void toggleMute();
    Q_INVOKABLE void setResolution(int value);
    Q_INVOKABLE void seek(double position);
    Q_INVOKABLE void scrub(double position);
    Q_INVOKABLE void beginScrub();
    Q_INVOKABLE void endScrub(double position);
    Q_INVOKABLE void step(int direction);
    Q_INVOKABLE void togglePlayback();
    Q_INVOKABLE void play();
    Q_INVOKABLE void pause();
    Q_INVOKABLE void setPreviewViewport(double width, double height);
    Q_INVOKABLE void setPreviewActive(bool active);
    Q_INVOKABLE void requestPreview(double position);
    Q_INVOKABLE void clearPreview();
    Q_INVOKABLE void requestThumbnails(double start, double end, double pixelsPerSecond);
    Q_INVOKABLE void shutdown();
signals:
    void mediaChanged();
    void mediaInstallPromptRequested(const QStringList &pendingUrls);
    void mediaInstallFinished(bool success, const QString &message);
    void changed();
    void positionChanged();
    void frameChanged();
    void playlistChanged();
    void thumbnailsChanged();
    void resolutionOptionsChanged();
    void zoomRequested(double factor);
    void fitRequested();
    void previewChanged();
    void transformChanged();
private:
    friend struct VideoPreviewControllerTestAccess;
    void refreshState(bool startup = false);
    void refreshMediaState();
    bool checkMediaRuntimeAfterFailure();
    void releaseMediaRuntime();
    // The playlist store identifies entries by their unique path. Row numbers
    // belong to the view at click time and can change between queued edits.
    struct PlaylistEdit {
        QString method;
        QJsonObject args;
        QString path, targetPath;
        std::optional<QJsonObject> resolve(const QVariantList &playlist) const;
    };
    void edit(PlaylistEdit command);
    void applyEdit(const PlaylistEdit &command);
    void setting(const QString &key, const QJsonValue &value);
    void persist(const QString &method, const QJsonObject &args);
    void dispatchPersistence();
    void persistPosition();
    void requestFrame(double position, bool allowProxy = false);
    void presentFrame(double position, const QImage &image, bool approximate = false);
    QSize outputSize() const;
    void startStream();
    void cancelFrame();
    void tick();
    void resetSelection();
    void startAudio();
    void prepareProxy();
    void scheduleProxy();
    void scheduleWarm();
    void cancelWarm();
    void warmNeighborhood(int direction);
    void updatePosition(double position);
    void updateResolutions(int shortSide);
    static QStringList localVideos(const QStringList &values);
    RustBridge *m_bridge;
    PluginController *m_plugins;
    bool m_mediaAvailable = false, m_mediaRepairable = false, m_mediaInstalling = false, m_mediaLease = false;
    int m_mediaInstallProgress = 0;
    QString m_mediaInstallStatus;
    QString m_mediaPluginVersion, m_mediaPluginDirectory, m_mediaLatestVersion, m_defaultMediaPluginDirectory;
    std::shared_ptr<VideoFrameStore> m_store;
    std::unique_ptr<WinMmAudioPlayer> m_audio;
    std::unique_ptr<VideoStreamDecoder> m_stream;
    std::unique_ptr<VideoSeekDecoder> m_seekDecoder;
    std::unique_ptr<ScrubCache> m_cache;
    std::unique_ptr<ScrubCacheWarmer> m_warmer;
    QString m_ffmpeg, m_proxyPath, m_previewColorFilter;
    QTimer m_timer, m_proxyTimer, m_refineTimer, m_positionTimer, m_warmTimer;
    QElapsedTimer m_clock, m_streamStartup;
    // Playback writes belong to the currently selected file until the next edit.
    // Retain them on the GUI thread for coalescing, with a single writer in flight.
    QThreadPool m_writer;
    QQueue<QPair<QString, QJsonObject>> m_persistence;
    QQueue<PlaylistEdit> m_deferredEdits;
    bool m_persisting = false, m_refreshAfterWrite = false;
    QVariantList m_playlist, m_thumbnails, m_resolutions;
    QString m_selected, m_fileName, m_message, m_frameSource, m_previewSource;
    double m_duration = 0, m_fps = 30, m_position = 0, m_rate = 1, m_volume = 1;
    double m_unmutedVolume = 1;
    double m_playOrigin = 0, m_previewTime = 0, m_previewTarget = -1, m_zoom = 1;
    double m_clockOffset = 0, m_lastTarget = 0;
    QPointF m_pan;
    int m_resolution = 0, m_viewWidth = 640, m_viewHeight = 360;
    int m_videoWidth = 0, m_videoHeight = 0;
    bool m_playing = false, m_loaded = false, m_probing = false, m_framePending = false;
    bool m_thumbPending = false, m_detailed = false, m_listVisible = false, m_previewPending = false;
    bool m_proxyReady = false, m_hasAudio = false;
    bool m_proxyPending = false, m_previewActive = true, m_closed = false, m_scrubbing = false;
    bool m_scrubResume = false, m_resumeAfterFrame = false, m_approximate = false;
    bool m_thumbQueued = false, m_previewQueued = false;
    double m_thumbStart = 0, m_thumbEnd = 0, m_thumbScale = 0;
    std::shared_ptr<std::atomic<bool>> m_previewCancel, m_thumbCancel;
    quint64 m_generation = 0, m_previewGeneration = 0, m_thumbnailGeneration = 0, m_imageId = 0;
};

