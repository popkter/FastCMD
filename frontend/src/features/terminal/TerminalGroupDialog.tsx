import { useState } from 'react';
import { Modal } from '../../shared/Modal';
import { Tooltip } from '../../shared/Tooltip';
import { call, describeError } from '../../api/tauriClient';
import type { TerminalGroup } from '../../api/types';
import { GROUP_COLORS } from './terminalTheme';

export function TerminalGroupDialog({ group, close }: { group?: TerminalGroup; close: () => void }) {
  const [title, setTitle] = useState(group?.title || '');
  const [color, setColor] = useState(group?.color || 'blue');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);

  return (
    <Modal title={group ? '编辑终端分组' : '新建终端分组'} onClose={close}>
      <form
        className="fields"
        onSubmit={async e => {
          e.preventDefault();
          setBusy(true);
          try {
            const trimmed = title.trim();
            if (group) {
              await call('terminal_update_group', {
                title: trimmed,
                color,
                groupId: group.id,
                collapsed: group.collapsed,
              });
            } else {
              await call('terminal_create_group', { title: trimmed, color });
            }
            close();
          } catch (err) {
            setError(describeError(err));
            setBusy(false);
          }
        }}
      >
        <label>
          分组名称
          <input
            autoFocus
            maxLength={60}
            placeholder="分组名称（可选）"
            value={title}
            onChange={e => setTitle(e.target.value)}
          />
        </label>
        <div className="field">
          <span>分组颜色</span>
          <div className="group-color-swatches" role="group" aria-label="分组颜色">
            {GROUP_COLORS.map(entry => (
              <Tooltip key={entry.id} content={entry.name} placement="top">
                <button
                  type="button"
                  className={`group-color-swatch group-color-${entry.id}${color === entry.id ? ' selected' : ''}`}
                  aria-label={entry.name}
                  aria-pressed={color === entry.id}
                  onClick={() => setColor(entry.id)}
                >
                  <span className="swatch-dot" aria-hidden="true" />
                </button>
              </Tooltip>
            ))}
          </div>
        </div>
        {error && <p role="alert">{error}</p>}
        <footer className="actions">
          <button type="button" onClick={close}>取消</button>
          <button disabled={busy} className="primary">保存</button>
        </footer>
      </form>
    </Modal>
  );
}
