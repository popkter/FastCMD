import { useEffect, useRef, useState, type RefObject } from 'react';
import { Copy, RotateCcw } from 'lucide-react';
import { useAction } from '../../shared/useAction';

export default function VideoCanvas({media, playing, resolution, ready, active}: {
  media: RefObject<HTMLVideoElement | null>; playing: boolean; resolution: number | null; ready: boolean; active: boolean;
}) {
  const canvas = useRef<HTMLCanvasElement>(null);
  const [view, setView] = useState({zoom: 1, x: 0, y: 0});
  const drag = useRef<{x: number; y: number} | null>(null);
  const {run, message} = useAction();
  useEffect(() => {
    const surface = canvas.current, video = media.current;
    if (!active || !surface || !video || !ready) return;
    const ctx = surface.getContext('2d');
    if (!ctx) return;
    let animation = 0;
    function draw() {
      if (!ctx || !surface || !video || video.readyState < 2) return;
      const rect = surface.getBoundingClientRect();
      if (!rect.width || !rect.height) return;
      const ratio = Math.min(window.devicePixelRatio || 1, (resolution ?? Infinity) / rect.height);
      const w = Math.max(1,Math.round(rect.width * ratio)), h = Math.max(1,Math.round(rect.height * ratio));
      if (surface.width !== w || surface.height !== h) { surface.width = w; surface.height = h; }
      const scale = Math.min(w / video.videoWidth, h / video.videoHeight) * view.zoom;
      const width = video.videoWidth * scale, height = video.videoHeight * scale;
      ctx.fillStyle = '#121319'; ctx.fillRect(0,0,w,h);
      ctx.drawImage(video, (w-width)/2 + view.x*ratio, (h-height)/2 + view.y*ratio, width,height);
    }
    function tick() { draw(); if (playing) animation = requestAnimationFrame(tick); }
    tick();
    const observer = new ResizeObserver(draw);
    observer.observe(surface);
    video.addEventListener('seeked', draw); video.addEventListener('loadeddata', draw);
    return () => { observer.disconnect(); cancelAnimationFrame(animation); video.removeEventListener('seeked',draw); video.removeEventListener('loadeddata',draw); };
  }, [media, playing, resolution, ready, active, view]);
  useEffect(() => {
    const surface = canvas.current!;
    const zoom = (event: WheelEvent) => {
      event.preventDefault();
      setView(v => ({...v, zoom: Math.max(.25, Math.min(8,v.zoom * (event.deltaY < 0 ? 1.2 : 1/1.2)))}));
    };
    surface.addEventListener('wheel', zoom, {passive:false});
    return () => surface.removeEventListener('wheel',zoom);
  }, []);
  return <><div className="video-stage"><canvas aria-label="Video viewport" ref={canvas}
    onPointerDown={e => { drag.current = {x:e.clientX,y:e.clientY}; e.currentTarget.setPointerCapture(e.pointerId); }}
    onPointerMove={e => {
      if (!drag.current) return;
      const x = e.clientX-drag.current.x, y = e.clientY-drag.current.y;
      drag.current = {x:e.clientX,y:e.clientY}; setView(v => ({...v,x:v.x+x,y:v.y+y}));
    }} onLostPointerCapture={() => { drag.current = null; }}/>
    {!ready && <p>Waiting for video…</p>}</div>
    <div className="actions wrap"><button onClick={() => setView({zoom:1,x:0,y:0})}><RotateCcw/>Reset view</button>
      <output>{Math.round(view.zoom*100)}%</output><button disabled={!ready} onClick={() => run(async () => {
        const blob = await new Promise<Blob>((resolve,reject) => canvas.current!.toBlob(value =>
          value ? resolve(value) : reject(new Error('Could not capture the viewport.')), 'image/png'));
        await navigator.clipboard.write([new ClipboardItem({'image/png':blob})]); return 'Viewport copied';
      })}><Copy/>Copy viewport</button><output>{message}</output></div></>;
}
