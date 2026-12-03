import { useEffect, useState } from 'react';
import { call, release, subscribeAppEvents } from '../../api/tauriClient';
import type { UpdateCheckFrequency, UpdateConfig } from '../../api/types';
import { checkRelease } from './updateSchedule';
import { useAction } from '../../shared/useAction';
import { useLoad } from '../../shared/useLoad';

export default function UpdatePanel() {
  const [update, refresh] = useLoad('update-config', async () => (await call('get_config')).update, null);
  const [status,setStatus] = useState('');
  const {run,busy,message} = useAction();
  useEffect(() => release(subscribeAppEvents(e => {
    if (e.type === 'update_state_changed') setStatus([e.payload.state,e.payload.version].filter(Boolean).join(' · '));
  })),[]);
  function change(patch: Partial<UpdateConfig>) {
    run(async () => {
      const config = await call('get_config');
      await call('save_config',{config:{...config,update:{...config.update,...patch}}}); refresh();
    });
  }
  return <><h2>Updates</h2>{update && <div className="fields">
    <label>Release channel<select disabled={busy} value={update.prerelease_updates_enabled ? 'prerelease':'stable'}
      onChange={e => change({prerelease_updates_enabled:e.target.value === 'prerelease', last_auto_update_check_at:0, last_update_check_at:0})}>
      <option value="stable">Stable</option><option value="prerelease">Include prereleases</option></select></label>
    <label>Check frequency<select disabled={busy} value={update.update_check_frequency} onChange={e => change({update_check_frequency:e.target.value as UpdateCheckFrequency})}>
      {['startup','daily','weekly','never'].map(v => <option key={v} value={v}>{v}</option>)}</select></label>
    <button disabled={busy} onClick={() => run(async () => {
      const release = await checkRelease(update.prerelease_updates_enabled);
      return release ? 'Update available · '+release.version+' · '+release.name : 'You are up to date';
    })}>Check now</button><output>{message || status}</output></div>}</>;
}
