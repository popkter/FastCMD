import { useEffect, useState } from 'react';
import { call, release, subscribeAppEvents } from '../../api/tauriClient';
import type { UpdateCheckFrequency, UpdateConfig } from '../../api/types';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { checkRelease, updateLabels } from './updateSchedule';
import { useAction } from '../../shared/useAction';
import { useLoad } from '../../shared/useLoad';
import { Segments } from './Segments';

export default function UpdatePanel() {
  const [update, refresh] = useLoad('update-config', async () => (await call('get_config')).update, null);
  const [status, setStatus] = useState('');
  const {run, busy, message} = useAction();
  useEffect(() => release(subscribeAppEvents(e => {
    if (e.type === 'update_state_changed') setStatus([updateLabels[e.payload.state], e.payload.version].filter(Boolean).join(' · '));
  })), []);
  function change(patch: Partial<UpdateConfig>) {
    run(async () => {
      const config = await call('get_config');
      await call('save_config', {config: {...config, update: {...config.update, ...patch}}}); refresh();
    });
  }
  return <>{update && <>
    <label className="setting-row">
      <span className="setting-copy"><span className="setting-label">自动检查更新</span><small className="setting-desc">有新版本时通知，不会自动下载安装</small></span>
      <input type="checkbox" role="switch" aria-label="自动检查更新" checked={update.update_check_frequency !== 'never'} disabled={busy}
        onChange={e => change({update_check_frequency: e.target.checked ? 'daily' : 'never'})}/>
    </label>
    <label className="setting-row">
      <span className="setting-copy"><span className="setting-label">接收测试版本</span><small className="setting-desc">提前体验 Beta 等预发布版本</small></span>
      <input type="checkbox" role="switch" aria-label="接收测试版本" checked={update.prerelease_updates_enabled} disabled={busy}
        onChange={e => change({prerelease_updates_enabled: e.target.checked, last_auto_update_check_at: 0, last_update_check_at: 0})}/>
    </label>
    <Segments<UpdateCheckFrequency> label="检查频率" options={[['never', '手动'], ['daily', '每天'], ['weekly', '每周'], ['startup', '每次启动']]}
      disabled={busy} value={update.update_check_frequency} change={v => change({update_check_frequency: v})}/>
    <button className="settings-full-action" disabled={busy} onClick={() => run(async () => {
      const release = await checkRelease(update.prerelease_updates_enabled);
      return release ? '有新版本可用 · ' + release.version + ' · ' + release.name : '已是最新版本';
    })}><MaterialIcon name="autorenew" size={18} spin={busy}/>{busy ? '检查中…' : '立即检查更新'}</button>
    <output>{message || status}</output></>}</>;
}
