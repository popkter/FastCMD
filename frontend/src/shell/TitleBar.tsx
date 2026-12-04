import { useEffect, useState } from 'react';
import { getCurrentWindow } from '@tauri-apps/api/window';
import appIcon from '../../../resources/icons/app-icon-ui.png';
import { windowAction } from '../api/desktop';
import { isDesktop, release, reportError } from '../api/tauriClient';
import './shell.css';

export function TitleBar({setSlot}: {setSlot: (el: HTMLDivElement | null) => void}) {
  const [maximized, setMaximized] = useState(false);
  useEffect(() => {
    if (!isDesktop()) return;
    const win = getCurrentWindow();
    const update = () => win.isMaximized().then(setMaximized).catch(reportError);
    void update();
    return release(win.onResized(update));
  }, []);
  return <header aria-label="标题栏" className="titlebar" data-tauri-drag-region>
    <span className="app-mark" data-tauri-drag-region><img width="20" height="20" src={appIcon} alt="泡泡的工作台 · Pop’s Workbench"/></span>
    <div className="title-actions" ref={setSlot}/>
    <div className="drag-space" data-tauri-drag-region/>
    <div className="window-controls">{([
      ['minimize', '最小化', 'M2 8.5h10'],
      ['toggleMaximize', maximized ? '还原' : '最大化', maximized ? 'M4.5 4.5v-2h8v8h-2 M2.5 4.5h8v8h-8z' : 'M2.5 2.5h9v9h-9z'],
      ['close', '关闭', 'M2.5 2.5l9 9m0-9l-9 9'],
    ] as const).map(([action,label,d]) => <button key={action} aria-label={label} title={label} onClick={() => windowAction(action).catch(reportError)}>
      <svg aria-hidden="true" viewBox="0 0 14 14"><path d={d}/></svg></button>)}</div>
  </header>;
}
