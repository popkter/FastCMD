import { TitleActions } from '../../shell/TitleActions';
import { useCallback, useEffect, useRef, useState } from 'react';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { open } from '@tauri-apps/plugin-dialog';
import { call, isDesktop, release, reportError, subscribe } from '../../api/tauriClient';
import { rememberVideos } from '../../api/browserVideos';
import { useLoad } from '../../shared/useLoad';
import type { PresetProps } from './PresetWorkspace';
import VideoToolbar from './VideoToolbar';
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
  return <><TitleActions active={active}><button className="primary" onClick={() => pick().catch(reportError)}><MaterialIcon name="folder_open"/>打开视频</button>
    <button aria-expanded={drawer} onClick={() => setDrawer(!drawer)}><MaterialIcon name="video_library"/>播放列表（{playlist?.playlist.length ?? 0}）</button>
    {state && !playlist?.selected && <VideoToolbar playback={state.playback} ready={false} step={() => {}} setting={setting => call('video_set_playback',{setting}).catch(reportError)}/>}
    </TitleActions>
    <input hidden ref={fileInput} type="file" multiple accept="video/*,.mkv,.ts" onChange={e => {
      const files = rememberVideos(Array.from(e.target.files || [])); e.target.value='';
      if (files.length) call('video_add_files',{files}).catch(reportError);
    }}/>
    {drawer && <div className="playlist">{playlist?.playlist.map((entry,index) => <div className="row" key={entry.path}>
      <button aria-pressed={entry.path === playlist.selected} onClick={() => save.current().then(() => call('video_select',{index})).catch(reportError)}>
        {entry.name}<small>{clockTime(entry.position)}</small></button>
      <button aria-label={'移出列表 ' + entry.name} onClick={() => save.current().then(() => call('video_remove',{index})).catch(reportError)}><MaterialIcon name="delete_outline"/></button></div>)}</div>}
    {playlist?.selected && <strong>{playlist.playlist.find(item => item.path === playlist.selected)?.name}</strong>}
    {playlist?.selected && state ? <VideoPlayer key={playlist.selected} path={playlist.selected} playback={state.playback} active={active} registerSave={registerSave}/>
      : <div className="empty-video empty-panel"><MaterialIcon name="video_library" size={40}/><p>拖入视频，或点击文件夹图标打开</p><button onClick={() => pick().catch(reportError)}><MaterialIcon name="folder_open" size={17}/>打开视频</button></div>}</>;
}
