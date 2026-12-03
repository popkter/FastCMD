import { useState } from 'react';
import { Pencil, RotateCw, Terminal, X } from 'lucide-react';
import { call, reportError } from '../../api/tauriClient';
import type { TerminalTab } from '../../api/types';

export function TerminalTabItem({tab, active}: {tab: TerminalTab; active: boolean}) {
  const [rename, setRename] = useState(false);
  const args = {tabId: tab.id};
  return <div className={'terminal-tab row ' + (active ? 'selected' : '')} draggable={!rename}
    onDragStart={e => e.dataTransfer.setData('application/x-pt-terminal', tab.id)}>
    {rename ? <form onSubmit={e => {
      e.preventDefault(); const title = new FormData(e.currentTarget).get('title') as string;
      call('terminal_rename_tab', {...args, title}).then(() => setRename(false)).catch(reportError);
    }}><input autoFocus name="title" aria-label="Tab title" maxLength={60} required defaultValue={tab.title}
      onKeyDown={e => { if (e.key === 'Escape') setRename(false); }}/></form>
      : <button aria-pressed={active} onClick={() => call('terminal_activate_tab', args).catch(reportError)}><Terminal/>{tab.title || 'Terminal'}</button>}
    <button className="icon" aria-label={'Rename ' + tab.title} onClick={() => setRename(!rename)}><Pencil/></button>
    <button className="icon" aria-label={'Restart ' + tab.title} onClick={() => call('terminal_restart_tab', args).then(() => {
      window.dispatchEvent(new CustomEvent('workbench-terminal-restarted', {detail: tab.id}));
    }).catch(reportError)}><RotateCw/></button>
    <button className="icon" aria-label={'Close ' + tab.title} onClick={() => call('terminal_close_tab', args).catch(reportError)}><X/></button>
  </div>;
}
