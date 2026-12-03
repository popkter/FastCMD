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
  return <Modal title={group ? 'Edit group' : 'New group'} onClose={close}><form className="fields" onSubmit={async e => {
    e.preventDefault(); setBusy(true);
    try {
      if (group) await call('terminal_update_group', {title, color, groupId: group.id, collapsed: group.collapsed});
      else await call('terminal_create_group', {title, color});
      close();
    } catch (err) { setError(describeError(err)); setBusy(false); }
  }}>
    <label>Group name<input required autoFocus maxLength={60} value={title} onChange={e => setTitle(e.target.value)}/></label>
    <label>Color<select value={color} onChange={e => setColor(e.target.value)}>{Object.keys(groupColors).map(c => <option key={c}>{c}</option>)}</select></label>
    {error && <p role="alert">{error}</p>}<footer className="actions"><button type="button" onClick={close}>Cancel</button><button disabled={busy} className="primary">Save group</button></footer>
  </form></Modal>;
}
