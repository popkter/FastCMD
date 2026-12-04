import { useState } from 'react';
import { call } from '../../api/tauriClient';
import { useAction } from '../../shared/useAction';
import { useLoad } from '../../shared/useLoad';
import { TitleActions } from '../../shell/TitleActions';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { useExecutionStates } from '../scripts/useExecutionStates';
import { useDeviceSelector } from './AndroidDevices';
import type { PresetProps } from './PresetWorkspace';

function DisplayActions({toolId,serial,running,selector}: {
  toolId: string; serial: string; running: boolean; selector: React.ReactNode;
}) {
  const {busy,run,message} = useAction();
  const [items,refresh] = useLoad(serial, () => serial ? call('android_list_displays',{serial}) : Promise.resolve([]), []);
  const [chosen,choose] = useState<number>();
  const display = items.find(d => d.id === chosen) ?? items[0];
  return <><button className="primary" disabled={busy || (!running && (!serial || !display))} onClick={() => run(async () => {
    if (running) await call('stop_tool',{toolId});
    else if (display) await call('run_tool',{toolId,values:{__android_device__:serial, displayId:display.id}});
  })}><MaterialIcon name={running ? 'stop' : 'cast'} size={16}/>{running ? '结束投屏' : '开始投屏'}</button>
    {selector}<select aria-label="显示屏" disabled={busy || running} value={display?.id ?? ''} onChange={e => choose(Number(e.target.value))}>
      {!display && <option value="">暂无显示屏</option>}{items.map(d => <option key={d.id} value={d.id}>{d.id} · {d.name || '显示屏'} {d.resolution?.join(' × ')}</option>)}</select>
    <button title="刷新显示屏" aria-label="刷新显示屏" onClick={refresh} disabled={!serial || running}><MaterialIcon name="refresh" size={16}/></button>
    {message && <output>{message}</output>}</>;
}
export default function ScrcpyWorkspace({descriptor,active}: PresetProps) {
  const toolId = descriptor.tool_id;
  const state = useExecutionStates()[toolId];
  const {serial,selector} = useDeviceSelector(!!state?.running);
  return <><TitleActions active={active}><DisplayActions key={serial} toolId={toolId} serial={serial} selector={selector} running={!!state?.running}/></TitleActions>
    <div className="device-workspace"><MaterialIcon name="cast" size={54}/><h2>安卓投屏</h2>
    <p>{serial ? '选择显示屏后点击“开始投屏”' : '连接 Android 设备并开启 USB 调试'}</p><small>{state?.status || '就绪'}</small></div></>;
}
