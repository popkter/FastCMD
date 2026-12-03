import type { AppEvent } from './types';

export function emitPreview(event: AppEvent) {
  window.dispatchEvent(new CustomEvent('poptools://event', {detail: event}));
  switch (event.type) {
    case 'video_state_changed':
      window.dispatchEvent(new Event('video://state'));
      break;
    case 'launcher_state_changed':
      window.dispatchEvent(new Event('launcher://state'));
      break;
    case 'console_delta':
      window.dispatchEvent(new CustomEvent('console://delta', {detail: event.payload}));
      break;
    case 'terminal_data':
      window.dispatchEvent(new CustomEvent('terminal://data', {detail: event.payload}));
      break;
    case 'terminal_tabs_changed':
      window.dispatchEvent(new CustomEvent('terminal://tabs', {detail: null}));
      break;
  }
}
