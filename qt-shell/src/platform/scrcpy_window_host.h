#pragma once

#include <QElapsedTimer>
#include <QImage>
#include <QMetaObject>
#include <QObject>
#include <QPointer>
#include <QRect>
#include <QRectF>
#include <QString>
#include <QTimer>

class QWindow;

class ScrcpyWindowHost final : public QObject {
    Q_OBJECT
public:
    explicit ScrcpyWindowHost(QObject *parent = nullptr);
    ~ScrcpyWindowHost() override;
    void setHostWindow(QWindow *window);
    void setSession(quint32 pid, const QString &title);
    void setGeometry(const QRect &rect, bool visible, bool overlayActive = false);
    void setFallbackVideoSize(const QSize &size);
    void observeOutput(const QString &text);
    bool isEmbedded() const { return m_embedded; }
    // While the overlay is active the last captured frame backs the QML surface.
    bool backingActive() const { return m_backingActive; }
    QImage backingFrame() const { return m_backingFrame; }
    // Logical geometry of the native video surface, in parent window
    // coordinates, matching the captured backing frame exactly.
    QRectF backingRect() const { return m_backingRect; }
    quint64 backingRevision() const { return m_backingRevision; }
    QSize videoSize() const { return !m_videoSize.isEmpty() ? m_videoSize : m_fallbackVideoSize; }

signals:
    void embedded(quint32 pid, const QString &title);
    void embeddingFailed(quint32 pid, const QString &title, const QString &message);
    void backingFrameChanged();
    void videoSizeChanged(const QSize &size);

private:
    void synchronize();
    void restoreChildInput();
    void discoverWindow();
    void fail(const QString &message);
    void scheduleOverlayHide();
    void cancelOverlayHide();
    void runOverlayHide(quint64 generation);
    void scheduleBackingClear();
    void cancelBackingClear();
    void runBackingClear(quint64 generation);
    void clearBackingFrame();

    QPointer<QWindow> m_window;
    QRect m_rect;
    bool m_visible = false;
    bool m_overlayActive = false;
    bool m_disabledByHost = false;
    bool m_embedded = false;
    bool m_backingActive = false;
    QImage m_backingFrame;
    QRectF m_backingRect;
    // Most recent non-null frame of the active session; survives tab switches
    // so returning behind an open overlay shows it without a native repaint.
    QImage m_sessionLastFrame;
    quint64 m_backingRevision = 0;
    quint64 m_hideGeneration = 0;
    quint64 m_backingClearGeneration = 0;
    QMetaObject::Connection m_frameSwapConnection;
    QMetaObject::Connection m_backingClearSwapConnection;
    QTimer m_overlayHideFallback;
    QTimer m_backingClearFallback;
    quint32 m_pid = 0;
    QString m_title;
    quintptr m_child = 0;
    QSize m_videoSize;
    QSize m_fallbackVideoSize;
    QSize m_regionSize;
    int m_regionRadius = 0;
    QString m_outputTail;
    QTimer m_timer;
    QElapsedTimer m_wait;
};
