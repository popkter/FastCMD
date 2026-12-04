import { useCallback, useState } from 'react';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { call, reportError } from '../../api/tauriClient';
import { TerminalTabMenu } from './TerminalTabMenu';
import type { TerminalTab } from '../../api/types';

export function TerminalTabItem({tab, active}: {tab: TerminalTab; active: boolean}) {
  const [rename, setRename] = useState(false);
  const [menu,setMenu] = useState<{x:number; y:number}>();
  const dismiss = useCallback(() => setMenu(undefined),[]);
  const args = {tabId: tab.id};
  const closeTab = () => call('terminal_close_tab',args).catch(reportError);
  const restart = () => call('terminal_restart_tab',args).then(() => {
    window.dispatchEvent(new CustomEvent('workbench-terminal-restarted',{detail:tab.id}));
  }).catch(reportError);
  return <div className={'terminal-tab row ' + (active ? 'selected' : '')} draggable={!rename} onContextMenu={e => {
      e.preventDefault(); setMenu({x:e.clientX,y:e.clientY});
    }}
    onDragStart={e => e.dataTransfer.setData('application/x-pt-terminal', tab.id)}>
    {rename ? <form onSubmit={e => {
      e.preventDefault(); const title = new FormData(e.currentTarget).get('title') as string;
      call('terminal_rename_tab', {...args, title}).then(() => setRename(false)).catch(reportError);
    }}><input autoFocus name="title" aria-label="标签名称" maxLength={60} required defaultValue={tab.title}
      onKeyDown={e => { if (e.key === 'Escape') setRename(false); }}/></form>
      : <button aria-pressed={active} onClick={() => call('terminal_activate_tab', args).catch(reportError)}><MaterialIcon name="terminal"/>{tab.title || '终端'}</button>}
    <button className="icon tab-more" title="标签操作" aria-label={'标签操作 ' + tab.title} aria-haspopup="menu"
      onClick={e => { const r=e.currentTarget.getBoundingClientRect(); setMenu({x:r.left,y:r.bottom}); }}><MaterialIcon name="more_horiz" size={16}/></button>
    <button className="icon" title="关闭" aria-label={'关闭 ' + tab.title} onClick={closeTab}><MaterialIcon name="close" size={16}/></button>
    {menu && <TerminalTabMenu {...menu} close={dismiss} rename={() => setRename(true)} restart={restart} closeTab={closeTab}/>}
  </div>;
}
