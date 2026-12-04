import { useState } from 'react';
import { Modal } from '../../shared/Modal';
import { call, describeError } from '../../api/tauriClient';
import type { TerminalGroup } from '../../api/types';
import { groupColors } from './TerminalGroupPill';

export function TerminalGroupDialog({group, close}: {group?: TerminalGroup; close: () => void}) {
  const [title, setTitle] = useState(group?.title || '');
  const [color, setColor] = useState(group?.color || 'slate');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  return <Modal title={group ? '编辑分组' : '新建分组'} onClose={close}><form className="fields" onSubmit={async e => {
    e.preventDefault(); setBusy(true);
    try {
      if (group) await call('terminal_update_group', {title, color, groupId: group.id, collapsed: group.collapsed});
      else await call('terminal_create_group', {title, color});
      close();
    } catch (err) { setError(describeError(err)); setBusy(false); }
  }}>
    <label>分组名称<input required autoFocus maxLength={60} value={title} onChange={e => setTitle(e.target.value)}/></label>
    <label>颜色<select value={color} onChange={e => setColor(e.target.value)}>{Object.keys(groupColors).map(c => <option value={c} key={c}>{{slate:'灰',blue:'蓝',red:'红',amber:'琥珀',green:'绿',pink:'粉',purple:'紫',teal:'青'}[c]}</option>)}</select></label>
    {error && <p role="alert">{error}</p>}<footer className="actions"><button type="button" onClick={close}>取消</button><button disabled={busy} className="primary">保存</button></footer>
  </form></Modal>;
}
