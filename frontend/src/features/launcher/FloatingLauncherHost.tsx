import { lazy, Suspense, useEffect, useState } from 'react';
import { Pin, Undo2 } from 'lucide-react';
import { call, release, reportError, subscribe } from '../../api/tauriClient';
import type { ToolSortMode } from '../../api/types';
import { useLoad } from '../../shared/useLoad';
import './launcher.css';

const views = {
  default: lazy(() => import('./EdgeDrawerView')),
  decade: lazy(() => import('./DecadePackView')),
  zio: lazy(() => import('./ZioDockView')),
};
export default function FloatingLauncherHost() {
  const [state, refresh] = useLoad('launcher', () => call('launcher_get_state'), null);
  const [query, search] = useState('');
  const [sort, setSort] = useState<ToolSortMode>('name');
  const [scripts, reloadScripts] = useLoad(JSON.stringify([query,sort,state?.expanded]), () => call('list_tools',{query,mode:sort}), []);
  const [recalling, setRecalling] = useState(false);
  useEffect(() => {
    const stateEvents = release(subscribe('launcher://state', refresh));
    const lagged = release(subscribe('poptools://lagged', refresh));
    window.addEventListener('focus', reloadScripts);
    return () => { stateEvents(); lagged(); window.removeEventListener('focus', reloadScripts); };
  }, [refresh,reloadScripts]);
  if (!state || !state.visible) return null;
  const View = views[state.style];
  async function recall(ids: string[]) {
    setRecalling(true);
    try {
      for (const toolId of ids) await call('launcher_return_card',{toolId}).catch(reportError);
    } finally { setRecalling(false); refresh(); }
  }
  const controls = <div className="launcher-controls"><input type="search" aria-label="Search scripts" placeholder="Search scripts" value={query} onChange={e => search(e.target.value)}/>
    <select aria-label="Sort scripts" value={sort} onChange={e => setSort(e.target.value as ToolSortMode)}>
      <option value="name">Name</option><option value="usage">Usage</option><option value="added_time">Added</option><option value="custom">Custom order</option></select>
    <button aria-label="Pin launcher" aria-pressed={state.pinned} onClick={() => call('launcher_set_pinned',{pinned:!state.pinned}).catch(reportError)}><Pin/></button>
    <button disabled={recalling || !state.open_cards.length} onClick={() => recall(state.open_cards)}><Undo2/>Recall all ({state.open_cards.length})</button></div>;
  return <main className="launcher-host" data-style={state.style}><Suspense fallback={<p role="status">Loading launcher…</p>}>
    <View state={state} tools={scripts.filter(t => t.enabled && t.section === 'custom')} controls={controls}
      toggle={() => call('launcher_set_expanded',{expanded:!state.expanded}).catch(reportError)}
      open={toolId => call('open_tool_card_window',{toolId}).catch(reportError)}/>
  </Suspense></main>;
}
