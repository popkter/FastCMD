import { useCallback, useEffect, useRef, useState } from 'react';
import { FolderOpen, ListVideo, Trash2 } from 'lucide-react';
import { open } from '@tauri-apps/plugin-dialog';
import { call, isDesktop, release, reportError, subscribe } from '../../api/tauriClient';
import { rememberVideos } from '../../api/browserVideos';
import { useLoad } from '../../shared/useLoad';
import type { PresetProps } from './PresetWorkspace';
import VideoPlayer from './VideoPlayer';
import { clockTime } from './VideoTimeline';

export default function VideoPreviewWorkspace({active}: PresetProps) {
  const [state, refresh] = useLoad('video', () => call('video_get_state'), null);
  const [drawer, setDrawer] = useState(false);
  const fileInput = useRef<HTMLInputElement>(null);
  const save = useRef<() => Promise<void>>(async () => {});
  const registerSave = useCallback((handler: () => Promise<void>) => { save.current = handler; }, []);
  useEffect(() => release(subscribe('video://state', refresh)), [refresh]);
  async function pick() {
    if (!isDesktop()) { fileInput.current?.click(); return; }
    const files = await open({multiple:true,filters:[{name:'Video',extensions:['mp4','m4v','mov','mkv','avi','webm','ts']}]});
    if (files?.length) await call('video_add_files',{files});
  }
  const playlist = state?.playlist;
  return <><div className="row wrap"><h2>Video preview</h2><button className="push primary" onClick={() => pick().catch(reportError)}><FolderOpen/>Add videos</button>
    <button aria-expanded={drawer} onClick={() => setDrawer(!drawer)}><ListVideo/>Playlist ({playlist?.playlist.length ?? 0})</button></div>
    <input hidden ref={fileInput} type="file" multiple accept="video/*,.mkv,.ts" onChange={e => {
      const files = rememberVideos(Array.from(e.target.files || [])); e.target.value='';
      if (files.length) call('video_add_files',{files}).catch(reportError);
    }}/>
    {drawer && <div className="playlist">{playlist?.playlist.map((entry,index) => <div className="row" key={entry.path}>
      <button aria-pressed={entry.path === playlist.selected} onClick={() => save.current().then(() => call('video_select',{index})).catch(reportError)}>
        {entry.name}<small>{clockTime(entry.position)}</small></button>
      <button aria-label={'Remove ' + entry.name} onClick={() => save.current().then(() => call('video_remove',{index})).catch(reportError)}><Trash2/></button></div>)}</div>}
    {playlist?.selected && state ? <VideoPlayer key={playlist.selected} path={playlist.selected} playback={state.playback} active={active} registerSave={registerSave}/>
      : <div className="empty-panel"><ListVideo size={38}/><p>Drop local videos here or choose Add videos.</p></div>}</>;
}
