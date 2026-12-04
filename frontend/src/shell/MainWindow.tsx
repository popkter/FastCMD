import { lazy, Suspense, useCallback, useEffect, useState } from 'react';
import { MaterialIcon } from '../theme/MaterialIcon';
import { call, release, reportError, subscribe, subscribeAppEvents } from '../api/tauriClient';
import { Tooltip } from '../shared/Tooltip';
import { DialogProvider } from './dialogs';
import { updateLabels, useUpdateSchedule } from '../features/settings/updateSchedule';
import { NavigationRail, routes, type Route } from './NavigationRail';
import { TitleSlot } from './TitleActions';
import { TitleBar } from './TitleBar';
import { useVideoDrop } from './useVideoDrop';
import CustomScriptsPage from '../features/scripts/CustomScriptsPage';
import TerminalPage from '../features/terminal/TerminalPage';

const Presets = lazy(() => import('../features/presets/PresetFunctionsPage'));
const Settings = lazy(() => import('../features/settings/SettingsPage'));
const Launcher = lazy(() => import('../features/launcher/FloatingLauncherHost'));
const Card = lazy(() => import('../features/scripts/ToolCardWindow'));

function Workbench() {
  useUpdateSchedule();
  const [route, select] = useState<Route>('custom');
  const [visitedPresets, setVisitedPresets] = useState(false);
  useEffect(() => { if (route === 'preset') setVisitedPresets(true); }, [route]);
  const [preset, setPreset] = useState('');
  const [slot, setSlot] = useState<HTMLDivElement | null>(null);
  const [update, setUpdate] = useState('');
  const [searchFocus, focusSearch] = useState(0);
  const showPreset = useCallback((id: string) => { setPreset(id); select('preset'); }, []);
  const dragging = useVideoDrop(showPreset);
  useEffect(() => {
    const tray = subscribe('tray://preset', descriptor => showPreset(descriptor.tool_id));
    const events = subscribeAppEvents(e => {
      if (e.type === 'update_state_changed') {
        setUpdate(e.payload.version && ['available', 'downloading', 'ready'].includes(e.payload.state) ? updateLabels[e.payload.state] : '');
      }
    });
    call('get_config').then(c => { if (c.update.pending_update) setUpdate('更新已准备好'); }).catch(reportError);
    const key = (e: KeyboardEvent) => {
      if (e.defaultPrevented || document.querySelector('dialog[open]')) return;
      if (e.altKey && /^[1-4]$/.test(e.key)) { e.preventDefault(); e.stopPropagation(); select(routes[Number(e.key) - 1]); }
      if (!e.ctrlKey || e.altKey || e.shiftKey) return;
      if (e.key.toLowerCase() === 'f') { e.preventDefault(); e.stopPropagation(); select('custom'); focusSearch(n => n + 1); }
      if (e.key.toLowerCase() === 't') { e.preventDefault(); e.stopPropagation(); select('terminal'); window.dispatchEvent(new Event('workbench-new-terminal')); }
    };
    window.addEventListener('keydown', key, true);
    return () => { window.removeEventListener('keydown', key, true); release(tray)(); release(events)(); };
  }, [showPreset]);
  useEffect(() => { if (searchFocus) document.getElementById('script-search')?.focus(); }, [searchFocus]);
  return <TitleSlot.Provider value={slot}><TitleBar setSlot={setSlot}/><div className="workbench"><NavigationRail route={route} select={select} update={update}/>
    <main className="workspace"><TerminalPage visible={route === 'terminal'}/>
      <div hidden={route !== 'custom'}><CustomScriptsPage active={route === 'custom'}/></div>
      {(visitedPresets || route === 'preset') && <Presets selected={preset} select={setPreset} visible={route === 'preset'}/>}
      {route === 'settings' && <Settings/>}
    </main></div>{dragging && <div className="drop-overlay"><MaterialIcon name="video_file" size={48}/><h2>松开以预览视频</h2></div>}</TitleSlot.Provider>;
}

export function MainWindow() {
  const params = new URLSearchParams(location.search);
  const [error, setError] = useState('');
  useEffect(() => {
    const handle = (e: Event) => setError((e as CustomEvent<string>).detail);
    window.addEventListener('workbench-error', handle);
    return () => window.removeEventListener('workbench-error', handle);
  }, []);
  return <DialogProvider><Suspense fallback={<p className="loading">正在加载工作区…</p>}>
    {params.get('mode') === 'card' ? <Card toolId={params.get('toolId') || ''}/> : params.get('mode') === 'launcher' ? <Launcher/> : <Workbench/>}
  </Suspense>{error && <div role="alert" className="error-toast">
    <MaterialIcon name="error" size={18}/>
    <span>{error}</span>
    <Tooltip content="关闭提示">
      <button className="icon" aria-label="关闭提示" onClick={() => setError('')}><MaterialIcon name="close" size={16}/></button>
    </Tooltip>
  </div>}</DialogProvider>;
}
