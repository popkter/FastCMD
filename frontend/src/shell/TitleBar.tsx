import { useEffect, useState } from 'react';
import { getCurrentWindow } from '@tauri-apps/api/window';
import appIcon from '../../../resources/icons/app-icon-ui.png';
import { windowAction } from '../api/desktop';
import { isDesktop, release, reportError } from '../api/tauriClient';
import { Tooltip } from '../shared/Tooltip';
import './shell.css';

export function TitleBar({setSlot}: {setSlot: (el: HTMLDivElement | null) => void}) {
  const [maximized, setMaximized] = useState(false);
  const [focused, setFocused] = useState(() => (typeof document === 'undefined' ? true : document.hasFocus()));
  useEffect(() => {
    const onFocus = () => setFocused(true);
    const onBlur = () => setFocused(false);
    window.addEventListener('focus', onFocus);
    window.addEventListener('blur', onBlur);
    return () => { window.removeEventListener('focus', onFocus); window.removeEventListener('blur', onBlur); };
  }, []);
  useEffect(() => {
    if (!isDesktop()) return;
    const win = getCurrentWindow();
    const update = () => win.isMaximized().then(setMaximized).catch(reportError);
    void update();
    return release(win.onResized(update));
  }, []);
  return <header aria-label="标题栏" className="titlebar" data-focused={focused ? 'true' : 'false'} data-tauri-drag-region>
    <span className="app-mark" data-tauri-drag-region><img width="20" height="20" src={appIcon} alt="泡泡的工作台 · Pop’s Workbench"/></span>
    <div className="title-actions" ref={setSlot}/>
    <div className="drag-space" data-tauri-drag-region/>
    <div className="window-controls">{([
      ['minimize', '最小化', 'M1 5.5h8'],
      ['toggleMaximize', maximized ? '还原' : '最大化', maximized ? 'M2.5 2.5v-2h7v7h-2 M0.5 2.5h7v7h-7z' : 'M0.5 0.5h9v9h-9z'],
      ['close', '关闭', 'M0.5 0.5l9 9m0-9l-9 9'],
    ] as const).map(([action, label, d]) => (
      <Tooltip key={action} content={label} placement="bottom">
        <button aria-label={label} onClick={() => windowAction(action).catch(reportError)}>
          <svg aria-hidden="true" viewBox="0 0 10 10"><path d={d}/></svg>
        </button>
      </Tooltip>
    ))}</div>
  </header>;
}
