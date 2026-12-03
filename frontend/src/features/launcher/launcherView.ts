import { useEffect, type ReactNode } from 'react';
import { currentMonitor, getCurrentWindow } from '@tauri-apps/api/window';
import { PhysicalPosition, PhysicalSize } from '@tauri-apps/api/dpi';
import { call, isDesktop, reportError } from '../../api/tauriClient';
import type { LauncherState, Size, ToolDefinition } from '../../api/types';

export interface LauncherViewProps {
  state: LauncherState; tools: ToolDefinition[]; controls: ReactNode;
  toggle: () => void; open: (toolId: string) => void;
}
export function usePlacement(open: boolean, closed: Size, expanded: Size) {
  useEffect(() => {
    if (!isDesktop()) return;
    let alive = true;
    async function place() {
      const monitor = await currentMonitor();
      if (!monitor || !alive) return;
      const {position, size} = monitor.workArea, scale = monitor.scaleFactor;
      const config = await call('get_config');
      const rects = await call('launcher_compute_geometry', {area: {
        x: Math.round(position.x/scale), y: Math.round(position.y/scale),
        width: Math.round(size.width/scale), height: Math.round(size.height/scale),
      }, closed, expanded, ratio:config.floating_launcher.position.vertical_ratio});
      if (!alive) return;
      const rect = rects[open ? 1 : 0], win = getCurrentWindow();
      await win.setSize(new PhysicalSize(Math.round(rect.width*scale), Math.round(rect.height*scale)));
      if (alive) await win.setPosition(new PhysicalPosition(Math.round(rect.x*scale),Math.round(rect.y*scale)));
    }
    place().catch(reportError);
    return () => { alive=false; };
  }, [open, closed.width, closed.height, expanded.width, expanded.height]);
}
