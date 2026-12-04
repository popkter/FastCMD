#include "plugin_controller.h"
#include "../rust_bridge.h"
#include <QFileDialog>
namespace {
QString displayName(const QString &kind) {
    if (kind==QStringLiteral("python")) return QStringLiteral("Python");
    if (kind==QStringLiteral("powershell")) return QStringLiteral("PowerShell");
    return QStringLiteral("Android (ADB / scrcpy)");
}
}
PluginController::PluginController(RustBridge *bridge,QObject *parent) : QObject(parent),m_bridge(bridge) {
    connect(bridge,&RustBridge::appEventReceived,this,[this](const QString &type,const QJsonValue &payload){
        if (m_closed || type!=QStringLiteral("plugin_state_changed")) return;
        const auto p=payload.toObject(); const auto id=p.value(QStringLiteral("kind")).toString(p.value(QStringLiteral("plugin")).toString());
        const auto status=p.value(QStringLiteral("status")).toString();
        updateRow(id,p.value(QStringLiteral("message")).toString(status),p.value(QStringLiteral("progress")).toInt(),
                  m_busy.contains(id) || p.value(QStringLiteral("busy")).toBool() || status==QStringLiteral("installing") || status==QStringLiteral("downloading"));
    });
    refresh();
}
void PluginController::refresh() {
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
        const auto latest=item.value(QStringLiteral("latest_package")).toObject();
        const auto version=package.value(QStringLiteral("version")).toString();
        const auto latestVersion=latest.value(QStringLiteral("version")).toString();
        const bool installed=item.value(QStringLiteral("available")).toBool();
        const auto provider=source.value(QStringLiteral("provider")).toString(QStringLiteral("managed"));
        m_records.insert(id,item);
        rows.append(QVariantMap{{QStringLiteral("id"),id},{QStringLiteral("name"),displayName(id)},
            {QStringLiteral("version"),provider==QStringLiteral("custom")?source.value(QStringLiteral("custom_version")).toString():version},
            {QStringLiteral("installed"),installed},{QStringLiteral("available"),installed},
            {QStringLiteral("recorded"),!record.isEmpty() && !record.value(QStringLiteral("removed")).toBool()},
            {QStringLiteral("managed"),provider==QStringLiteral("managed")},{QStringLiteral("provider"),provider},
            {QStringLiteral("customExecutable"),source.value(QStringLiteral("custom_executable")).toString()},
            {QStringLiteral("customScrcpy"),source.value(QStringLiteral("custom_scrcpy")).toString()},
            {QStringLiteral("path"),item.value(QStringLiteral("resolved_path")).toString()},
            {QStringLiteral("status"),installed?QStringLiteral("已安装"):QStringLiteral("未安装")},
            {QStringLiteral("latest"),latestVersion},{QStringLiteral("canUpdate"),!latestVersion.isEmpty() && latestVersion!=version},
            {QStringLiteral("busy"),m_busy.contains(id)},{QStringLiteral("progress"),0}});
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
        method=QStringLiteral("probe_runtime");
        args.insert(QStringLiteral("kind"),plugin==QStringLiteral("android")?QStringLiteral("adb"):plugin);
    } else if (action==QStringLiteral("install") || action==QStringLiteral("update") || action==QStringLiteral("repair")) {
        const auto item=m_records.value(plugin);
        auto package=item.value(QStringLiteral("latest_package")).toObject();
        if (action==QStringLiteral("repair") || (action==QStringLiteral("install") && package.isEmpty()))
            package=item.value(QStringLiteral("record")).toObject().value(QStringLiteral("package")).toObject();
        if (package.isEmpty()) {
            finish(plugin,false,QStringLiteral("当前 RPC 尚未提供可用的插件发行包元数据")); return false;
        }
        method=QStringLiteral("install_plugin"); args.insert(QStringLiteral("package"),package);
    } else { finish(plugin,false,QStringLiteral("当前 RPC 不支持此操作")); return false; }
    m_busy.insert(plugin); updateRow(plugin,QStringLiteral("正在处理…"),0,true);
    m_bridge->invokeAsync(method,args,this,[this,plugin](const RustResult &r){
        finish(plugin,r.ok,r.ok?(r.value.isString()?r.stringValue():QStringLiteral("操作完成")):r.errorMessage);
    });
    return true;
}
QString PluginController::browseExecutable(const QString &current) const {
    return QFileDialog::getOpenFileName(nullptr,QStringLiteral("选择可执行文件"),current,QStringLiteral("Executable (*.exe);;All files (*)"));
}
bool PluginController::configureRuntime(const QString &plugin,const QString &provider,const QString &exe,const QString &scrcpy) {
    if (m_closed || mutating() || !m_records.contains(plugin) ||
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
    if (m_busy.contains(plugin)) updateRow(plugin,QStringLiteral("当前 RPC 不支持取消；请等待操作完成"),0,true);
}
void PluginController::shutdown() { m_closed=true; }


