#pragma once

#include <QElapsedTimer>
#include <QObject>
#include <QPointer>
#include <QRect>
#include <QString>
#include <QTimer>

class QWindow;

class ScrcpyWindowHost final : public QObject {
    Q_OBJECT
public:
    explicit ScrcpyWindowHost(QObject *parent = nullptr);
    void setHostWindow(QWindow *window);
    void setSession(quint32 pid, const QString &title);
    void setGeometry(const QRect &rect, bool visible);
    void observeOutput(const QString &text);

signals:
    void embeddingFailed(quint32 pid, const QString &title, const QString &message);

private:
    void synchronize();
    void discoverWindow();
    void fail(const QString &message);

    QPointer<QWindow> m_window;
    QRect m_rect;
    bool m_visible = false;
    quint32 m_pid = 0;
    QString m_title;
    quintptr m_child = 0;
    QSize m_videoSize;
    QString m_outputTail;
    QTimer m_timer;
    QElapsedTimer m_wait;
};
