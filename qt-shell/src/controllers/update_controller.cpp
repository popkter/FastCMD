#include "update_controller.h"
#include "../rust_bridge.h"
#include <QDateTime>
#include <QCoreApplication>
#include <QLocale>
#include <QFileInfo>
#include <QDir>
UpdateController::UpdateController(RustBridge *bridge,QObject *parent) : QObject(parent),m_bridge(bridge) {
    const auto info=bridge->invoke(QStringLiteral("get_app_info")).object();
    m_currentVersion=info.value(QStringLiteral("version")).toString();
    m_config=bridge->invoke(QStringLiteral("get_config")).object().value(QStringLiteral("update")).toObject();
    const auto pending=m_config.value(QStringLiteral("pending_update")).toObject();
    const auto filename=pending.value(QStringLiteral("file_name")).toString();
    const auto version=pending.value(QStringLiteral("version")).toString();
    const auto size=pending.value(QStringLiteral("size")).toInteger();
    const auto dataDir=info.value(QStringLiteral("data_dir")).toString();
    if (!dataDir.isEmpty() && !filename.isEmpty() && QFileInfo(filename).fileName()==filename && !version.isEmpty() && version!=m_currentVersion && size>0) {
        const QFileInfo file(QDir(dataDir).filePath(QStringLiteral("updates/")+filename));
        if (file.isFile() && file.size()==size) {
            m_downloadPath=file.absoluteFilePath();
            m_release={{QStringLiteral("version"),version},{QStringLiteral("name"),filename},{QStringLiteral("size"),size}};
            m_totalSize=m_downloadedSize=QLocale().formattedDataSize(size);
            m_progress=100; m_state=QStringLiteral("downloaded"); m_status=QStringLiteral("有待安装的更新");
        }
    }
    connect(bridge,&RustBridge::appEventReceived,this,[this](const QString &type,const QJsonValue &payload){
        if (m_closed || type!=QStringLiteral("update_state_changed")) return;
        const auto p=payload.toObject();
        const auto previous=m_state;
        const auto version=p.value(QStringLiteral("version")).toString();
        if (!version.isEmpty()) m_release.insert(QStringLiteral("version"),version);
        if (p.value(QStringLiteral("progress")).isDouble()) {
            m_progress=qBound(0,qRound(p.value(QStringLiteral("progress")).toDouble()*100.0),100);
            const auto size=m_release.value(QStringLiteral("size")).toInteger();
            if (size>0) m_downloadedSize=QLocale().formattedDataSize(size*m_progress/100);
        }
        auto state=p.value(QStringLiteral("state")).toString(m_state);
        if (state==QStringLiteral("ready")) state=QStringLiteral("downloaded");
        if (state==QStringLiteral("failed")) state=QStringLiteral("error");
        if (state==QStringLiteral("cancelled")) state=QStringLiteral("available");
        if (m_downloading && state!=QStringLiteral("downloading")) return;
        setState(state,m_status);
        if (!m_checking && previous!=m_state && m_state==QStringLiteral("available")) emit updateAvailable();
        if (previous!=m_state && m_state==QStringLiteral("downloaded") && m_background) {
            m_background=false; emit backgroundDownloadFinished();
        }
    });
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
    m_release={}; setState(QStringLiteral("idle"),QString()); return true;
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
    m_checking=true; m_release={}; m_progress=0; m_downloadPath.clear(); m_downloadedSize.clear(); m_totalSize.clear();
    setState(QStringLiteral("checking"),QStringLiteral("正在检查更新…"));
    m_bridge->invokeAsync(QStringLiteral("check_for_updates"),{{QStringLiteral("prereleases"),prereleaseUpdatesEnabled()}},this,
        [this,manual](const RustResult &r){
            if (m_closed) return;
            m_checking=false;
            if (!r.ok) { setState(QStringLiteral("error"),r.errorMessage); return; }
            const double now=static_cast<double>(QDateTime::currentSecsSinceEpoch());
            QJsonObject fields{{QStringLiteral("last_update_check_at"),now}};
            if (!manual) fields.insert(QStringLiteral("last_auto_update_check_at"),now);
            if (!saveFields(fields)) return;
            m_release=r.object();
            if (m_release.isEmpty() || (!manual && availableVersion()==m_config.value(QStringLiteral("skipped_update_version")).toString())) {
                m_release={}; setState(QStringLiteral("idle"),QStringLiteral("当前已是最新版本")); return;
            }
            const auto size=m_release.value(QStringLiteral("size")).toInteger();
            m_totalSize=size>0?QLocale().formattedDataSize(size):QString();
            setState(QStringLiteral("available"),QStringLiteral("发现新版本")); emit updateAvailable();
        });
    return true;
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
    setState(QStringLiteral("downloading"),QStringLiteral("正在下载更新…"));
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
    m_bridge->invokeAsync(QStringLiteral("update_cancel_download"),{},this,[this](const RustResult &r){
        if (!m_closed && m_downloading && r.ok && r.boolValue()) setState(QStringLiteral("downloading"),QStringLiteral("正在取消下载…"));
    });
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

