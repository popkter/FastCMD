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
    ~ScrcpyWindowHost() override;
    void setHostWindow(QWindow *window);
    void setSession(quint32 pid, const QString &title);
    void setGeometry(const QRect &rect, bool visible, bool inputBlocked = false);
    void observeOutput(const QString &text);
    bool isEmbedded() const { return m_embedded; }

signals:
    void embedded(quint32 pid, const QString &title);
    void embeddingFailed(quint32 pid, const QString &title, const QString &message);

private:
    void synchronize();
    void restoreChildInput();
    void discoverWindow();
    void fail(const QString &message);

    QPointer<QWindow> m_window;
    QRect m_rect;
    bool m_visible = false;
    bool m_inputBlocked = false;
    bool m_disabledByHost = false;
    bool m_embedded = false;
    quint32 m_pid = 0;
    QString m_title;
    quintptr m_child = 0;
    QSize m_videoSize;
    QString m_outputTail;
    QTimer m_timer;
    QElapsedTimer m_wait;
};
