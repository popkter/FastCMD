import { ChevronDown, ChevronRight, Pencil, Plus } from 'lucide-react';
import type { TerminalGroup } from '../../api/types';
import { call, reportError } from '../../api/tauriClient';

export const groupColors: Record<string, string> = {slate: '#64748b', blue: '#3b82f6', red: '#e45656', amber: '#b7791f', green: '#29935c', pink: '#cc568e', purple: '#9966ce', teal: '#208a89'};
export function TerminalGroupPill({group, edit, add}: {group: TerminalGroup; edit: () => void; add: () => void}) {
  return <div className="group-pill row" onDragOver={e => { if (e.dataTransfer.types.includes('application/x-pt-terminal')) e.preventDefault(); }}
    onDrop={e => {
      const tabId = e.dataTransfer.getData('application/x-pt-terminal');
      if (tabId) { e.preventDefault(); call('terminal_move_tab_to_group', {tabId, groupId: group.id, index: group.tabs.length}).catch(reportError); }
    }}>
    <button aria-expanded={!group.collapsed} onClick={() => call('terminal_update_group', {
      groupId: group.id, title: group.title, color: group.color, collapsed: !group.collapsed,
    }).catch(reportError)}><i className="dot" style={{background: groupColors[group.color]}}/>{group.title || 'Group'} {group.collapsed ? <ChevronRight/> : <ChevronDown/>}</button>
    <button className="icon" aria-label={'Edit group ' + group.title} onClick={edit}><Pencil/></button>
    <button className="icon" aria-label={'Add tab to ' + group.title} onClick={add}><Plus/></button>
  </div>;
}
