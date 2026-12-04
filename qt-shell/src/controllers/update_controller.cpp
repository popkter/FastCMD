#include "update_controller.h"
#include "../rust_bridge.h"
#include <QDateTime>
#include <QLocale>
UpdateController::UpdateController(RustBridge *bridge,QObject *parent) : QObject(parent),m_bridge(bridge) {
    m_currentVersion=bridge->invoke(QStringLiteral("get_app_info")).object().value(QStringLiteral("version")).toString();
    m_config=bridge->invoke(QStringLiteral("get_config")).object().value(QStringLiteral("update")).toObject();
    connect(bridge,&RustBridge::appEventReceived,this,[this](const QString &type,const QJsonValue &payload){
        if (m_closed || type!=QStringLiteral("update_state_changed")) return;
        const auto p=payload.toObject();
        const auto previous=m_state;
        const auto version=p.value(QStringLiteral("version")).toString();
        if (!version.isEmpty()) m_release.insert(QStringLiteral("version"),version);
        m_progress=qBound(0,p.value(QStringLiteral("progress")).toInt(),100);
        setState(p.value(QStringLiteral("state")).toString(m_state),p.value(QStringLiteral("message")).toString(m_status));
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
    return !m_closed && !m_checking && m_state!=QStringLiteral("checking") && m_state!=QStringLiteral("downloading") && m_state!=QStringLiteral("installing");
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
    m_checking=true; m_release={}; m_progress=0;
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
bool UpdateController::unsupported(const QString &message) { setState(QStringLiteral("error"),message); return false; }
bool UpdateController::downloadUpdate() { return unsupported(QStringLiteral("当前 RPC 尚未提供更新下载接口")); }
bool UpdateController::downloadInBackground() {
    if (m_state!=QStringLiteral("downloading")) return false;
    m_background=true; return true;
}
bool UpdateController::cancelDownload() {
    m_status=QStringLiteral("当前 RPC 不支持取消下载"); emit stateChanged(); return false;
}
void UpdateController::skipVersion() {
    if (availableVersion().isEmpty()) return;
    if (saveFields({{QStringLiteral("skipped_update_version"),availableVersion()}})) {
        m_release={}; setState(QStringLiteral("idle"),QStringLiteral("已跳过此版本"));
    }
}
bool UpdateController::installAndRestart() { return unsupported(QStringLiteral("当前 RPC 尚未提供更新安装接口")); }
bool UpdateController::installLater() {
    if (m_state!=QStringLiteral("downloaded")) return false;
    setState(QStringLiteral("idle"),QStringLiteral("稍后安装")); return true;
}
bool UpdateController::retryUpdate() { return startCheck(true); }
void UpdateController::shutdown() { m_closed=true; }

