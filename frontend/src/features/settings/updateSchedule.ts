import { useEffect } from 'react';
import type { UpdateConfig } from '../../api/types';
import { call, isDesktop } from '../../api/tauriClient';

export const updateLabels: Record<string,string> = {
  checking:'正在检查更新', available:'有新版本可用', current:'已是最新版本', failed:'更新失败', downloading:'下载更新', ready:'更新已准备好',
};

export function checkDue(settings: UpdateConfig, now: Date, started: boolean) {
  switch (settings.update_check_frequency) {
    case 'never': return false;
    case 'startup': return !started;
    default: {
      const start = new Date(now);
      start.setHours(0, 0, 0, 0);
      if (settings.update_check_frequency === 'weekly') start.setDate(start.getDate() - (start.getDay() + 6) % 7);
      return settings.last_auto_update_check_at < start.getTime() / 1000;
    }
  }
}

export async function checkRelease(prereleases: boolean) {
  const release = await call('check_for_updates', {prereleases});
  const config = await call('get_config');
  await call('save_config', {config: {...config, update: {...config.update, last_update_check_at: Date.now() / 1000}}});
  return release;
}

// Only the main desktop window owns automatic checks. Focus also covers wake from sleep.
export function useUpdateSchedule() {
  useEffect(() => {
    if (!isDesktop()) return;
    let alive = true, checking = false, started = false;
    let timer: ReturnType<typeof setTimeout>;
    async function check() {
      if (!alive || checking) return;
      checking = true;
      try {
        const config = await call('get_config');
        const now = new Date();
        if (!alive || !checkDue(config.update, now, started)) return;
        await call('save_config', {config: {...config, update: {...config.update, last_auto_update_check_at: now.getTime() / 1000}}});
        started = true;
        await checkRelease(config.update.prerelease_updates_enabled);
      } catch (error) {
        console.warn('Automatic update check failed', error);
      } finally {
        checking = false;
      }
    }
    function scheduleDay() {
      const tomorrow = new Date();
      tomorrow.setHours(24, 0, 0, 0);
      timer = setTimeout(() => { void check(); scheduleDay(); }, tomorrow.getTime() - Date.now());
    }
    void check(); scheduleDay();
    window.addEventListener('focus', check);
    return () => { alive = false; clearTimeout(timer); window.removeEventListener('focus', check); };
  }, []);
}
