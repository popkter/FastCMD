import { AppWindow, Minus, Square, X } from 'lucide-react';
import { windowAction } from '../api/desktop';
import { isDesktop, reportError } from '../api/tauriClient';

export function TitleBar() {
  return <header className="titlebar" data-tauri-drag-region>
    <span className="brand" data-tauri-drag-region><AppWindow size={18}/> Pop’s Workbench</span>
    <span className="environment"><i className="dot"/>{isDesktop() ? 'Desktop' : 'Browser preview'}</span>
    {isDesktop() && <div className="window-controls">{([
      ['minimize', 'Minimize', Minus], ['toggleMaximize', 'Maximize or restore', Square], ['close', 'Close to tray', X],
    ] as const).map(([action,label,Icon]) => <button key={action} aria-label={label} title={label} onClick={() => windowAction(action).catch(reportError)}><Icon size={14}/></button>)}</div>}
  </header>;
}
