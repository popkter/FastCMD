import { useEffect, useState } from 'react';
import { ClipboardPaste, FileCode2, Plus } from 'lucide-react';
import { call, reportError } from '../../api/tauriClient';
import type { ToolDefinition, ToolSortMode } from '../../api/types';
import { useDialogs } from '../../shell/dialogs';
import { useLoad } from '../../shared/useLoad';
import { ScriptList } from './ScriptList';
import { ScriptDetailDrawer } from './ScriptDetailDrawer';
import { useExecutionStates } from './useExecutionStates';

export default function CustomScriptsPage() {
  const [kind, filter] = useState('');
  const [query, search] = useState('');
  const [mode, setMode] = useState<ToolSortMode>();
  const [id, select] = useState('');
  const {edit, confirm} = useDialogs();
  const states = useExecutionStates();
  useEffect(() => { call('get_config').then(c => setMode(m => m ?? c.custom_tools.sort_mode)).catch(reportError); }, []);
  const [tools, refresh] = useLoad<ToolDefinition[]>(JSON.stringify([query, mode]), async () =>
    (await call('list_tools', {query, mode})).filter(t => t.section === 'custom'), []);
  useEffect(() => {
    window.addEventListener('workbench-library-changed', refresh);
    return () => window.removeEventListener('workbench-library-changed', refresh);
  }, [refresh]);
  const visible = tools.filter(t => !kind || t.executor.kind === kind);
  const selected = visible.find(t => t.id === id) ?? visible[0];
  function changed(tool?: ToolDefinition) {
    if (tool) { select(tool.id); search(''); filter(''); }
    refresh();
  }
  async function importClipboard() {
    const text = await navigator.clipboard.readText();
    try { changed(await call('import_script_clipboard', {text})); }
    catch (error) {
      if (!error || typeof error !== 'object' || !('code' in error) || error.code !== 'conflict') throw error;
      if (!await confirm('Import another copy?', 'A script already uses this ID. Keep both by importing the clipboard script with a new ID.', 'Import copy')) return;
      const parsed = JSON.parse(text);
      (parsed.tool ?? parsed).id = 'custom.' + crypto.randomUUID();
      changed(await call('import_script_clipboard', {text: JSON.stringify(parsed)}));
    }
  }
  async function reorder(from: string, to: string) {
    const ids = tools.map(t => t.id);
    if (!ids.includes(from) || from === to || query) return;
    const index = ids.indexOf(to);
    ids.splice(ids.indexOf(from), 1); ids.splice(index, 0, from);
    await call('reorder_custom_tools', {ids}); setMode('custom'); refresh();
  }
  return <section className="page scripts-page">
    <header className="page-heading"><div><div className="page-path"><FileCode2 size={15}/> Workspace / Scripts</div><h1>Custom scripts</h1></div>
      <div className="actions"><button onClick={() => importClipboard().catch(reportError)}><ClipboardPaste/> Import</button>
        <button className="primary" onClick={() => edit().then(t => { if (t) changed(t); })}><Plus/> New script</button></div></header>
    <div className="scripts-grid"><ScriptList tools={visible} kind={kind} filter={filter} selected={selected?.id} query={query} search={search} mode={mode ?? 'added_time'}
      sort={mode => call('set_tool_sort_mode', {mode}).then(() => setMode(mode)).catch(reportError)}
      select={select} reorder={(a,b) => reorder(a,b).catch(reportError)}/>
      {selected ? <ScriptDetailDrawer key={selected.id + '/' + selected.revision} tool={selected} {...states[selected.id]} onChanged={changed}/>
        : <div className="empty-panel glass-surface"><FileCode2 size={36}/><h2>{query || kind ? 'No scripts found' : 'Your script library is empty'}</h2>
          <p>{query || kind ? 'Try another search or runtime.' : 'Create a script or import one from the clipboard.'}</p></div>}
    </div>
  </section>;
}
