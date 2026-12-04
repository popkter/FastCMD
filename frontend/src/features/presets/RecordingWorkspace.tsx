import { useEffect, useState } from 'react';
import { call, release, subscribeAppEvents } from '../../api/tauriClient';
import type { RecordingStatus } from '../../api/types';
import { pickPath } from '../../api/desktop';
import { useLoad } from '../../shared/useLoad';
import { useAction } from '../../shared/useAction';
import { TitleActions } from '../../shell/TitleActions';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { useDeviceSelector } from './AndroidDevices';
import { PresetTooltip } from './PresetTooltip';
import type { PresetProps } from './PresetWorkspace';

type ExtendedRecordingStatus = RecordingStatus & {
  default_output_directory?: string | null;
};

export default function RecordingWorkspace({ active }: PresetProps) {
  const [status, refresh] = useLoad<ExtendedRecordingStatus | null>(
    'recording',
    () => call('recording_status') as Promise<ExtendedRecordingStatus>,
    null,
  );
  const [eventStatus, setEventStatus] = useState('');
  const [exporting, setExporting] = useState(false);
  const [directory, setDirectory] = useState(
    () => localStorage.getItem('pt.recording.directory') || '',
  );
  const { busy, message, run } = useAction();
  const recording = !!status?.recording;
  const { serial, deviceLabel, error: deviceError, selector } = useDeviceSelector(
    busy || recording,
    active,
  );

  useEffect(() => {
    if (!directory && status?.default_output_directory) {
      setDirectory(status.default_output_directory);
    }
  }, [directory, status?.default_output_directory]);

  useEffect(
    () =>
      release(
        subscribeAppEvents((event) => {
          if (event.type === 'recording_state_changed') {
            setEventStatus(event.payload.message);
            setExporting(event.payload.exporting);
            refresh();
          }
        }),
      ),
    [refresh],
  );

  function change(path: string) {
    setDirectory(path);
    localStorage.setItem('pt.recording.directory', path);
  }

  async function toggle() {
    if (!recording) {
      await call('recording_start', { serial });
      refresh();
      return;
    }
    await call('recording_stop');
    refresh();
    const exported = await call('recording_export', { parent: directory });
    refresh();
    return '已保存到：' + exported;
  }

  const effectiveMessage = message || eventStatus || deviceError;
  const isError =
    Boolean(deviceError && !message && !eventStatus) ||
    /失败|error|未找到|invalid|missing|busy/i.test(effectiveMessage);
  const startDisabled =
    !status || busy || exporting || (!recording && (!serial || !directory));

  return (
    <>
      <TitleActions active={active}>
        <PresetTooltip
          text={
            exporting
              ? '正在导出录制文件…'
              : recording
                ? '停止录制并自动导出视频与日志'
                : '开始录制设备画面、声音与 logcat 日志'
          }
          placement="bottom"
        >
          <button
            className={recording ? 'primary is-recording-btn' : 'primary'}
            disabled={startDisabled}
            onClick={() => run(toggle)}
          >
            <MaterialIcon
              name={exporting ? 'hourglass_top' : recording ? 'stop' : 'fiber_manual_record'}
              size={16}
            />
            {exporting ? '正在导出' : recording ? '结束记录' : '开始记录'}
          </button>
        </PresetTooltip>
        {selector}
      </TitleActions>

      <div className="device-workspace recording-workspace">
        <div className={`recording-hero-card glass-surface${recording ? ' is-recording' : ''}`}>
          <MaterialIcon
            name={recording ? 'radio_button_checked' : 'videocam'}
            size={54}
          />
          <h2>屏幕录制</h2>
          <p className="recording-subtitle">
            {recording
              ? '正在录制画面、系统声音、麦克风并截取日志…'
              : '录制设备画面、系统声音和麦克风，同时保存 logcat 日志'}
          </p>
          <span className={`device-badge${serial ? ' is-online' : ''}`}>
            <MaterialIcon name="smartphone" size={15} />
            {deviceLabel}
          </span>
        </div>

        <small className="recording-hint">
          {recording
            ? '点击“结束记录”后自动导出到所选目录，生成时间戳文件夹'
            : '需要 Android 11+；音频不可用时仅录制画面'}
        </small>

        <div className="recording-dir-row">
          <input
            aria-label="录制保存目录"
            placeholder="请选择录制保存目录"
            disabled={recording || busy}
            value={directory}
            onChange={(e) => change(e.target.value)}
          />
          <PresetTooltip text="选择目录" placement="top">
            <button
              className="recording-folder-btn"
              disabled={recording || busy}
              aria-label="选择目录"
              onClick={() =>
                run(async () => {
                  const dir = await pickPath(true);
                  if (dir) change(dir);
                })
              }
            >
              <MaterialIcon name="folder_open" size={18} />
            </button>
          </PresetTooltip>
        </div>

        {status?.capture_directory && !recording && (
          <button
            className="primary"
            disabled={!directory || busy || exporting}
            onClick={() =>
              run(async () => {
                const exported = await call('recording_export', { parent: directory });
                refresh();
                return '已保存到：' + exported;
              })
            }
          >
            <MaterialIcon name="folder_open" size={16} />
            导出记录
          </button>
        )}

        {effectiveMessage && (
          <p role="status" className={`preset-status-line${isError ? ' is-error' : ' is-success'}`}>
            {effectiveMessage}
          </p>
        )}
      </div>
    </>
  );
}
