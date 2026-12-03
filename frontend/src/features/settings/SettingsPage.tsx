import { useEffect, useRef, useState } from 'react';
import { Archive, BookOpen, Download, Info, Palette, Puzzle, Upload } from 'lucide-react';
import { call, release, subscribe } from '../../api/tauriClient';
import { pickPath } from '../../api/desktop';
import type { LauncherStyle, ThemeMode } from '../../api/types';
import { useTheme } from '../../theme/ThemeProvider';
import { useAction } from '../../shared/useAction';
import { useLoad } from '../../shared/useLoad';
import { useDialogs } from '../../shell/dialogs';
import PluginManagerPanel from './PluginManagerPanel';
import UpdatePanel from './UpdatePanel';
import UserGuideDialog from './UserGuideDialog';
import './settings.css';

function Appearance() {
  const theme = useTheme();
  const previous = useRef('material3');
  const [launcher, refresh] = useLoad('launcher-settings', () => call('launcher_get_state'), null);
  const {busy,run,message} = useAction();
  useEffect(() => release(subscribe('launcher://state',refresh)),[refresh]);
  function change(style: string, mode: ThemeMode) {
    if (theme.theme_style !== 'glass') previous.current = theme.theme_style;
    run(() => theme.change({theme_mode:mode,theme_style:style}));
  }
  return <><h2>Appearance</h2><div className="fields">
    <label>Theme<select disabled={busy} value={theme.theme_style} onChange={e => change(e.target.value,theme.theme_mode)}>
      {theme.themes.map(t => <option key={t.id} value={t.id}>{t.name}</option>)}</select></label>
    <label>Color mode<select disabled={busy} value={theme.theme_mode} onChange={e => change(theme.theme_style,e.target.value as ThemeMode)}>
      <option value="system">System</option><option value="light">Light</option><option value="dark">Dark</option></select></label>
    <label className="inline"><input type="checkbox" disabled={busy} checked={theme.theme_style === 'glass'}
      onChange={e => change(e.target.checked ? 'glass' : previous.current,theme.theme_mode)}/>LiquidGlass</label>
    {launcher && <><label>Floating launcher style<select disabled={busy} value={launcher.style} onChange={e => {
      const style = e.target.value as LauncherStyle;
      run(async () => { await call('launcher_set_style',{style}); refresh(); });
    }}><option value="default">Edge drawer</option><option value="decade">Decade pack</option><option value="zio">Zio dock</option></select></label>
    <label className="inline"><input type="checkbox" checked={launcher.visible} disabled={busy} onChange={e => {
      const visible = e.target.checked; run(async () => { await call('launcher_set_visible',{visible}); refresh(); });
    }}/>Show floating launcher</label></>}
    <output>{message}</output></div></>;
}
function WorkspaceData() {
  const {busy,run,message} = useAction();
  const {confirm} = useDialogs();
  return <><h2>Workspace data</h2><p>Back up scripts and tool definitions to a folder.</p><div className="actions wrap">
    <button disabled={busy} onClick={() => run(async () => {
      const target = await pickPath(true);
      if (target) { await call('export_workspace_backup',{target}); return 'Exported to '+target; }
    })}><Upload/>Export backup</button>
    <button disabled={busy} onClick={() => run(async () => {
      const source = await pickPath(true);
      if (!source || !await confirm('Merge workspace backup?', 'Merge tools and scripts from '+source+' into this workspace. Matching files will be replaced.', 'Merge backup')) return;
      const backup = await call('import_workspace_backup',{source});
      window.dispatchEvent(new Event('workbench-library-changed'));
      return 'Merged backup. Previous workspace saved to '+backup;
    })}><Download/>Merge import</button></div><output>{message}</output></>;
}
function About() {
  const [info] = useLoad('app-info',() => call('get_app_info'),null);
  const [guide, setGuide] = useState(false);
  return <><h2>About</h2>{info && <><strong>{info.product_name} · {info.version}</strong>
    <p>Workspace folder</p><code>{info.data_dir}</code></>}
    <button onClick={() => setGuide(true)}><BookOpen/>Open user guide</button>
    {guide && <UserGuideDialog onClose={() => setGuide(false)}/>}</>;
}
const sections = [
  {title:'Appearance',icon:Palette,Panel:Appearance}, {title:'Workspace data',icon:Archive,Panel:WorkspaceData},
  {title:'Runtime & plugins',icon:Puzzle,Panel:PluginManagerPanel}, {title:'Updates',icon:Download,Panel:UpdatePanel},
  {title:'About',icon:Info,Panel:About},
];
export default function SettingsPage() {
  const [selected, select] = useState(0);
  const Panel = sections[selected].Panel;
  return <section className="page"><header className="page-heading"><h1>Settings</h1></header>
    <div className="settings-grid"><nav aria-label="Settings sections" className="glass-surface settings-nav">{sections.map(({title,icon:Icon},i) =>
      <button key={title} aria-current={i === selected ? 'page' : undefined} onClick={() => select(i)}><Icon/>{title}</button>)}</nav>
    <section className="glass-surface settings-body"><Panel/></section></div></section>;
}
