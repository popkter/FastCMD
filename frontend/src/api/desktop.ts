import { getCurrentWindow } from '@tauri-apps/api/window';
import { getCurrentWebview } from '@tauri-apps/api/webview';
import { open } from '@tauri-apps/plugin-dialog';
import { isDesktop } from './tauriClient';

export async function pickPath(directory: boolean) {
  if (isDesktop()) return open({ multiple: false, directory });
  return window.prompt(directory ? 'Directory path' : 'File path');
}
export function windowAction(action: 'minimize' | 'toggleMaximize' | 'close') {
  if (isDesktop()) return getCurrentWindow()[action]();
  return Promise.resolve();
}
export function subscribeDrop(handler: (active: boolean, paths?: string[]) => void) {
  if (!isDesktop()) return Promise.resolve(() => {});
  return getCurrentWebview().onDragDropEvent(({ payload }) => {
    if (payload.type === 'drop') handler(false, payload.paths);
    else handler(payload.type !== 'leave');
  });
}
