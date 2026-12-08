#pragma once

#include <QAbstractNativeEventFilter>
#include <QObject>

class UiMotionPreferences final : public QObject, public QAbstractNativeEventFilter {
    Q_OBJECT
    Q_PROPERTY(bool reducedMotion READ reducedMotion NOTIFY reducedMotionChanged)
    Q_PROPERTY(bool reducedTransparency READ reducedTransparency NOTIFY reducedTransparencyChanged)

public:
    UiMotionPreferences();
    bool reducedMotion() const { return reducedMotion_; }
    bool reducedTransparency() const { return reducedTransparency_; }
    bool nativeEventFilter(const QByteArray &eventType, void *message, qintptr *result) override;

signals:
    void reducedMotionChanged();
    void reducedTransparencyChanged();

private:
    void refresh();
    bool reducedMotion_ = false;
    bool reducedTransparency_ = false;
};
