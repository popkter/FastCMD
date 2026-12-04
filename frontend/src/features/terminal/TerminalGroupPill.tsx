import { MaterialIcon } from '../../theme/MaterialIcon';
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
    }).catch(reportError)}><i className="dot" style={{background: groupColors[group.color]}}/>{group.title || '分组'} {group.collapsed ? <MaterialIcon name="chevron_right"/> : <MaterialIcon name="expand_more"/>}</button>
    <button className="icon" aria-label={'编辑分组 ' + group.title} onClick={edit}><MaterialIcon name="edit"/></button>
    <button className="icon" aria-label={'在组内新建终端 ' + group.title} onClick={add}><MaterialIcon name="add"/></button>
  </div>;
}
