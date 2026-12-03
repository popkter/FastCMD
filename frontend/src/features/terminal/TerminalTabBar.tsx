import type { TerminalGroup, TerminalTabLayout } from '../../api/types';
import { TerminalGroupPill } from './TerminalGroupPill';
import { TerminalTabItem } from './TerminalTabItem';

export function TerminalTabBar({groups, activeId, layout, edit, add}: {
  groups: TerminalGroup[]; activeId?: string; layout: TerminalTabLayout; edit: (group: TerminalGroup) => void; add: (id: string) => void;
}) {
  return <nav className={'terminal-tabs ' + layout} aria-label="Terminal groups">
    {groups.map(g => <div className="terminal-group" key={g.id}>
      <TerminalGroupPill group={g} edit={() => edit(g)} add={() => add(g.id)}/>
      {!g.collapsed && g.tabs.map(t => <TerminalTabItem key={t.id} tab={t} active={activeId === t.id}/>)}
    </div>)}
  </nav>;
}
