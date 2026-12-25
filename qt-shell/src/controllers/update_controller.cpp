#include "update_controller.h"
#include "../rust_bridge.h"
#include <QDateTime>
#include <QCoreApplication>
#include <QLocale>
namespace {
QString editionLabel(const QString &edition) {
    if (edition==QStringLiteral("bundled")) return QStringLiteral("集成插件版");
    if (edition==QStringLiteral("clean")) return QStringLiteral("纯净安装版");
    if (edition==QStringLiteral("portable")) return QStringLiteral("免安装便携版");
    return QStringLiteral("开发构建");
}
}
UpdateController::UpdateController(RustBridge *bridge,QObject *parent) : QObject(parent),m_bridge(bridge) {
    const auto info=bridge->invoke(QStringLiteral("get_app_info")).object();
    m_currentVersion=info.value(QStringLiteral("version")).toString();
    m_currentEdition=info.value(QStringLiteral("edition")).toString(QStringLiteral("development")).toLower();
    m_config=bridge->invoke(QStringLiteral("get_config")).object().value(QStringLiteral("update")).toObject();
    const auto pending=bridge->invoke(QStringLiteral("update_get_pending"));
    if (pending.ok) restorePendingUpdate(pending.object());
    connect(bridge,&RustBridge::appEventReceived,this,[this](const QString &type,const QJsonValue &payload){
        // The check reply contains the complete release. Check events can arrive
        // before it and must not overwrite the pending download or its metadata.
        if (m_closed || m_checking || type!=QStringLiteral("update_state_changed")) return;
        const auto p=payload.toObject();
        auto state=p.value(QStringLiteral("state")).toString(m_state);
        // Check notifications may also be queued after the RPC callback. Only
        // that callback can publish a discovered release with complete metadata.
        if (state==QStringLiteral("checking") || state==QStringLiteral("available")) return;
        // Download completion and failure are owned by their RPC reply too. A
        // delayed progress event must not revive a completed or cancelled task.
        if (!m_downloading && (state==QStringLiteral("downloading") || state==QStringLiteral("ready")
            || state==QStringLiteral("cancelled") || state==QStringLiteral("error"))) return;
        if ((m_state==QStringLiteral("downloaded") || m_state==QStringLiteral("available")
            || m_installing) && (state==QStringLiteral("current") || state==QStringLiteral("failed"))) return;
        if (state==QStringLiteral("ready")) state=QStringLiteral("downloaded");
        if (state==QStringLiteral("current")) state=QStringLiteral("idle");
        if (state==QStringLiteral("failed")) state=QStringLiteral("error");
        if (state==QStringLiteral("cancelled")) state=QStringLiteral("available");
        if (m_downloading && state!=QStringLiteral("downloading")) return;
        const auto previous=m_state;
        const auto version=p.value(QStringLiteral("version")).toString();
        if (!version.isEmpty()) m_release.insert(QStringLiteral("version"),version);
        if (p.value(QStringLiteral("progress")).isDouble()) {
            m_progress=qBound(0,qRound(p.value(QStringLiteral("progress")).toDouble()*100.0),100);
            const auto size=m_release.value(QStringLiteral("size")).toInteger();
            if (size>0) m_downloadedSize=QLocale().formattedDataSize(size*m_progress/100);
        }
        setState(state,m_status);
        if (previous!=m_state && m_state==QStringLiteral("available")) emit updateAvailable();
        if (previous!=m_state && m_state==QStringLiteral("downloaded") && m_background) {
            m_background=false; emit backgroundDownloadFinished();
        }
    });
}
QString UpdateController::currentEditionLabel() const { return editionLabel(m_currentEdition); }
QString UpdateController::releaseEditionLabel() const {
    return editionLabel(m_release.value(QStringLiteral("edition")).toString(m_currentEdition));
}
QString UpdateController::releaseName() const {
    const auto name=m_release.value(QStringLiteral("release_name")).toString().trimmed();
    if (!name.isEmpty()) return name;
    return availableVersion().isEmpty()?releaseAssetName():QStringLiteral("FastCmd v")+availableVersion();
}
QString UpdateController::releasePageUrl() const {
    const auto url=m_release.value(QStringLiteral("release_page_url")).toString().trimmed();
    return url.isEmpty()?QStringLiteral("https://github.com/popkter/FastCMD/releases"):url;
}
void UpdateController::clearDownloadInfo() {
    m_progress=0; m_downloadPath.clear(); m_downloadedSize.clear(); m_totalSize.clear();
}
bool UpdateController::restorePendingUpdate(const QJsonObject &pending) {
    const auto version=pending.value(QStringLiteral("version")).toString();
    const auto path=pending.value(QStringLiteral("path")).toString();
    if (version.isEmpty() || path.isEmpty()) return false;
    // Only Rust supplies this record after SemVer, size and SHA-256 validation.
    // Retain release notes and links discovered during the current session.
    if (availableVersion()!=version) m_release={};
    for (const auto &key : {QStringLiteral("version"),QStringLiteral("name"),QStringLiteral("size"),QStringLiteral("sha256")})
        m_release.insert(key,pending.value(key));
    m_downloadPath=path;
    const auto size=pending.value(QStringLiteral("size")).toInteger();
    m_totalSize=m_downloadedSize=size>0?QLocale().formattedDataSize(size):QString();
    m_progress=100;
    setState(QStringLiteral("downloaded"),QStringLiteral("新版本已下载完成，可立即重启更新"));
    return true;
}
void UpdateController::setState(const QString &state,const QString &status) {
    m_state=state; m_status=status; emit stateChanged();
}
bool UpdateController::canChangeUpdateChannel() const {
    return !m_closed && !m_downloading && !m_installing && !m_checking && m_state!=QStringLiteral("checking") && m_state!=QStringLiteral("downloading") && m_state!=QStringLiteral("installing");
}
bool UpdateController::saveFields(const QJsonObject &fields) {
    const auto latest=m_bridge->invoke(QStringLiteral("get_config"));
    if (!latest.ok) { setState(QStringLiteral("error"),latest.errorMessage); return false; }
    auto config=latest.object(); auto update=config.value(QStringLiteral("update")).toObject();
    for (auto it=fields.constBegin();it!=fields.constEnd();++it) update.insert(it.key(),it.value());
    config.insert(QStringLiteral("update"),update);
    const auto r=m_bridge->invoke(QStringLiteral("save_config"),{{QStringLiteral("config"),config}});
    if (!r.ok) { setState(QStringLiteral("error"),r.errorMessage); return false; }
    m_config=update; emit stateChanged(); return true;
}
void UpdateController::setUpdateCheckFrequency(const QString &value) {
    if (value==QStringLiteral("daily") || value==QStringLiteral("weekly") || value==QStringLiteral("startup") || value==QStringLiteral("never"))
        saveFields({{QStringLiteral("update_check_frequency"),value}});
}
bool UpdateController::setPrereleaseUpdatesEnabled(bool enabled) {
    if (!canChangeUpdateChannel()) return false;
    if (!saveFields({{QStringLiteral("prerelease_updates_enabled"),enabled}})) return false;
    const auto pending=m_bridge->invoke(QStringLiteral("update_get_pending"));
    if (pending.ok && restorePendingUpdate(pending.object())) return true;
    m_release={}; clearDownloadInfo(); setState(QStringLiteral("idle"),QString()); return true;
}
bool UpdateController::checkForUpdates() { return startCheck(true); }
bool UpdateController::checkForUpdatesAutomatically() {
    const auto frequency=updateCheckFrequency();
    if (frequency==QStringLiteral("never")) return false;
    const auto last=QDateTime::fromSecsSinceEpoch(static_cast<qint64>(m_config.value(QStringLiteral("last_auto_update_check_at")).toDouble()));
    const auto now=QDateTime::currentDateTime();
    if (frequency==QStringLiteral("daily") && last.date()==now.date()) return false;
    if (frequency==QStringLiteral("weekly") && last.date().addDays(1-last.date().dayOfWeek())==now.date().addDays(1-now.date().dayOfWeek())) return false;
    return startCheck(false);
}
bool UpdateController::startCheck(bool manual) {
    if (!canChangeUpdateChannel()) return false;
    m_checking=true;
    setState(QStringLiteral("checking"),QStringLiteral("正在检查更新…"));
    m_bridge->invokeAsync(QStringLiteral("check_for_updates"),{{QStringLiteral("prereleases"),prereleaseUpdatesEnabled()}},this,
        [this,manual](const RustResult &r){ finishCheck(r,manual); });
    return true;
}
void UpdateController::finishCheck(const RustResult &r,bool manual) {
    if (m_closed) return;
    const auto pendingResult=m_bridge->invoke(QStringLiteral("update_get_pending"));
    const auto pending=pendingResult.ok?pendingResult.object():QJsonObject();
    m_checking=false;
    if (!r.ok) {
        if (restorePendingUpdate(pending)) {
            m_status=QStringLiteral("检查更新失败：")+r.errorMessage+QStringLiteral("；已下载的更新仍可安装");
            emit stateChanged();
            if (manual) emit updateAvailable();
        } else {
            clearDownloadInfo(); setState(QStringLiteral("error"),r.errorMessage);
        }
        return;
    }
    const double now=static_cast<double>(QDateTime::currentSecsSinceEpoch());
    QJsonObject fields{{QStringLiteral("last_update_check_at"),now}};
    if (!manual) fields.insert(QStringLiteral("last_auto_update_check_at"),now);
    if (!saveFields(fields)) {
        if (restorePendingUpdate(pending) && manual) emit updateAvailable();
        return;
    }
    const auto release=r.object();
    const auto version=release.value(QStringLiteral("version")).toString();
    if (!release.isEmpty() && version==pending.value(QStringLiteral("version")).toString()) {
        m_release=release;
        if (restorePendingUpdate(pending)) { emit updateAvailable(); return; }
    }
    if (release.isEmpty() || (!manual && version==m_config.value(QStringLiteral("skipped_update_version")).toString())) {
        if (restorePendingUpdate(pending)) {
            if (manual) emit updateAvailable();
        } else {
            m_release={}; clearDownloadInfo(); setState(QStringLiteral("idle"),QStringLiteral("当前已是最新版本"));
        }
        return;
    }
    m_release=release; clearDownloadInfo();
    const auto size=m_release.value(QStringLiteral("size")).toInteger();
    m_totalSize=size>0?QLocale().formattedDataSize(size):QString();
    setState(QStringLiteral("available"),QStringLiteral("发现新版本")); emit updateAvailable();
}
bool UpdateController::downloadUpdate() {
    if (m_closed || m_downloading || m_release.isEmpty() || m_state!=QStringLiteral("available")) return false;
    return downloadUpdate(m_release);
}
bool UpdateController::downloadUpdate(const QJsonObject &release) {
    if (!canChangeUpdateChannel() || release.isEmpty()) return false;
    m_release=release;
    const auto size=m_release.value(QStringLiteral("size")).toInteger();
    m_totalSize=size>0?QLocale().formattedDataSize(size):QString();
    m_downloading=true; m_progress=0; m_downloadPath.clear(); m_downloadedSize.clear();
    m_bridge->invokeAsync(QStringLiteral("update_download"),{{QStringLiteral("release"),m_release}},this,[this](const RustResult &r){
        m_downloading=false; if (m_closed) return;
        if (!r.ok) {
            m_background=false;
            setState(r.errorMessage.contains(QStringLiteral("取消"))?QStringLiteral("available"):QStringLiteral("error"),r.errorMessage);
            return;
        }
        m_downloadPath=r.stringValue(); m_progress=100; m_downloadedSize=m_totalSize;
        setState(QStringLiteral("downloaded"),QStringLiteral("更新已准备好"));
        if (m_background) { m_background=false; emit backgroundDownloadFinished(); }
    },[this]{
        // A direct stateChanged listener can cancel before the download starts.
        setState(QStringLiteral("downloading"),QStringLiteral("正在下载更新…"));
    });
    return true;
}
bool UpdateController::downloadInBackground() {
    if (m_state==QStringLiteral("available") && !downloadUpdate()) return false;
    if (!m_downloading) return false;
    m_background=true; return true;
}
bool UpdateController::cancelDownload() {
    if (m_closed || !m_downloading) return false;
    // Only signals the local token. An async acknowledgement could outlive
    // this request and overwrite the status of a retry.
    const auto result=m_bridge->invoke(QStringLiteral("update_cancel_download"));
    if (!result.ok || !result.boolValue()) return false;
    if (m_status!=QStringLiteral("正在取消下载…"))
        setState(QStringLiteral("downloading"),QStringLiteral("正在取消下载…"));
    return true;
}
void UpdateController::skipVersion() {
    if (availableVersion().isEmpty()) return;
    if (saveFields({{QStringLiteral("skipped_update_version"),availableVersion()}})) {
        m_release={}; setState(QStringLiteral("idle"),QStringLiteral("已跳过此版本"));
    }
}
bool UpdateController::installAndRestart() {
    if (m_closed || m_installing || m_downloading || m_state!=QStringLiteral("downloaded")) return false;
    m_installing=true;
    setState(QStringLiteral("installing"),QStringLiteral("正在安装更新…"));
    m_bridge->invokeAsync(QStringLiteral("update_install_and_restart"),{},this,[this](const RustResult &r){
        m_installing=false; if (m_closed) return;
        if (r.ok && r.boolValue()) QCoreApplication::quit();
        else setState(QStringLiteral("error"),r.ok?QStringLiteral("没有可安装的更新"):r.errorMessage);
    });
    return true;
}
bool UpdateController::installLater() {
    if (m_state!=QStringLiteral("downloaded")) return false;
    m_status=QStringLiteral("更新已准备好，稍后安装"); emit stateChanged(); return true;
}
bool UpdateController::retryUpdate() {
    if (!m_downloadPath.isEmpty()) { setState(QStringLiteral("downloaded"),QStringLiteral("更新已准备好")); return installAndRestart(); }
    if (!m_release.isEmpty() && m_release.contains(QStringLiteral("url"))) { setState(QStringLiteral("available"),QStringLiteral("准备重试下载")); return downloadUpdate(); }
    return startCheck(true);
}
void UpdateController::shutdown() {
    if (!m_closed && m_downloading) m_bridge->invoke(QStringLiteral("update_cancel_download"));
    m_closed=true;
}

