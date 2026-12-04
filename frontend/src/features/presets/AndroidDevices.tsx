import { useCallback, useEffect, useState } from 'react';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { call, describeError, isDesktop } from '../../api/tauriClient';
import type { AdbDevice } from '../../api/types';
import { PresetTooltip } from './PresetTooltip';

export function useDeviceSelector(disabled: boolean, active = true) {
  const [devices, setDevices] = useState<AdbDevice[]>([]);
  const [chosen, setChosen] = useState('');
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState('');

  const refresh = useCallback(async () => {
    setLoading(true);
    try {
      const list = await call('android_list_devices');
      setDevices(list);
      setError('');
    } catch (err) {
      setDevices([]);
      setError(describeError(err));
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    void refresh();
  }, [refresh]);

  useEffect(() => {
    if (!active || !isDesktop() || disabled) return;
    const timer = window.setInterval(() => {
      void refresh();
    }, 5000);
    return () => window.clearInterval(timer);
  }, [active, disabled, refresh]);

  const ready = devices.filter((device) => device.state === 'device');
  const selectedDevice = ready.find((d) => d.serial === chosen) ?? ready[0] ?? null;
  const serial = selectedDevice?.serial ?? '';
  const deviceLabel = selectedDevice
    ? [selectedDevice.model?.replace(/_/g, ' '), selectedDevice.serial].filter(Boolean).join(' · ')
    : error
      ? 'Android 环境未就绪'
      : devices.length > 0
        ? `${devices[0].serial} · ${devices[0].state}`
        : '未检测到 Android 设备';

  const selector = (
    <div className="device-selector-group">
      <label className="device-select">
        <MaterialIcon
          name="smartphone"
          size={16}
        />
        <select
          aria-label="Android 设备"
          value={serial}
          disabled={disabled}
          onChange={(e) => setChosen(e.target.value)}
        >
          {!serial && <option value="">{error ? '未找到 ADB' : '暂无已授权设备'}</option>}
          {devices.map((d) => (
            <option key={d.serial} disabled={d.state !== 'device'} value={d.serial}>
              {d.model || d.serial}
              {d.model && ' · ' + d.serial}
              {d.state !== 'device' && ' · ' + d.state}
            </option>
          ))}
        </select>
      </label>
      <PresetTooltip text="刷新已连接的 Android 设备" placement="bottom">
        <button
          className="icon"
          aria-label="刷新设备"
          disabled={disabled || loading}
          onClick={() => void refresh()}
        >
          <MaterialIcon name="refresh" size={16} />
        </button>
      </PresetTooltip>
    </div>
  );

  return { serial, deviceLabel, error, refresh, selector };
}
