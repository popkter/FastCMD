import { useState } from 'react';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { call } from '../../api/tauriClient';
import { useLoad } from '../../shared/useLoad';

export function useDeviceSelector(disabled: boolean) {
  const [devices, refresh] = useLoad('adb-devices', () => call('android_list_devices'), []);
  const [chosen, setChosen] = useState('');
  const ready = devices.filter(device => device.state === 'device');
  const serial = ready.find(d => d.serial === chosen)?.serial ?? ready[0]?.serial ?? '';
  const selector = <div className="row"><label className="device-select">
    <select aria-label="Android 设备" value={serial} disabled={disabled} onChange={e => setChosen(e.target.value)}>
      {!serial && <option value="">暂无已授权设备</option>}
      {devices.map(d => <option key={d.serial} disabled={d.state !== 'device'} value={d.serial}>
        {d.model || d.serial}{d.model && ' · ' + d.serial}{d.state !== 'device' && ' · ' + d.state}
      </option>)}</select></label>
    <button aria-label="刷新设备" disabled={disabled} onClick={refresh}><MaterialIcon name="refresh"/></button></div>;
  return { serial, selector };
}
