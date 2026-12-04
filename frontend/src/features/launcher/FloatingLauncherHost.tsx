import { lazy, Suspense, useEffect, useState } from 'react';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { call, release, reportError, subscribe } from '../../api/tauriClient';
import type { ToolSortMode } from '../../api/types';
import { Tooltip } from '../../shared/Tooltip';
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
  const [scripts, reloadScripts] = useLoad(JSON.stringify([query, sort, state?.expanded]), () => call('list_tools', {query, mode: sort}), []);
  const [recalling, setRecalling] = useState(false);
  useEffect(() => {
    const stateEvents = release(subscribe('launcher://state', refresh));
    const lagged = release(subscribe('poptools://lagged', refresh));
    window.addEventListener('focus', reloadScripts);
    return () => { stateEvents(); lagged(); window.removeEventListener('focus', reloadScripts); };
  }, [refresh, reloadScripts]);
  if (!state || !state.visible) return null;
  const View = views[state.style];
  async function recall(ids: string[]) {
    setRecalling(true);
    try {
      for (const toolId of ids) await call('launcher_return_card', {toolId}).catch(reportError);
    } finally { setRecalling(false); refresh(); }
  }
  const controls = <div className="launcher-controls">
    <input type="search" aria-label="搜索脚本" placeholder="搜索脚本…" value={query} onChange={e => search(e.target.value)}/>
    <Tooltip content="切换脚本排序方式" placement="top">
      <label className="launcher-sort">排序<select aria-label="排序" value={sort} onChange={e => setSort(e.target.value as ToolSortMode)}>
        <option value="name">名称</option><option value="usage">使用次数</option><option value="added_time">添加时间</option><option value="custom">自定义排序</option></select></label>
    </Tooltip>
    <Tooltip content={state.pinned ? '取消置顶' : '置顶'} placement="top">
      <button aria-label={state.style === 'zio' ? '置顶腰带' : '置顶'} aria-pressed={state.pinned}
        onClick={() => call('launcher_set_pinned', {pinned: !state.pinned}).catch(reportError)}>
        <MaterialIcon name="push_pin" size={16}/>{state.style !== 'zio' && '置顶'}
      </button>
    </Tooltip>
    <Tooltip content={state.open_cards.length ? '回收已打开的脚本卡片' : '暂无已打开的卡片'} placement="top">
      <button disabled={recalling || !state.open_cards.length} onClick={() => recall(state.open_cards)}>
        <MaterialIcon name="layers_clear" size={16}/>{state.style === 'zio' ? '回收' : '回收全部'}（{state.open_cards.length}）
      </button>
    </Tooltip>
  </div>;
  return <main className="launcher-host" data-style={state.style}><Suspense fallback={<p role="status">正在加载悬浮窗…</p>}>
    <View state={state} tools={scripts.filter(t => t.enabled && t.section === 'custom')} controls={controls}
      toggle={() => call('launcher_set_expanded', {expanded: !state.expanded}).catch(reportError)}
      open={toolId => call('open_tool_card_window', {toolId}).catch(reportError)}/>
  </Suspense></main>;
}
