#pragma once
#include <QObject>
#include <QJsonObject>
class RustBridge;
struct RustResult;
class UpdateController : public QObject {
    Q_OBJECT
    Q_PROPERTY(QString currentVersion READ currentVersion CONSTANT)
    Q_PROPERTY(QString currentEdition READ currentEdition CONSTANT)
    Q_PROPERTY(QString currentEditionLabel READ currentEditionLabel CONSTANT)
    Q_PROPERTY(QString updateCheckFrequency READ updateCheckFrequency NOTIFY stateChanged)
    Q_PROPERTY(QString state READ state NOTIFY stateChanged)
    Q_PROPERTY(QString status READ status NOTIFY stateChanged)
    Q_PROPERTY(QString availableVersion READ availableVersion NOTIFY stateChanged)
    Q_PROPERTY(QString releaseName READ releaseName NOTIFY stateChanged)
    Q_PROPERTY(QString releaseAssetName READ releaseAssetName NOTIFY stateChanged)
    Q_PROPERTY(QString releaseEditionLabel READ releaseEditionLabel NOTIFY stateChanged)
    Q_PROPERTY(QString releaseNotes READ releaseNotes NOTIFY stateChanged)
    Q_PROPERTY(QString releasePageUrl READ releasePageUrl NOTIFY stateChanged)
    Q_PROPERTY(QString downloadPath READ downloadPath NOTIFY stateChanged)
    Q_PROPERTY(int downloadProgress READ downloadProgress NOTIFY stateChanged)
    Q_PROPERTY(QString downloadedSize READ downloadedSize NOTIFY stateChanged)
    Q_PROPERTY(QString totalSize READ totalSize NOTIFY stateChanged)
    Q_PROPERTY(bool prereleaseUpdatesEnabled READ prereleaseUpdatesEnabled NOTIFY stateChanged)
    Q_PROPERTY(bool canChangeUpdateChannel READ canChangeUpdateChannel NOTIFY stateChanged)
public:
    explicit UpdateController(RustBridge *bridge, QObject *parent = nullptr);
    QString currentVersion() const { return m_currentVersion; }
    QString currentEdition() const { return m_currentEdition; }
    QString currentEditionLabel() const;
    QString updateCheckFrequency() const { return m_config.value(QStringLiteral("update_check_frequency")).toString(QStringLiteral("weekly")); }
    QString state() const { return m_state; }
    QString status() const { return m_status; }
    QString availableVersion() const { return m_release.value(QStringLiteral("version")).toString(); }
    QString releaseName() const;
    QString releaseAssetName() const { return m_release.value(QStringLiteral("name")).toString(); }
    QString releaseEditionLabel() const;
    QString releaseNotes() const { return m_release.value(QStringLiteral("notes")).toString(); }
    QString releasePageUrl() const;
    QString downloadPath() const { return m_downloadPath; }
    int downloadProgress() const { return m_progress; }
    QString downloadedSize() const { return m_downloadedSize; }
    QString totalSize() const { return m_totalSize; }
    bool prereleaseUpdatesEnabled() const { return m_config.value(QStringLiteral("prerelease_updates_enabled")).toBool(); }
    bool canChangeUpdateChannel() const;
    Q_INVOKABLE void setUpdateCheckFrequency(const QString &value);
    Q_INVOKABLE bool checkForUpdates();
    Q_INVOKABLE bool checkForUpdatesAutomatically();
    Q_INVOKABLE bool setPrereleaseUpdatesEnabled(bool enabled);
    Q_INVOKABLE bool downloadUpdate();
    // C++ callers may supply an already-discovered release (including local
    // offline releases). The QML entry point still uses the checked release.
    bool downloadUpdate(const QJsonObject &release);
    Q_INVOKABLE bool downloadInBackground();
    Q_INVOKABLE bool startBackgroundDownload() { return downloadInBackground(); }
    Q_INVOKABLE bool cancelDownload();
    Q_INVOKABLE void skipVersion();
    Q_INVOKABLE bool installAndRestart();
    Q_INVOKABLE bool installLater();
    Q_INVOKABLE bool retryUpdate();
    Q_INVOKABLE void shutdown();
signals:
    void stateChanged();
    void updateAvailable();
    void backgroundDownloadFinished();
private:
    friend struct UpdateControllerTestAccess;
    bool saveFields(const QJsonObject &fields);
    bool startCheck(bool manual);
    void finishCheck(const RustResult &result, bool manual);
    bool restorePendingUpdate(const QJsonObject &pending);
    void clearDownloadInfo();
    void setState(const QString &state, const QString &status);

    RustBridge *m_bridge;
    QJsonObject m_config,m_release;
    QString m_currentVersion,m_currentEdition,m_state=QStringLiteral("idle"),m_status,m_downloadedSize,m_totalSize,m_downloadPath;
    int m_progress=0;
    bool m_closed=false,m_checking=false,m_background=false,m_downloading=false,m_installing=false;
};


