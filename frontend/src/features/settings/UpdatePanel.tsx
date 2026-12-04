import { Segments } from './Segments';
import { useEffect, useState } from 'react';
import { call, release, subscribeAppEvents } from '../../api/tauriClient';
import type { UpdateCheckFrequency, UpdateConfig } from '../../api/types';
import { checkRelease, updateLabels } from './updateSchedule';
import { useAction } from '../../shared/useAction';
import { useLoad } from '../../shared/useLoad';

export default function UpdatePanel() {
  const [update, refresh] = useLoad('update-config', async () => (await call('get_config')).update, null);
  const [status,setStatus] = useState('');
  const {run,busy,message} = useAction();
  useEffect(() => release(subscribeAppEvents(e => {
    if (e.type === 'update_state_changed') setStatus([updateLabels[e.payload.state],e.payload.version].filter(Boolean).join(' · '));
  })),[]);
  function change(patch: Partial<UpdateConfig>) {
    run(async () => {
      const config = await call('get_config');
      await call('save_config',{config:{...config,update:{...config.update,...patch}}}); refresh();
    });
  }
  return <>{update && <>
    <label className="setting-row">自动检查更新<input type="checkbox" role="switch" checked={update.update_check_frequency !== 'never'} disabled={busy}
      onChange={e => change({update_check_frequency:e.target.checked ? 'daily' : 'never'})}/></label>
    <label className="setting-row">接收测试版本<input type="checkbox" role="switch" checked={update.prerelease_updates_enabled} disabled={busy}
      onChange={e => change({prerelease_updates_enabled:e.target.checked,last_auto_update_check_at:0,last_update_check_at:0})}/></label>
    <Segments<UpdateCheckFrequency> label="检查频率" options={[[ 'never','手动'],['daily','每天'],['weekly','每周'],['startup','每次启动']]}
      disabled={busy} value={update.update_check_frequency} change={v => change({update_check_frequency:v})}/>
    <button disabled={busy} onClick={() => run(async () => {
      const release = await checkRelease(update.prerelease_updates_enabled);
      return release ? '有新版本可用 · '+release.version+' · '+release.name : '已是最新版本';
    })}>立即检查更新</button><output>{message || status}</output></>}</>;
}
