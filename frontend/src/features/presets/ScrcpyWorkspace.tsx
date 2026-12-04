import { useCallback, useEffect, useState } from 'react';
import { call, describeError } from '../../api/tauriClient';
import type { AndroidDisplay } from '../../api/types';
import { useAction } from '../../shared/useAction';
import { TitleActions } from '../../shell/TitleActions';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { useExecutionStates } from '../scripts/useExecutionStates';
import { useDeviceSelector } from './AndroidDevices';
import { PresetTooltip } from './PresetTooltip';
import type { PresetProps } from './PresetWorkspace';

function DisplayActions({
  toolId,
  serial,
  running,
  selector,
  onStatusMessage,
}: {
  toolId: string;
  serial: string;
  running: boolean;
  selector: React.ReactNode;
  onStatusMessage: (msg: string) => void;
}) {
  const { busy, run, message } = useAction();
  const [items, setItems] = useState<AndroidDisplay[]>([]);
  const [chosen, choose] = useState<number>();
  const [displayError, setDisplayError] = useState('');

  const refresh = useCallback(async () => {
    if (!serial) {
      setItems([]);
      setDisplayError('');
      return;
    }
    try {
      const list = await call('android_list_displays', { serial });
      setItems(list);
      setDisplayError('');
    } catch (err) {
      setItems([]);
      setDisplayError(describeError(err));
    }
  }, [serial]);

  useEffect(() => {
    void refresh();
  }, [refresh]);

  useEffect(() => {
    onStatusMessage(message || displayError);
  }, [message, displayError, onStatusMessage]);

  const display =
    items.find((d) => d.id === chosen) ??
    items[0] ??
    (serial ? { id: 0, name: '主屏幕', resolution: null } : undefined);

  return (
    <>
      <PresetTooltip
        text={running ? '结束当前安卓投屏会话' : '使用 scrcpy 启动设备投屏'}
        placement="bottom"
      >
        <button
          className={running ? 'primary is-danger-btn' : 'primary'}
          disabled={busy || (!running && (!serial || !display))}
          onClick={() =>
            run(async () => {
              if (running) {
                await call('stop_tool', { toolId });
              } else if (display) {
                await call('run_tool', {
                  toolId,
                  values: { __android_device__: serial, displayId: display.id },
                });
              }
            })
          }
        >
          <MaterialIcon name={running ? 'stop' : 'cast_connected'} size={16} />
          {running ? '结束投屏' : '开始投屏'}
        </button>
      </PresetTooltip>
      {selector}
      <select
        className="display-select"
        aria-label="显示屏"
        disabled={busy || running || !serial}
        value={display?.id ?? ''}
        onChange={(e) => choose(Number(e.target.value))}
      >
        {!display && <option value="">暂无显示屏</option>}
        {items.length > 0
          ? items.map((d) => (
              <option key={d.id} value={d.id}>
                {d.id} · {d.name || '显示屏'}
                {d.resolution ? ` ${d.resolution.join(' × ')}` : ''}
              </option>
            ))
          : display && <option value={0}>0 · 主屏幕</option>}
      </select>
      <PresetTooltip text="刷新显示屏列表" placement="bottom">
        <button
          className="icon"
          aria-label="刷新显示屏"
          onClick={() => void refresh()}
          disabled={!serial || running}
        >
          <MaterialIcon name="refresh" size={16} />
        </button>
      </PresetTooltip>
    </>
  );
}

export default function ScrcpyWorkspace({ descriptor, active }: PresetProps) {
  const toolId = descriptor.tool_id;
  const state = useExecutionStates()[toolId];
  const running = !!state?.running;
  const { serial, deviceLabel, error: deviceError, selector } = useDeviceSelector(running, active);
  const [actionMessage, setActionMessage] = useState('');

  const statusDetail = actionMessage || deviceError || state?.status || '就绪';
  const hasError = Boolean(actionMessage || deviceError || state?.status === '执行失败');

  return (
    <>
      <TitleActions active={active}>
        <DisplayActions
          key={serial}
          toolId={toolId}
          serial={serial}
          selector={selector}
          running={running}
          onStatusMessage={setActionMessage}
        />
      </TitleActions>

      <div className="scrcpy-workspace">
        <div className={`scrcpy-stage${running ? ' is-running' : ''}`}>
          <MaterialIcon name={running ? 'cast_connected' : 'cast'} size={54} />
          <h2>安卓投屏</h2>
          <p>
            {running
              ? '正在连接设备并投屏中（scrcpy 投屏窗口已启动）'
              : serial
                ? '点击“开始投屏”，即可查看并控制设备画面'
                : '连接 Android 设备并开启 USB 调试'}
          </p>
          <span className={`device-badge scrcpy-device-badge${serial ? ' is-online' : ''}`}>
            <MaterialIcon name="smartphone" size={15} />
            {deviceLabel}
          </span>
          <small
            role="status"
            className={`scrcpy-status${hasError ? ' is-error' : running ? ' is-active' : ''}`}
          >
            {statusDetail}
          </small>
        </div>
      </div>
    </>
  );
}
