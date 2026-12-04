import { MaterialIcon } from '../../theme/MaterialIcon';
import type { PlaybackSetting, PlaybackState } from '../../api/types';
export default function VideoToolbar({playback, setting, step, ready}: {
  playback: PlaybackState; setting: (s: PlaybackSetting) => void; step: (frames: number) => void; ready: boolean;
}) {
  return <div className="video-tools">
    <button aria-label="上一帧" disabled={!ready} onClick={() => step(-1)}><MaterialIcon name="skip_previous"/></button>
    <button className="primary" disabled={!ready} onClick={() => setting({playing:!playback.playing})}>
      {playback.playing ? <MaterialIcon name="pause"/> : <MaterialIcon name="play_arrow"/>}{playback.playing ? '暂停' : '播放'}</button>
    <button aria-label="下一帧" disabled={!ready} onClick={() => step(1)}><MaterialIcon name="skip_next"/></button>
    <label className="field">倍速<select value={playback.rate} onChange={e => setting({rate:Number(e.target.value)})}>
      {[.25,.5,1,1.5,2,4].map(n => <option key={n} value={n}>{n}×</option>)}</select></label>
    <label className="field">音量<input type="range" min="0" max="1" step=".01" value={playback.volume}
      onChange={e => setting({volume:Number(e.target.value)})}/></label>
    <label className="field">分辨率<select value={playback.resolution ?? ''} onChange={e => setting({resolution:Number(e.target.value) || null})}>
      <option value="">原始</option>{[360,480,720,1080,2160].map(n => <option value={n} key={n}>{n}p</option>)}</select></label>
  </div>;
}
