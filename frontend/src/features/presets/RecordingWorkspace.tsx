import { useEffect, useState } from 'react';
import { call, release, subscribeAppEvents } from '../../api/tauriClient';
import { pickPath } from '../../api/desktop';
import { useLoad } from '../../shared/useLoad';
import { useAction } from '../../shared/useAction';
import { useDeviceSelector } from './AndroidDevices';

export default function RecordingWorkspace() {
  const [status, refresh] = useLoad('recording', () => call('recording_status'), null);
  const [eventStatus, setEventStatus] = useState('');
  const [exporting, setExporting] = useState(false);
  const { busy, message, run } = useAction();
  const { serial, selector } = useDeviceSelector(busy || !!status?.recording);
  useEffect(() => release(subscribeAppEvents(event => {
    if (event.type === 'recording_state_changed') {
      setEventStatus(event.payload.message); setExporting(event.payload.exporting); refresh();
    }
  })), [refresh]);
  return <><h2>Android recording</h2><p className="muted">Capture device video, audio, and logcat in one session.</p>
    {selector}<div className="actions wrap"><button className="primary" disabled={!status || !serial || busy || status.recording || exporting}
      onClick={() => run(async () => { await call('recording_start', {serial}); refresh(); })}>Start recording</button>
      <button disabled={!status?.recording || busy} onClick={() => run(async () => {
        const dir = await call('recording_stop'); refresh(); return 'Captured in ' + dir;
      })}>Stop recording</button>
      <button disabled={!status?.capture_directory || status.recording || busy || exporting} onClick={() => run(async () => {
        const parent = await pickPath(true);
        if (parent) return 'Exported to ' + await call('recording_export', {parent});
      })}>Export capture</button></div>
    <p role="status">{message || eventStatus || (status?.recording ? 'Recording' : 'Idle')}</p>
    {status?.capture_directory && <code>{status.capture_directory}</code>}</>;
}
