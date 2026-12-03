import { lazy, Suspense, useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { Columns2, FolderPlus, Plus, SquareTerminal } from 'lucide-react';
import type { TerminalGroup, TerminalTabLayout } from '../../api/types';
import { call, release, reportError, subscribe } from '../../api/tauriClient';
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
      const groupId = target?.id ?? await call('terminal_create_group', {title: 'Workspace', color: 'blue'});
      const tabId = await call('terminal_create_tab', {groupId, spec: {title: 'Terminal ' + ((target?.tabs.length ?? 0) + 1), directory: '', active: false}});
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
  return <section className="page terminal-page" hidden={!visible}>
    <header className="page-heading"><h1>Terminal</h1><div className="actions">
      <button className="icon" aria-label="Switch tab layout" onClick={() => toggleLayout().catch(reportError)}><Columns2/></button>
      <button onClick={() => setDialog('new')}><FolderPlus/> New group</button><button className="primary" onClick={() => add().catch(reportError)}><Plus/> New tab</button>
    </div></header>
    <div className={'terminal-workspace ' + layout}>
      {groups.length > 0 && <TerminalTabBar groups={groups} layout={layout} activeId={active?.id} edit={setDialog} add={id => add(id).catch(reportError)}/>}
      <div className="terminal-views">
        <Suspense fallback={null}>{tabs.map(t => <TerminalView key={t.id} tabId={t.id} running={t.running} visible={visible && t.id === active?.id} stream={stream}/>)}</Suspense>
        {!tabs.length && <div className="empty-panel"><SquareTerminal size={40}/><h2>No open terminals</h2><button onClick={() => add().catch(reportError)}>Open a terminal</button></div>}
      </div>
    </div>{dialog && <TerminalGroupDialog group={dialog === 'new' ? undefined : dialog} close={() => setDialog(undefined)}/>}
  </section>;
}
