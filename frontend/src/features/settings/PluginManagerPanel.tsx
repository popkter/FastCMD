import { useEffect, useState } from 'react';
import { call, release, subscribeAppEvents } from '../../api/tauriClient';
import { pickPath } from '../../api/desktop';
import type { AppConfigSchema, PluginKind, PluginStatus, RuntimeSourceKind } from '../../api/types';
import { useDialogs } from '../../shell/dialogs';
import { useAction } from '../../shared/useAction';
import { useLoad } from '../../shared/useLoad';
import { packages, type Target } from './packages';
import { Modal } from '../../shared/Modal';
import PythonDoctorDialog from './PythonDoctorDialog';

const names = {python:'Python', android:'Android 工具', powershell:'PowerShell'};
function Runtime({kind, config, status, refresh}: {
  kind: PluginKind; config: AppConfigSchema; status?: PluginStatus; refresh: () => void;
}) {
  const source = config[kind];
  const [provider,setProvider] = useState<RuntimeSourceKind>(source.provider);
  const [executable,setExecutable] = useState(source.custom_executable || '');
  const [scrcpy,setScrcpy] = useState(config.android.custom_scrcpy || '');
  const [target,setTarget] = useState<Target>(() => /Mac/i.test(navigator.platform) ? 'macos-arm64' : 'windows-x64');
  const pkg = packages[kind][target];
  const {confirm} = useDialogs();
  const {run, busy, message} = useAction();
  const installed = status?.record && !status.record.removed;
  function pathField(label: string, value: string, change: (s:string) => void) {
    return <label className="field">{label}<span className="row"><input value={value} onChange={e => change(e.target.value)}/>
      <button disabled={busy} aria-label={'选择' + label} onClick={() => run(async () => { const file=await pickPath(false); if (file) change(file); })}>浏览…</button></span></label>;
  }
  return <div className="fields"><p>{installed ? '已安装 · '+(status?.record?.package?.version || '内置') : '尚未安装托管插件'}</p>
    <label>安装平台<select value={target} onChange={e => setTarget(e.target.value as Target)}>
      <option value="windows-x64">Windows x64</option><option value="windows-arm64">Windows ARM64</option>
      <option value="macos-x64">macOS Intel</option><option value="macos-arm64">macOS Apple silicon</option></select></label>
    <div className="actions wrap"><button disabled={busy || !pkg} onClick={() => run(async () => {
      if (pkg) { await call('install_plugin',{kind,package:pkg}); refresh(); return '安装完成'; }
    })}>{installed ? '重新安装' : '安装'} {pkg?.version}</button>
    <button disabled={busy || !installed} onClick={() => run(async () => {
      if (await confirm('卸载 '+names[kind]+'?', '从当前工作区移除此运行环境？', '卸载')) {
        await call('uninstall_plugin',{kind}); refresh(); return '已卸载插件';
      }
    })}>卸载</button></div>{!pkg && <small>此平台暂无内置安装包，可指定已安装的可执行文件。</small>}
    <label>运行来源<select value={provider} onChange={e => setProvider(e.target.value as RuntimeSourceKind)}>
      <option value="managed">托管插件</option><option value="custom">自定义路径</option><option value="auto">系统 PATH</option></select></label>
    {provider === 'custom' && <>{pathField(kind === 'android' ? 'ADB 可执行文件' : '可执行文件路径',executable,setExecutable)}
      {kind === 'android' && pathField('scrcpy 可执行文件',scrcpy,setScrcpy)}</>}
    <button disabled={busy || (provider === 'custom' && (!executable.trim() || (kind === 'android' && !scrcpy.trim())))} onClick={() => run(async () => {
      const current = await call('get_config');
      const runtime = {...current[kind], provider, custom_executable:executable.trim() || null};
      const next = {...current, [kind]:kind === 'android' ? {...runtime,custom_scrcpy:scrcpy.trim() || null} : runtime};
      await call('save_config',{config:next}); refresh();
      const version = await call('probe_runtime',{kind:kind === 'android' ? 'adb' : kind});
      if (kind === 'android') return 'ADB '+version+' · scrcpy '+await call('probe_runtime',{kind:'scrcpy'});
      return names[kind]+' · '+version;
    })}>保存并检测</button>
    <output>{busy ? '正在处理…' : message}</output></div>;
}
export default function PluginManagerPanel() {
  const [kind, choose] = useState<PluginKind>();
  const [doctor, showDoctor] = useState(false);
  const [plugins, refresh] = useLoad('plugins', () => call('list_plugins'), []);
  const [config, refreshConfig] = useLoad('runtime-config', () => call('get_config'), null);
  useEffect(() => release(subscribeAppEvents(e => { if (e.type === 'plugin_state_changed' && !e.payload.busy) refresh(); })),[refresh]);
  return <>{config && (Object.keys(names) as PluginKind[]).map(id => {
    const record = plugins.find(p => p.kind === id)?.record;
    const managed = config[id].provider === 'managed';
    const installed = record && !record.removed;
    const detail = managed ? installed ? record.package?.version : '未安装，可安装或选择本地环境' : config[id].custom_executable || '系统 PATH';
    return <section key={id} className="runtime-row"><div className="row"><strong>{names[id]}{id === 'android' && '（ADB + scrcpy）'}</strong>
      {installed && <small className="installed">已安装</small>}</div><small>{detail}</small>
      <button onClick={() => choose(id)} aria-label={'管理 ' + names[id]}>{managed ? '应用管理' : '本地环境'}</button></section>;
  })}
    {kind && config && <Modal title={names[kind] + ' 管理'} onClose={() => choose(undefined)}>
      <Runtime key={kind} kind={kind} config={config} status={plugins.find(p => p.kind === kind)} refresh={() => { refresh(); refreshConfig(); }}/></Modal>}
    <button onClick={() => showDoctor(true)}>Python 依赖体检</button>{doctor && <PythonDoctorDialog onClose={() => showDoctor(false)}/>}</>;
}
