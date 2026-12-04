import { useEffect, useRef } from 'react';
import { createPortal } from 'react-dom';
import { MaterialIcon } from '../../theme/MaterialIcon';
import type { TerminalTabLayout } from '../../api/types';

interface Props {
  x: number;
  y: number;
  hasSelection: boolean;
  running: boolean;
  layout: TerminalTabLayout;
  close: () => void;
  copy: () => void;
  paste: () => void;
  selectAll: () => void;
  clear: () => void;
  restart: () => void;
  toggleLayout: () => void;
  interrupt: () => void;
}

export function TerminalContextMenu({
  x,
  y,
  hasSelection,
  running,
  layout,
  close,
  copy,
  paste,
  selectAll,
  clear,
  restart,
  toggleLayout,
  interrupt,
}: Props) {
  const menu = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const first = menu.current?.querySelector<HTMLButtonElement>('button:not(:disabled)');
    first?.focus();
    const dismiss = (event: PointerEvent) => {
      if (!menu.current?.contains(event.target as Node)) close();
    };
    window.addEventListener('pointerdown', dismiss);
    return () => window.removeEventListener('pointerdown', dismiss);
  }, [close]);

  const left = Math.max(8, Math.min(x, window.innerWidth - 196));
  const top = Math.max(8, Math.min(y, window.innerHeight - 280));

  function handleKeyDown(e: React.KeyboardEvent<HTMLDivElement>) {
    if (e.key === 'Escape') {
      e.preventDefault();
      close();
      return;
    }
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      const buttons = Array.from(
        e.currentTarget.querySelectorAll<HTMLButtonElement>('button:not(:disabled)'),
      );
      if (!buttons.length) return;
      const idx = buttons.indexOf(document.activeElement as HTMLButtonElement);
      const next = (idx + (e.key === 'ArrowDown' ? 1 : buttons.length - 1)) % buttons.length;
      buttons[next]?.focus();
    }
  }

  return createPortal(
    <div
      ref={menu}
      className="tab-menu terminal-context-menu glass-surface"
      role="menu"
      aria-label="终端操作"
      style={{ left, top }}
      onKeyDown={handleKeyDown}
    >
      <button role="menuitem" disabled={!hasSelection} onClick={() => { close(); copy(); }}>
        <MaterialIcon name="content_copy" size={16} />复制
      </button>
      <button role="menuitem" onClick={() => { close(); paste(); }}>
        <MaterialIcon name="content_paste" size={16} />粘贴
      </button>
      <button role="menuitem" onClick={() => { close(); selectAll(); }}>
        <MaterialIcon name="terminal" size={16} />全选
      </button>
      <button role="menuitem" onClick={() => { close(); clear(); }}>
        <MaterialIcon name="delete_sweep" size={16} />清屏
      </button>
      <button role="menuitem" onClick={() => { close(); restart(); }}>
        <MaterialIcon name="refresh" size={16} />重启终端
      </button>
      <hr className="menu-separator" />
      <button role="menuitem" onClick={() => { close(); toggleLayout(); }}>
        <MaterialIcon name="view_sidebar" size={16} />
        {layout === 'vertical' ? '使用水平标签栏' : '使用垂直标签栏'}
      </button>
      <hr className="menu-separator" />
      <button
        role="menuitem"
        className="destructive"
        disabled={!running}
        onClick={() => { close(); interrupt(); }}
      >
        <MaterialIcon name="stop" size={16} />停止当前命令
      </button>
    </div>,
    document.body,
  );
}
