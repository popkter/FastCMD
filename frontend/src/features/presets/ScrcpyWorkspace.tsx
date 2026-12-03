import { useState } from 'react';
import { call } from '../../api/tauriClient';
import { useAction } from '../../shared/useAction';
import { useLoad } from '../../shared/useLoad';
import { useExecutionStates } from '../scripts/useExecutionStates';
import { useDeviceSelector } from './AndroidDevices';
import type { PresetProps } from './PresetWorkspace';

function Displays({serial, busy, start}: {serial: string; busy: boolean; start: (display: number) => void}) {
  const [items, refresh] = useLoad(serial, () => call('android_list_displays', {serial}), []);
  const [chosen, choose] = useState<number>();
  const display = items.find(d => d.id === chosen) ?? items[0];
  return <><label className="field">Display<select disabled={busy} value={display?.id ?? ''} onChange={e => choose(Number(e.target.value))}>
    {!display && <option value="">No displays listed</option>}
    {items.map(d => <option key={d.id} value={d.id}>{d.id} · {d.name || 'Display'} {d.resolution?.join(' × ')}</option>)}
  </select></label><div className="actions wrap"><button disabled={busy} onClick={refresh}>Refresh displays</button>
    <button className="primary" disabled={busy || !display} onClick={() => display && start(display.id)}>Start mirroring</button></div></>;
}
export default function ScrcpyWorkspace({descriptor}: PresetProps) {
  const toolId = descriptor.tool_id;
  const state = useExecutionStates()[toolId];
  const {busy, run, message} = useAction();
  const {serial, selector} = useDeviceSelector(busy || !!state?.running);
  return <><h2>Android mirroring</h2>{selector}
    {serial && <Displays key={serial} serial={serial} busy={busy || !!state?.running} start={displayId => run(async () => {
      await call('run_tool', {toolId, values: {__android_device__: serial, displayId}});
    })}/>}
    <button disabled={busy || state?.running === false} onClick={() => run(async () => {
      return await call('stop_tool', {toolId}) ? 'Mirroring stopped' : 'No active session';
    })}>Stop mirroring</button><p role="status">{message || state?.status || 'Ready'}</p></>;
}
