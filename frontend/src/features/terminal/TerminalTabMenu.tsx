import { useEffect, useRef } from 'react';
import { createPortal } from 'react-dom';
import { MaterialIcon } from '../../theme/MaterialIcon';

interface Props { x:number; y:number; close:() => void; rename:() => void; restart:() => void; closeTab:() => void }
export function TerminalTabMenu({x,y,close,rename,restart,closeTab}: Props) {
  const menu = useRef<HTMLDivElement>(null);
  useEffect(() => {
    menu.current?.querySelector('button')?.focus();
    const dismiss = (event: PointerEvent) => { if (!menu.current?.contains(event.target as Node)) close(); };
    window.addEventListener('pointerdown',dismiss);
    return () => window.removeEventListener('pointerdown',dismiss);
  }, [close]);
  return createPortal(<div ref={menu} className="tab-menu glass-surface" role="menu" aria-label="标签操作"
    style={{left:Math.max(0,Math.min(x,innerWidth-140)),top:Math.max(0,Math.min(y,innerHeight-120))}}
    onBlur={e => { if (!e.currentTarget.contains(e.relatedTarget)) close(); }}
    onKeyDown={e => {
      if (e.key === 'Escape') close();
      if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
        e.preventDefault();
        const buttons = Array.from(e.currentTarget.querySelectorAll('button'));
        buttons[(buttons.indexOf(document.activeElement as HTMLButtonElement) + (e.key === 'ArrowDown' ? 1 : buttons.length-1)) % buttons.length]?.focus();
      }
    }}>{([['重命名','edit',rename],['重启','refresh',restart],['关闭','close',closeTab]] as const).map(([label,icon,action]) =>
      <button key={label} role="menuitem" onClick={() => { close(); action(); }}><MaterialIcon name={icon} size={16}/>{label}</button>)}</div>,document.body);
}
