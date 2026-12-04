import { useEffect, useRef } from 'react';
import { createPortal } from 'react-dom';
import { MaterialIcon } from '../../theme/MaterialIcon';
import type { TerminalTabLayout } from '../../api/types';

interface Props {
  x: number;
  y: number;
  layout: TerminalTabLayout;
  canCloseOthers: boolean;
  close: () => void;
  rename: () => void;
  restart: () => void;
  closeTab: () => void;
  closeOthers: () => void;
  toggleLayout: () => void;
}

export function TerminalTabMenu({
  x,
  y,
  layout,
  canCloseOthers,
  close,
  rename,
  restart,
  closeTab,
  closeOthers,
  toggleLayout,
}: Props) {
  const menu = useRef<HTMLDivElement>(null);

  useEffect(() => {
    menu.current?.querySelector<HTMLButtonElement>('button:not(:disabled)')?.focus();
    const dismiss = (event: PointerEvent) => {
      if (!menu.current?.contains(event.target as Node)) close();
    };
    window.addEventListener('pointerdown', dismiss);
    return () => window.removeEventListener('pointerdown', dismiss);
  }, [close]);

  const left = Math.max(8, Math.min(x, window.innerWidth - 188));
  const top = Math.max(8, Math.min(y, window.innerHeight - 210));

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
      className="tab-menu glass-surface"
      role="menu"
      aria-label="标签操作"
      style={{ left, top }}
      onKeyDown={handleKeyDown}
    >
      <button role="menuitem" onClick={() => { close(); rename(); }}>
        <MaterialIcon name="edit" size={16} />重命名
      </button>
      <button role="menuitem" onClick={() => { close(); restart(); }}>
        <MaterialIcon name="refresh" size={16} />重启终端
      </button>
      <hr className="menu-separator" />
      <button role="menuitem" onClick={() => { close(); closeTab(); }}>
        <MaterialIcon name="close" size={16} />关闭
      </button>
      <button role="menuitem" disabled={!canCloseOthers} onClick={() => { close(); closeOthers(); }}>
        <MaterialIcon name="close" size={16} />关闭其他标签
      </button>
      <hr className="menu-separator" />
      <button role="menuitem" onClick={() => { close(); toggleLayout(); }}>
        <MaterialIcon name="view_sidebar" size={16} />
        {layout === 'vertical' ? '使用水平标签栏' : '使用垂直标签栏'}
      </button>
    </div>,
    document.body,
  );
}
