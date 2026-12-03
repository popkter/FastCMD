import { useEffect, useState } from 'react';
import { call, release, subscribeAppEvents } from '../../api/tauriClient';
import { pickPath } from '../../api/desktop';
import type { AppConfigSchema, PluginKind, PluginStatus, RuntimeSourceKind } from '../../api/types';
import { useDialogs } from '../../shell/dialogs';
import { useAction } from '../../shared/useAction';
import { useLoad } from '../../shared/useLoad';
import { packages, type Target } from './packages';
import PythonDoctorDialog from './PythonDoctorDialog';

const names = {python:'Python', android:'Android', powershell:'PowerShell'};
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
      <button disabled={busy} aria-label={'Browse ' + label} onClick={() => run(async () => { const file=await pickPath(false); if (file) change(file); })}>Browse…</button></span></label>;
  }
  return <div className="fields"><h3>{names[kind]} runtime</h3><p>{installed ? 'Installed · '+(status?.record?.package?.version || 'bundled') : 'Managed plugin not installed'}</p>
    <label>Package platform<select value={target} onChange={e => setTarget(e.target.value as Target)}>
      <option value="windows-x64">Windows x64</option><option value="windows-arm64">Windows ARM64</option>
      <option value="macos-x64">macOS Intel</option><option value="macos-arm64">macOS Apple silicon</option></select></label>
    <div className="actions wrap"><button disabled={busy || !pkg} onClick={() => run(async () => {
      if (pkg) { await call('install_plugin',{kind,package:pkg}); refresh(); return 'Installation complete'; }
    })}>{installed ? 'Reinstall' : 'Install'} {pkg?.version}</button>
    <button disabled={busy || !installed} onClick={() => run(async () => {
      if (await confirm('Uninstall '+names[kind]+'?', 'Remove the managed runtime from this workspace?', 'Uninstall')) {
        await call('uninstall_plugin',{kind}); refresh(); return 'Plugin uninstalled';
      }
    })}>Uninstall</button></div>{!pkg && <small>No bundled package manifest for this platform. Select an installed executable below.</small>}
    <label>Runtime source<select value={provider} onChange={e => setProvider(e.target.value as RuntimeSourceKind)}>
      <option value="managed">Managed plugin</option><option value="custom">Custom executable</option><option value="auto">System PATH</option></select></label>
    {provider === 'custom' && <>{pathField(kind === 'android' ? 'ADB executable' : 'Executable path',executable,setExecutable)}
      {kind === 'android' && pathField('scrcpy executable',scrcpy,setScrcpy)}</>}
    <button disabled={busy || (provider === 'custom' && (!executable.trim() || (kind === 'android' && !scrcpy.trim())))} onClick={() => run(async () => {
      const current = await call('get_config');
      const runtime = {...current[kind], provider, custom_executable:executable.trim() || null};
      const next = {...current, [kind]:kind === 'android' ? {...runtime,custom_scrcpy:scrcpy.trim() || null} : runtime};
      await call('save_config',{config:next}); refresh();
      const version = await call('probe_runtime',{kind:kind === 'android' ? 'adb' : kind});
      if (kind === 'android') return 'ADB '+version+' · scrcpy '+await call('probe_runtime',{kind:'scrcpy'});
      return names[kind]+' · '+version;
    })}>Save source and probe</button>
    <output>{busy ? 'Working…' : message}</output></div>;
}
export default function PluginManagerPanel() {
  const [kind, choose] = useState<PluginKind>('python');
  const [doctor, showDoctor] = useState(false);
  const [plugins, refresh] = useLoad('plugins', () => call('list_plugins'), []);
  const [config, refreshConfig] = useLoad('runtime-config', () => call('get_config'), null);
  useEffect(() => release(subscribeAppEvents(e => { if (e.type === 'plugin_state_changed' && !e.payload.busy) refresh(); })),[refresh]);
  return <><h2>Runtime &amp; plugins</h2><div className="actions wrap">{(Object.keys(names) as PluginKind[]).map(k =>
    <button key={k} aria-pressed={kind === k} onClick={() => choose(k)}>{names[k]}</button>)}</div>
    {config && <Runtime key={kind} kind={kind} config={config} status={plugins.find(p => p.kind === kind)} refresh={() => { refresh(); refreshConfig(); }}/>}
    <button onClick={() => showDoctor(true)}>Python Doctor</button>{doctor && <PythonDoctorDialog onClose={() => showDoctor(false)}/>}</>;
}
