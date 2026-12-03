import { useEffect, useState } from 'react';
import { call, isDesktop, describeError } from '../../api/tauriClient';

export function clockTime(seconds: number) {
  const hundredths = Math.round(seconds * 100);
  return Math.floor(hundredths / 6000) + ':' + ((hundredths % 6000) / 100).toFixed(2).padStart(5, '0');
}
export default function VideoTimeline({position, duration, fps, seek, active, source}: {
  position: number; duration: number; fps: number; seek: (n: number) => void; active: boolean; source: string;
}) {
  const [zoom, setZoom] = useState(1);
  const [frames, setFrames] = useState<{time: number; url: string}[]>([]);
  const [error, setError] = useState('');
  const span = duration/zoom;
  const start = span ? Math.min(duration-span,Math.floor(position/span)*span) : 0;
  useEffect(() => {
    setFrames([]); setError('');
    if (!active || !duration || !source) return;
    const times = Array.from({length:8}, (_,i) => start + i*span/8);
    let keep = true;
    const urls: string[] = [];
    const thumbnailVideo = document.createElement('video');
    async function thumbnails() {
      if (isDesktop()) {
        const items = await call('video_request_filmstrip',{times,height:54});
        if (keep) setFrames(items.map(([time,bytes]) => {
          const url = URL.createObjectURL(new Blob([new Uint8Array(bytes)], {type:'image/png'}));
          urls.push(url); return {time,url};
        }));
      } else {
        thumbnailVideo.muted = true;
        const canvas = document.createElement('canvas');
        canvas.height = 54;
        let index = 0;
        const next = () => { if (keep && index < times.length) thumbnailVideo.currentTime = times[index]; };
        thumbnailVideo.onloadeddata = next;
        thumbnailVideo.onseeked = () => {
          if (!keep) return;
          canvas.width = Math.max(1, Math.round(54 * thumbnailVideo.videoWidth / thumbnailVideo.videoHeight));
          canvas.getContext('2d')?.drawImage(thumbnailVideo,0,0,canvas.width,54);
          const frame = {time:times[index++],url:canvas.toDataURL('image/png')};
          setFrames(items => [...items, frame]); next();
        };
        thumbnailVideo.src = source;
      }
    }
    const id = setTimeout(() => thumbnails().catch(e => { if (keep) setError(describeError(e)); }), 120);
    return () => { keep = false; clearTimeout(id); urls.forEach(url => URL.revokeObjectURL(url));
      if (thumbnailVideo.hasAttribute('src')) { thumbnailVideo.onseeked = null; thumbnailVideo.onloadeddata = null; thumbnailVideo.removeAttribute('src'); thumbnailVideo.load(); }
    };
  }, [active, duration, start, span, source]);
  return <div className="video-timeline"><div className="row"><output className="timecode">{clockTime(position)} / {clockTime(duration)}</output>
    <label className="inline push">Timeline zoom<select value={zoom} onChange={e => setZoom(Number(e.target.value))}>
      {[1,2,4,8,16].map(n => <option value={n} key={n}>{n}×</option>)}</select></label></div>
    <div className="filmstrip">{frames.map(f => <button key={f.time} aria-label={'Seek to ' + clockTime(f.time)} onClick={() => seek(f.time)}>
      <img alt="" src={f.url}/></button>)}<i className="playhead" style={{left:Math.min(99.8,Math.max(0,(position-start)/(span||1)*100))+'%'}}/></div>
    <input aria-label="Scrub timeline" type="range" min={0} max={duration} step={1/fps} disabled={!duration}
      value={position} onChange={e => seek(Number(e.target.value))}/>{error && <small role="status">{error}</small>}</div>;
}
