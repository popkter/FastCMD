import './terminal.css';
import { lazy, Suspense, useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { MaterialIcon } from '../../theme/MaterialIcon';
import type { TerminalGroup, TerminalTabLayout } from '../../api/types';
import { call, release, reportError, subscribe } from '../../api/tauriClient';
import { TitleActions } from '../../shell/TitleActions';
import { TerminalStream } from './terminalStream';
import { TerminalTabBar } from './TerminalTabBar';
import { TerminalGroupDialog } from './TerminalGroupDialog';
const TerminalView = lazy(() => import('./TerminalView').then(module => ({default: module.TerminalView})));

export default function TerminalPage({visible}: {visible: boolean}) {
  const stream = useMemo(() => new TerminalStream(), []);
  const [groups, setGroups] = useState<TerminalGroup[]>([]);
  const [layout, setLayout] = useState<TerminalTabLayout>('horizontal');
  const [dialog, setDialog] = useState<TerminalGroup | 'new'>();
  const ready = useRef<Promise<unknown>>(Promise.resolve());
  const creating = useRef(false);
  const tabs = groups.flatMap(g => g.tabs);
  const active = tabs.find(t => t.active) ?? tabs[0];
  useEffect(() => {
    let alive = true, revision = 0;
    const reload = async () => {
      const current = ++revision;
      const next = await call('terminal_list_tabs');
      if (alive && current === revision) setGroups(next);
    };
    const data = stream.connect();
    const changed = subscribe('terminal://tabs', () => { void reload().catch(reportError); });
    const lagged = subscribe('poptools://lagged', () => { void reload().catch(reportError); });
    ready.current = Promise.all([data, changed, lagged]).then(reload);
    ready.current.catch(reportError);
    call('get_config').then(c => { if (alive) setLayout(c.terminal.tab_layout); }).catch(reportError);
    return () => { alive = false; release(data)(); release(changed)(); release(lagged)(); };
  }, [stream]);
  const add = useCallback(async (id?: string) => {
    if (creating.current) return;
    creating.current = true;
    try {
      await ready.current;
      const latest = await call('terminal_list_tabs');
      const target = latest.find(g => g.id === id) ?? latest.find(g => g.tabs.some(t => t.active)) ?? latest[0];
      const groupId = target?.id ?? await call('terminal_create_group', {title: '工作区', color: 'blue'});
      const tabId = await call('terminal_create_tab', {groupId, spec: {title: '终端 ' + ((target?.tabs.length ?? 0) + 1), directory: '', active: false}});
      await call('terminal_activate_tab', {tabId});
    } finally { creating.current = false; }
  }, []);
  useEffect(() => {
    const shortcut = () => { void add().catch(reportError); };
    window.addEventListener('workbench-new-terminal', shortcut);
    return () => window.removeEventListener('workbench-new-terminal', shortcut);
  }, [add]);
  async function toggleLayout() {
    const config = await call('get_config');
    const next = layout === 'horizontal' ? 'vertical' : 'horizontal';
    await call('save_config', {config: {...config, terminal: {...config.terminal, tab_layout: next}}}); setLayout(next);
  }
  const tabsBar = <TerminalTabBar groups={groups} layout={layout} activeId={active?.id} edit={setDialog} add={id => add(id).catch(reportError)}/>;
  return <section className="page terminal-page" hidden={!visible}>
    <TitleActions active={visible}>{layout === 'horizontal' && tabsBar}
      <button title="新建标签" aria-label="新建标签" onClick={() => add().catch(reportError)}><MaterialIcon name="add"/></button>
      <button title="新建分组" aria-label="新建分组" onClick={() => setDialog('new')}><MaterialIcon name="create_new_folder"/></button>
      <button title="切换横/竖标签栏" aria-label="切换横/竖标签栏" onClick={() => toggleLayout().catch(reportError)}><MaterialIcon name="view_sidebar"/></button>
    </TitleActions>
    <div className={'terminal-workspace ' + layout}>
      {layout === 'vertical' && tabsBar}
      <div className="terminal-views">
        <Suspense fallback={null}>{tabs.map(t => <TerminalView key={t.id} tabId={t.id} running={t.running} visible={visible && t.id === active?.id} stream={stream}/>)}</Suspense>
        {!tabs.length && <div className="empty-panel"><MaterialIcon name="terminal" size={40}/><h2>暂无终端标签</h2><button onClick={() => add().catch(reportError)}>打开终端</button></div>}
      </div>
    </div>{dialog && <TerminalGroupDialog group={dialog === 'new' ? undefined : dialog} close={() => setDialog(undefined)}/>}
  </section>;
}
