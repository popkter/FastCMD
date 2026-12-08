#pragma once

#include <QAbstractNativeEventFilter>
#include <QObject>

class UiMotionPreferences final : public QObject, public QAbstractNativeEventFilter {
    Q_OBJECT
    Q_PROPERTY(bool reducedMotion READ reducedMotion NOTIFY reducedMotionChanged)

public:
    UiMotionPreferences();
    bool reducedMotion() const { return reducedMotion_; }
    bool nativeEventFilter(const QByteArray &eventType, void *message, qintptr *result) override;

signals:
    void reducedMotionChanged();

private:
    void refresh();
    bool reducedMotion_ = false;
};
