import { useEffect, useState } from 'react';
import { call, release, subscribeAppEvents } from '../../api/tauriClient';
import { pickPath } from '../../api/desktop';
import { useLoad } from '../../shared/useLoad';
import { useAction } from '../../shared/useAction';
import { TitleActions } from '../../shell/TitleActions';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { useDeviceSelector } from './AndroidDevices';
import type { PresetProps } from './PresetWorkspace';

export default function RecordingWorkspace({active}: PresetProps) {
  const [status, refresh] = useLoad('recording', () => call('recording_status'), null);
  const [eventStatus, setEventStatus] = useState('');
  const [exporting, setExporting] = useState(false);
  const [directory, setDirectory] = useState(() => localStorage.getItem('pt.recording.directory') || '');
  const {busy, message, run} = useAction();
  const recording = !!status?.recording;
  const {serial, selector} = useDeviceSelector(busy || recording);
  useEffect(() => release(subscribeAppEvents(event => {
    if (event.type === 'recording_state_changed') {
      setEventStatus(event.payload.message); setExporting(event.payload.exporting); refresh();
    }
  })), [refresh]);
  function change(path: string) { setDirectory(path); localStorage.setItem('pt.recording.directory',path); }
  async function toggle() {
    if (!recording) { await call('recording_start',{serial}); refresh(); return; }
    await call('recording_stop'); refresh();
    return '已导出到 ' + await call('recording_export',{parent:directory});
  }
  return <><TitleActions active={active}><button className="primary" disabled={!status || busy || exporting || (!recording && (!serial || !directory))}
    onClick={() => run(toggle)}><MaterialIcon name={recording ? 'stop' : 'fiber_manual_record'} size={16}/>{recording ? '结束记录' : '开始记录'}</button>{selector}</TitleActions>
    <div className="device-workspace"><MaterialIcon name="videocam" size={54}/><h2>屏幕录制</h2>
      <p>{recording ? '正在录制画面、系统声音、麦克风并截取日志…' : '录制设备画面、系统声音和麦克风，同时保存 logcat 日志'}</p>
      <small>{recording ? '点击“结束记录”后自动导出到所选目录，生成时间戳文件夹' : '需要 Android 11+；音频不可用时仅录制画面'}</small>
      <div className="row"><input aria-label="录制保存目录" placeholder="请选择录制保存目录" disabled={recording || busy} value={directory} onChange={e => change(e.target.value)}/>
        <button disabled={recording || busy} title="选择目录" aria-label="选择目录" onClick={() => run(async () => { const dir = await pickPath(true); if (dir) change(dir); })}><MaterialIcon name="folder_open"/></button></div>
      {status?.capture_directory && !recording && <button disabled={!directory || busy || exporting} onClick={() => run(async () => '已导出到 ' + await call('recording_export',{parent:directory}))}>导出记录</button>}
      <p role="status">{message || eventStatus}</p></div></>;
}
