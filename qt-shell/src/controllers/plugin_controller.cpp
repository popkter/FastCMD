#include "plugin_controller.h"
#include "../rust_bridge.h"
#include <QFileDialog>
#include <QVersionNumber>
#include <QRegularExpression>
#include <QTimer>
namespace {
QString displayName(const QString &kind) {
    if (kind==QStringLiteral("python")) return QStringLiteral("Python");
    if (kind==QStringLiteral("powershell")) return QStringLiteral("PowerShell");
    if (kind==QStringLiteral("ffmpeg")) return QStringLiteral("FFmpeg 视频插件");
    return QStringLiteral("Android (ADB / scrcpy)");
}
}
PluginController::PluginController(RustBridge *bridge,QObject *parent) : QObject(parent),m_bridge(bridge) {
    connect(bridge,&RustBridge::appEventReceived,this,[this](const QString &type,const QJsonValue &payload){
        if (m_closed || type!=QStringLiteral("plugin_state_changed")) return;
        const auto p=payload.toObject(); const auto id=p.value(QStringLiteral("plugin")).toString();
        const auto status=p.value(QStringLiteral("status")).toString();
        const bool eventBusy=p.value(QStringLiteral("busy")).toBool();
        if (eventBusy) m_eventBusy.insert(id); else m_eventBusy.remove(id);
        if (id==QStringLiteral("python") && m_pythonInstalling) emit pythonDependencyInstallStatus(status);
        auto message=status;
        int progress=0;
        if (status==QStringLiteral("discovering")) { message=QStringLiteral("正在查找发行包…"); progress=1; }
        else if (status==QStringLiteral("downloading")) message=QStringLiteral("正在下载…");
        else if (status.startsWith(QStringLiteral("downloading:"))) {
            message=QStringLiteral("正在下载…"); progress=status.section(QLatin1Char(':'),1).toInt();
        }
        else if (status==QStringLiteral("extracting")) { message=QStringLiteral("正在解压…"); progress=70; }
        else if (status==QStringLiteral("complete")) { message=QStringLiteral("操作完成"); progress=100; }
        updateRow(id,message,progress,
                  m_busy.contains(id) || eventBusy);
        if (!m_busy.contains(id) && !eventBusy)
            QTimer::singleShot(0,this,[this] { if (!m_closed) refresh(); });
    });
    refresh();
}
void PluginController::refresh() {
    QHash<QString,QVariantMap> busyRows;
    for (const auto &entry:m_plugins) {
        const auto row=entry.toMap();
        const auto id=row.value(QStringLiteral("id")).toString();
        if (m_busy.contains(id) || m_eventBusy.contains(id)) busyRows.insert(id,row);
    }
    const auto result=m_bridge->invoke(QStringLiteral("list_plugins"));
    if (!result.ok) return;
    const auto config=m_bridge->invoke(QStringLiteral("get_config")).object();
    QVariantList rows;
    m_records.clear();
    for (const auto &v:result.array()) {
        const auto item=v.toObject(); const auto id=item.value(QStringLiteral("kind")).toString();
        const auto record=item.value(QStringLiteral("record")).toObject();
        const auto source=config.value(id).toObject();
        const auto package=record.value(QStringLiteral("package")).toObject();
        const auto latest=m_latest.value(id, item.value(QStringLiteral("latest_package")).toObject());
        const auto version=package.value(QStringLiteral("version")).toString();
        const auto latestVersion=latest.value(QStringLiteral("version")).toString();
        const bool installed=item.value(QStringLiteral("available")).toBool();
        const auto provider=source.value(QStringLiteral("provider")).toString(QStringLiteral("managed"));
        const bool busy=m_busy.contains(id) || m_eventBusy.contains(id);
        const auto previous=busy?busyRows.value(id):QVariantMap{};
        m_records.insert(id,item);
        rows.append(QVariantMap{{QStringLiteral("id"),id},{QStringLiteral("name"),displayName(id)},
            {QStringLiteral("version"),provider==QStringLiteral("custom")?source.value(QStringLiteral("custom_version")).toString():version},
            {QStringLiteral("installed"),installed},{QStringLiteral("available"),installed},
            {QStringLiteral("recorded"),!record.isEmpty() && !record.value(QStringLiteral("removed")).toBool()},
            {QStringLiteral("managed"),provider==QStringLiteral("managed")},{QStringLiteral("provider"),provider},
            {QStringLiteral("supportsCustom"),id!=QStringLiteral("ffmpeg")},
            {QStringLiteral("customExecutable"),source.value(QStringLiteral("custom_executable")).toString()},
            {QStringLiteral("customScrcpy"),source.value(QStringLiteral("custom_scrcpy")).toString()},
            {QStringLiteral("path"),item.value(QStringLiteral("resolved_path")).toString()},
            {QStringLiteral("status"),previous.value(QStringLiteral("status"),installed?QStringLiteral("已安装"):QStringLiteral("未安装"))},
            {QStringLiteral("latest"),latestVersion},{QStringLiteral("canUpdate"),provider==QStringLiteral("managed") && !latestVersion.isEmpty() && (version.isEmpty() || QVersionNumber::compare(QVersionNumber::fromString(latestVersion),QVersionNumber::fromString(version))>0)},
            {QStringLiteral("busy"),busy},{QStringLiteral("progress"),previous.value(QStringLiteral("progress"),0)}});
    }
    m_plugins=rows; emit changed();
}
void PluginController::updateRow(const QString &id,const QString &status,int progress,bool busy) {
    for (auto &entry:m_plugins) {
        auto row=entry.toMap(); if (row.value(QStringLiteral("id")).toString()!=id) continue;
        row[QStringLiteral("status")]=status; row[QStringLiteral("progress")]=qBound(0,progress,100);
        row[QStringLiteral("busy")]=busy; entry=row; emit changed(); break;
    }
}
void PluginController::finish(const QString &id,bool ok,const QString &message) {
    m_busy.remove(id); if (m_closed) return;
    refresh(); updateRow(id,message,0,false); emit completed(id,ok,message);
}
bool PluginController::operate(const QString &plugin,const QString &action) {
    if (m_closed || mutating() || !m_records.contains(plugin)) return false;
    QString method; QJsonObject args{{QStringLiteral("kind"),plugin}};
    if (action==QStringLiteral("uninstall")) method=QStringLiteral("uninstall_plugin");
    else if (action==QStringLiteral("check")) {
        method=QStringLiteral("plugin_latest_package");
    } else if (action==QStringLiteral("stop-server") && plugin==QStringLiteral("android")) {
        method=QStringLiteral("android_stop_services"); args={};
    } else if (action==QStringLiteral("install") || action==QStringLiteral("update") || action==QStringLiteral("repair")) {
        const auto item=m_records.value(plugin);
        auto package=m_latest.value(plugin);
        if (action==QStringLiteral("repair"))
            package=item.value(QStringLiteral("record")).toObject().value(QStringLiteral("package")).toObject();
        method=QStringLiteral("install_plugin"); if (!package.isEmpty()) args.insert(QStringLiteral("package"),package);
    } else { finish(plugin,false,QStringLiteral("未知插件操作")); return false; }
    m_busy.insert(plugin); updateRow(plugin,QStringLiteral("正在处理…"),0,true);
    m_bridge->invokeAsync(method,args,this,[this,plugin,action](const RustResult &r){
        if (m_closed) return;
        if (r.ok && action==QStringLiteral("check")) m_latest.insert(plugin,r.object());
        finish(plugin,r.ok,r.ok?(r.value.isString()?r.stringValue():QStringLiteral("操作完成")):r.errorMessage);
    });
    return true;
}
QString PluginController::browseExecutable(const QString &current) const {
    return QFileDialog::getOpenFileName(nullptr,QStringLiteral("选择可执行文件"),current,QStringLiteral("Executable (*.exe);;All files (*)"));
}
bool PluginController::configureRuntime(const QString &plugin,const QString &provider,const QString &exe,const QString &scrcpy) {
    if (m_closed || mutating() || !m_records.contains(plugin) || plugin==QStringLiteral("ffmpeg") ||
        (provider!=QStringLiteral("managed") && provider!=QStringLiteral("custom"))) return false;
    if (provider==QStringLiteral("custom") && exe.trimmed().isEmpty()) {
        finish(plugin,false,QStringLiteral("请选择可执行文件")); return false;
    }
    // Configuration uses the canonical Rust schema; probing arbitrary candidate paths
    // before saving is not part of the frozen contract.
    const auto result=m_bridge->invoke(QStringLiteral("get_config"));
    if (!result.ok) { finish(plugin,false,result.errorMessage); return false; }
    auto config=result.object(); auto runtime=config.value(plugin).toObject();
    runtime.insert(QStringLiteral("provider"),provider);
    runtime.insert(QStringLiteral("custom_executable"),exe.isEmpty()?QJsonValue(QJsonValue::Null):QJsonValue(exe));
    if (plugin==QStringLiteral("android"))
        runtime.insert(QStringLiteral("custom_scrcpy"),scrcpy.isEmpty()?QJsonValue(QJsonValue::Null):QJsonValue(scrcpy));
    const auto oldConfig=config; config.insert(plugin,runtime);
    m_busy.insert(plugin); updateRow(plugin,QStringLiteral("正在检测…"),0,true);
    m_bridge->invokeAsync(QStringLiteral("save_config"),{{QStringLiteral("config"),config}},this,
        [this,plugin,provider,oldConfig](const RustResult &saved){
            if (!saved.ok) { finish(plugin,false,saved.errorMessage); return; }
            if (provider==QStringLiteral("managed")) { finish(plugin,true,QStringLiteral("设置已保存")); return; }
            const auto kind=plugin==QStringLiteral("android")?QStringLiteral("adb"):plugin;
            m_bridge->invokeAsync(QStringLiteral("probe_runtime"),{{QStringLiteral("kind"),kind}},this,
                [this,plugin,oldConfig](const RustResult &probe){
                    if (!probe.ok) {
                        // Restore only this runtime section, avoiding unrelated config changes.
                        const auto current=m_bridge->invoke(QStringLiteral("get_config"));
                        if (current.ok) {
                            auto rollback=current.object(); rollback.insert(plugin,oldConfig.value(plugin));
                            m_bridge->invoke(QStringLiteral("save_config"),{{QStringLiteral("config"),rollback}});
                        }
                    }
                    finish(plugin,probe.ok,probe.ok?QStringLiteral("设置已保存"):probe.errorMessage);
                });
        });
    return true;
}
void PluginController::cancel(const QString &plugin) {
    if (m_closed || (!m_busy.contains(plugin) && !m_eventBusy.contains(plugin))) return;
    m_bridge->invokeAsync(QStringLiteral("plugin_cancel_install"),{{QStringLiteral("kind"),plugin}},this,
        [this,plugin](const RustResult &r){
            if (m_closed || (!m_busy.contains(plugin) && !m_eventBusy.contains(plugin))) return;
            if (r.ok && r.boolValue()) updateRow(plugin,QStringLiteral("正在取消…"),0,true);
            else if (plugin==QStringLiteral("python") && r.ok)
                m_bridge->invokeAsync(QStringLiteral("python_cancel_install"),{},this,[this,plugin](const RustResult &cancelled){
                    if (!m_closed && cancelled.ok && cancelled.boolValue())
                        updateRow(plugin,QStringLiteral("正在取消…"),0,true);
                });
        });
}
void PluginController::shutdown() {
    if (m_closed) return;
    m_bridge->invoke(QStringLiteral("python_cancel_install"));
    for (const auto &kind:(m_busy | m_eventBusy))
        m_bridge->invoke(QStringLiteral("plugin_cancel_install"),{{QStringLiteral("kind"),kind}});
    m_closed=true;
}



