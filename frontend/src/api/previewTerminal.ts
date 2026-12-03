import { emitPreview } from './previewEvents';
import type { Commands } from './commands';
import type { TerminalGroup } from './types';
import { persist, stored } from './previewFixtures';

const groups = stored<TerminalGroup[]>('groups', []);
function group(id: string) {
  const found = groups.find(g => g.id === id);
  if (!found) throw new Error('Group no longer exists.');
  return found;
}
function tab(id: string) {
  const found = groups.flatMap(g => g.tabs).find(t => t.id === id);
  if (!found) throw new Error('Tab no longer exists.');
  return found;
}
function changed() {
  persist('groups', groups);
  emitPreview({type: 'terminal_tabs_changed'});
}
function data(id: string, text: string) {
  emitPreview({type: 'terminal_data', payload: {tab_id: id, data_base64_or_utf8: text}});
}
export const previewTerminal = {
  terminal_list_tabs: async () => structuredClone(groups),
  terminal_create_group: async ({title, color}) => {
    const id = crypto.randomUUID();
    groups.push({ id, title, color, collapsed: false, tabs: [] });
    changed();
    return id;
  },
  terminal_update_group: async ({groupId, title, color, collapsed}) => {
    Object.assign(group(groupId), {title, color, collapsed});
    changed();
  },
  terminal_create_tab: async ({groupId, spec}) => {
    const id = crypto.randomUUID();
    group(groupId).tabs.push({ ...spec, id, running: true, exit_code: null });
    changed();
    data(id, 'Browser preview terminal\r\n$ ');
    return id;
  },
  terminal_activate_tab: async ({tabId}) => {
    for (const g of groups) for (const t of g.tabs) t.active = t.id === tabId;
    changed();
  },
  terminal_close_tab: async ({tabId}) => {
    for (const g of groups) g.tabs = g.tabs.filter(t => t.id !== tabId);
    changed();
  },
  terminal_rename_tab: async ({tabId, title}) => { tab(tabId).title = title; changed(); },
  terminal_restart_tab: async ({tabId}) => { data(tabId, '\r\nBrowser preview terminal\r\n$ '); },
  terminal_move_tab_to_group: async ({tabId, groupId, index}) => {
    const source = tab(tabId);
    for (const g of groups) g.tabs = g.tabs.filter(t => t.id !== tabId);
    group(groupId).tabs.splice(index, 0, source);
    changed();
  },
  terminal_write_input: async ({tabId, data: input}) => data(tabId, input === '\r' ? '\r\n$ ' : input === '\x7f' ? '\b \b' : input),
  terminal_resize: async () => {},
} satisfies Partial<Commands>;
