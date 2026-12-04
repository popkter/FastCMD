#pragma once

#include <QHash>
#include <QObject>
#include <QPointer>
#include <QWindow>

class WindowChromeController;

class SystemBackdropController : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool supported READ supported CONSTANT)
    Q_PROPERTY(bool cardFramesSupported READ cardFramesSupported CONSTANT)
public:
    explicit SystemBackdropController(QObject *parent = nullptr);
    ~SystemBackdropController() override;
    static void prepareSystemBackdrops();
    bool supported() const { return m_supported; }
    bool cardFramesSupported() const;
    Q_INVOKABLE QString configure(QObject *window, bool enabled, bool dark);
    Q_INVOKABLE void prepareCardWindow(QObject *window);
    Q_INVOKABLE void release(QObject *window);
    Q_INVOKABLE void shutdown();

protected:
    bool eventFilter(QObject *watched, QEvent *event) override;

private slots:
    void scheduleReapply();
    void reapply();

private:
    QString apply(QWindow *window, bool enabled, bool dark) const;
    void observe(QWindow *window);
    QHash<QWindow *, bool> m_targets;
    QHash<QWindow *, WindowChromeController *> m_cards;
    QHash<QWindow *, QPointer<QWindow>> m_observed;
    bool m_supported = false;
    bool m_pending = false;
    bool m_stopped = false;
};