bool PluginController::pythonDoctorCheck(const QString &path,const QString &source) {
    if (m_closed || (path.isEmpty() && source.isEmpty())) return false;
    QJsonObject args;
    if (!path.isEmpty()) args.insert(QStringLiteral("path"),path);
    if (!source.isEmpty()) args.insert(QStringLiteral("source"),source);
    m_bridge->invokeAsync(QStringLiteral("python_doctor_check"),args,this,[this](const RustResult &r){
        if (m_closed) return;
        if (r.ok) emit pythonDoctorChecked(r.object().toVariantMap());
        else emit pythonDoctorChecked(QVariantMap{{QStringLiteral("error"),r.errorMessage}});
    });
    return true;
}
bool PluginController::installPythonDependencies(const QString &packages) {
    if (m_closed || mutating() || m_pythonInstalling) return false;
    QJsonArray list;
    for (const auto &name:packages.split(QRegularExpression(QStringLiteral("[,\\s]+")),Qt::SkipEmptyParts)) list.append(name);
    if (list.isEmpty()) return false;
    m_pythonInstalling=true; m_busy.insert(QStringLiteral("python"));
    m_bridge->invokeAsync(QStringLiteral("python_install_dependencies"),{{QStringLiteral("packages"),list}},this,[this](const RustResult &r){
        m_pythonInstalling=false; m_busy.remove(QStringLiteral("python"));
        if (m_closed) return;
        refresh();
        emit pythonDependencyInstallFinished(r.ok,r.ok?QStringLiteral("依赖已安装"):r.errorMessage);
    });
    return true;
}
void PluginController::cancelPythonDependencyInstall() {
    if (m_closed || !m_pythonInstalling) return;
    m_bridge->invokeAsync(QStringLiteral("python_cancel_install"),{},this,[this](const RustResult &r){
        if (!m_closed && m_pythonInstalling && r.ok && r.boolValue()) emit pythonDependencyInstallStatus(QStringLiteral("正在取消…"));
    });
}
