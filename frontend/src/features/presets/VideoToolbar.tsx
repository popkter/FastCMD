import { Pause, Play, StepBack, StepForward } from 'lucide-react';
import type { PlaybackSetting, PlaybackState } from '../../api/types';
export default function VideoToolbar({playback, setting, step, ready}: {
  playback: PlaybackState; setting: (s: PlaybackSetting) => void; step: (frames: number) => void; ready: boolean;
}) {
  return <div className="video-tools">
    <button aria-label="Previous frame" disabled={!ready} onClick={() => step(-1)}><StepBack/></button>
    <button className="primary" disabled={!ready} onClick={() => setting({playing:!playback.playing})}>
      {playback.playing ? <Pause/> : <Play/>}{playback.playing ? 'Pause' : 'Play'}</button>
    <button aria-label="Next frame" disabled={!ready} onClick={() => step(1)}><StepForward/></button>
    <label className="field">Speed<select value={playback.rate} onChange={e => setting({rate:Number(e.target.value)})}>
      {[.25,.5,1,1.5,2,4].map(n => <option key={n} value={n}>{n}×</option>)}</select></label>
    <label className="field">Volume<input type="range" min="0" max="1" step=".01" value={playback.volume}
      onChange={e => setting({volume:Number(e.target.value)})}/></label>
    <label className="field">Resolution cap<select value={playback.resolution ?? ''} onChange={e => setting({resolution:Number(e.target.value) || null})}>
      <option value="">Original</option>{[360,480,720,1080,2160].map(n => <option value={n} key={n}>{n}p</option>)}</select></label>
  </div>;
}
