import { useEffect, useState } from 'react';
import { flushSync } from 'react-dom';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { TitleActions } from '../../shell/TitleActions';
import './scripts.css';
import { call, reportError } from '../../api/tauriClient';
import type { ToolDefinition, ToolSortMode } from '../../api/types';
import { useDialogs } from '../../shell/dialogs';
import { useLoad } from '../../shared/useLoad';
import { ScriptList } from './ScriptList';
import { ScriptDetailDrawer } from './ScriptDetailDrawer';
import { useExecutionStates } from './useExecutionStates';

export default function CustomScriptsPage({active}: {active: boolean}) {
  const [kind, filter] = useState('');
  const [query, search] = useState('');
  const [mode, setMode] = useState<ToolSortMode>();
  const [id, select] = useState('');
  const {edit, importConflict} = useDialogs();
  const states = useExecutionStates();
  useEffect(() => { call('get_config').then(c => setMode(m => m ?? c.custom_tools.sort_mode)).catch(reportError); }, []);
  const [tools, refresh] = useLoad<ToolDefinition[]>(JSON.stringify([query, mode]), async () =>
    (await call('list_tools', {query, mode})).filter(t => t.section === 'custom'), []);
  useEffect(() => {
    window.addEventListener('workbench-library-changed', refresh);
    return () => window.removeEventListener('workbench-library-changed', refresh);
  }, [refresh]);
  const [adbIds] = useLoad<string[]>(JSON.stringify([kind, tools.map(t => [t.id,t.revision])]), async () => {
    if (kind !== 'adb') return [];
    const matches = await Promise.all(tools.map(async t => (await call('analyze_tool_adb',{toolId:t.id})).uses_adb ? t.id : ''));
    return matches.filter(Boolean);
  }, []);
  const visible = tools.filter(t => !kind || (kind === 'adb' ? t.executor.kind === 'batch' || adbIds.includes(t.id) : t.executor.kind === kind));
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
      const parsed = JSON.parse(text);
      const incoming = parsed.tool ?? parsed;
      const existing = await call('get_tool',{toolId:incoming.id});
      const choice = await importConflict(incoming.title,existing.title);
      if (choice === 'cancel') return;
      if (choice === 'replace') {
        changed(await call('update_custom_tool',{tool:{...incoming, id:existing.id, revision:existing.revision, origin:'custom', editable:true, enabled:true}}));
        return;
      }
      incoming.id = 'custom.' + crypto.randomUUID();
      changed(await call('import_script_clipboard', {text: JSON.stringify(parsed)}));
    }
  }
  async function reorder(from: string, to: string) {
    const ids = tools.map(t => t.id);
    if (!ids.includes(from) || !ids.includes(to) || from === to || query) return;
    const index = ids.indexOf(to);
    ids.splice(ids.indexOf(from), 1); ids.splice(index, 0, from);
    await call('reorder_custom_tools', {ids}); setMode('custom'); refresh();
  }
  function quickRun(toolId: string) {
    if (states[toolId]?.running) return;
    flushSync(() => select(toolId));
    document.querySelector<HTMLFormElement>('.scripts-page .parameter-form')?.requestSubmit();
  }
  const libraryActions = <><button onClick={() => importClipboard().catch(reportError)}><MaterialIcon name="file_download" size={20}/>导入</button>
    <button onClick={() => edit().then(t => { if (t) changed(t); })}><MaterialIcon name="add" size={20}/>新建脚本</button></>;
  return <section className="page scripts-page">
    {!selected && <TitleActions active={active}>{libraryActions}<i className="title-divider"/>
      {[['分享','file_upload'],['编辑脚本','edit'],['删除脚本','delete_outline'],['运行脚本','play_arrow']].map(([label,icon]) =>
        <button key={label} disabled><MaterialIcon name={icon}/>{label}</button>)}
    </TitleActions>}
    <div className="scripts-grid"><ScriptList tools={visible} kind={kind} filter={filter} selected={selected?.id} query={query} search={search} mode={mode ?? 'added_time'}
      sort={mode => call('set_tool_sort_mode', {mode}).then(() => setMode(mode)).catch(reportError)}
      select={select} quickRun={quickRun} openCard={toolId => call('open_tool_card_window',{toolId}).catch(reportError)} reorder={(a,b) => reorder(a,b).catch(reportError)}/>
      {selected ? <ScriptDetailDrawer key={selected.id + '/' + selected.revision} tool={selected} active={active} libraryActions={libraryActions} {...states[selected.id]} onChanged={changed}/>
        : <div className="empty-panel glass-surface"><MaterialIcon name="code" size={36}/><h2>{query || kind ? '没有匹配的脚本' : '暂无自定义脚本'}</h2>
          <p>{query || kind ? '试试其他名称、说明或标签。' : '新建脚本或从剪贴板导入脚本。'}</p></div>}
    </div>
  </section>;
}
