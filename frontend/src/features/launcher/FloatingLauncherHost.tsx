import { useEffect } from 'react';
import { call, release, reportError, subscribeAppEvents } from '../../api/tauriClient';
import type { LauncherState, ToolDefinition } from '../../api/types';
import { useLoad } from '../../shared/useLoad';
export default function FloatingLauncherHost() {
  const [state, reload] = useLoad<LauncherState | null>('launcher', () => call('launcher_get_state'), null);
  const [tools] = useLoad<ToolDefinition[]>('cards', () => call('list_tools', {}), []);
  useEffect(() => release(subscribeAppEvents(e => { if (e.type === 'launcher_state_changed') reload(); })), []);
  return <main className="page launcher" data-style={state?.style}><h1 data-tauri-drag-region>Launcher</h1>
    {tools.filter(t => t.section === 'custom' && t.enabled).map(t => <button key={t.id} onClick={() => call('launcher_open_card', {toolId: t.id}).catch(reportError)}>{t.title}</button>)}
    {!tools.some(t => t.section === 'custom') && <p className="muted">No custom scripts available.</p>}</main>;
}
