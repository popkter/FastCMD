import { useCallback, useState } from 'react';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { Tooltip } from '../../shared/Tooltip';
import { call, reportError } from '../../api/tauriClient';
import { TerminalTabMenu } from './TerminalTabMenu';
import type { TerminalTab, TerminalTabLayout } from '../../api/types';

interface Props {
  tab: TerminalTab;
  active: boolean;
  layout: TerminalTabLayout;
  groupColor?: string;
  canCloseOthers: boolean;
  closeOthers: (tabId: string) => void;
  toggleLayout: () => void;
}

export function TerminalTabItem({
  tab,
  active,
  layout,
  groupColor,
  canCloseOthers,
  closeOthers,
  toggleLayout,
}: Props) {
  const [rename, setRename] = useState(false);
  const [menu, setMenu] = useState<{ x: number; y: number }>();
  const dismiss = useCallback(() => setMenu(undefined), []);
  const args = { tabId: tab.id };

  const closeTab = () => {
    void call('terminal_close_tab', args).catch(reportError);
  };
  const restart = () => {
    void call('terminal_restart_tab', args)
      .then(() => {
        window.dispatchEvent(new CustomEvent('workbench-terminal-restarted', { detail: tab.id }));
      })
      .catch(reportError);
  };

  function submitRename(value: string) {
    const trimmed = value.trim();
    if (!trimmed || trimmed === tab.title) {
      setRename(false);
      return;
    }
    void call('terminal_rename_tab', { ...args, title: trimmed })
      .then(() => setRename(false))
      .catch(reportError);
  }

  const classes = [
    'terminal-tab',
    'row',
    active ? 'selected' : '',
    groupColor ? `grouped group-color-${groupColor}` : '',
    !tab.running && tab.exit_code !== null ? 'exited' : '',
  ]
    .filter(Boolean)
    .join(' ');

  return (
    <div
      className={classes}
      draggable={!rename}
      onContextMenu={e => {
        e.preventDefault();
        setMenu({ x: e.clientX, y: e.clientY });
      }}
      onAuxClick={e => {
        if (e.button === 1) {
          e.preventDefault();
          closeTab();
        }
      }}
      onDragStart={e => e.dataTransfer.setData('application/x-pt-terminal', tab.id)}
    >
      {layout === 'vertical' && active && <span className="tab-active-pill" aria-hidden="true" />}
      {rename ? (
        <form
          className="tab-rename-form"
          onSubmit={e => {
            e.preventDefault();
            const nextTitle = new FormData(e.currentTarget).get('title');
            submitRename(typeof nextTitle === 'string' ? nextTitle : '');
          }}
        >
          <input
            autoFocus
            name="title"
            aria-label="标签名称"
            maxLength={60}
            defaultValue={tab.title}
            onBlur={e => submitRename(e.currentTarget.value)}
            onKeyDown={e => {
              if (e.key === 'Escape') setRename(false);
            }}
          />
        </form>
      ) : (
        <Tooltip
          content={tab.title || '终端'}
          placement={layout === 'vertical' ? 'right' : 'bottom'}
        >
          <button
            className="tab-trigger"
            aria-pressed={active}
            onClick={() => {
              void call('terminal_activate_tab', args).catch(reportError);
            }}
            onDoubleClick={() => setRename(true)}
          >
            <MaterialIcon name="terminal" size={16} />
            <span className="tab-title">{tab.title || '终端'}</span>
          </button>
        </Tooltip>
      )}
      <Tooltip content="标签操作" placement={layout === 'vertical' ? 'right' : 'bottom'}>
        <button
          className="icon tab-more"
          aria-label={'标签操作 ' + tab.title}
          aria-haspopup="menu"
          onClick={e => {
            const rect = e.currentTarget.getBoundingClientRect();
            setMenu({ x: rect.left, y: rect.bottom + 4 });
          }}
        >
          <MaterialIcon name="more_horiz" size={16} />
        </button>
      </Tooltip>
      <Tooltip content="关闭终端标签" placement={layout === 'vertical' ? 'right' : 'bottom'}>
        <button
          className="icon tab-close"
          aria-label={'关闭 ' + tab.title}
          onClick={closeTab}
        >
          <MaterialIcon name="close" size={15} />
        </button>
      </Tooltip>
      {menu && (
        <TerminalTabMenu
          x={menu.x}
          y={menu.y}
          layout={layout}
          canCloseOthers={canCloseOthers}
          close={dismiss}
          rename={() => setRename(true)}
          restart={restart}
          closeTab={closeTab}
          closeOthers={() => closeOthers(tab.id)}
          toggleLayout={toggleLayout}
        />
      )}
    </div>
  );
}
