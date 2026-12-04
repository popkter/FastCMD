import { forwardRef, useEffect, useImperativeHandle, useRef, useState, type RefObject } from 'react';

export interface VideoCanvasHandle {
  resetView: () => void;
  copyScreenshot: () => Promise<void>;
}

interface VideoCanvasProps {
  media: RefObject<HTMLVideoElement | null>;
  playing: boolean;
  resolution: number | null;
  ready: boolean;
  active: boolean;
  onZoomChange?: (percent: number) => void;
  onTogglePlayback?: () => void;
}

const VideoCanvas = forwardRef<VideoCanvasHandle, VideoCanvasProps>(function VideoCanvas(
  { media, playing, resolution, ready, active, onZoomChange, onTogglePlayback },
  ref,
) {
  const canvas = useRef<HTMLCanvasElement>(null);
  const [view, setView] = useState({ zoom: 1, x: 0, y: 0 });
  const drag = useRef<{ x: number; y: number } | null>(null);

  useEffect(() => {
    onZoomChange?.(Math.round(view.zoom * 100));
  }, [view.zoom, onZoomChange]);

  useImperativeHandle(
    ref,
    () => ({
      resetView() {
        setView({ zoom: 1, x: 0, y: 0 });
      },
      async copyScreenshot() {
        const surface = canvas.current;
        if (!surface || !ready) throw new Error('视频尚未就绪。');
        const blob = await new Promise<Blob>((resolve, reject) =>
          surface.toBlob(
            (value) => (value ? resolve(value) : reject(new Error('无法截取当前画面。'))),
            'image/png',
          ),
        );
        if (!navigator.clipboard?.write || typeof ClipboardItem === 'undefined') {
          throw new Error('当前环境不支持剪贴板图片写入。');
        }
        await navigator.clipboard.write([new ClipboardItem({ 'image/png': blob })]);
      },
    }),
    [ready],
  );

  useEffect(() => {
    const surface = canvas.current;
    const video = media.current;
    if (!active || !surface || !video || !ready) return;
    const ctx = surface.getContext('2d');
    if (!ctx) return;
    let animation = 0;

    function draw() {
      if (!ctx || !surface || !video || video.readyState < 2) return;
      const rect = surface.getBoundingClientRect();
      if (!rect.width || !rect.height) return;
      const ratio = Math.min(window.devicePixelRatio || 1, (resolution ?? Infinity) / rect.height);
      const w = Math.max(1, Math.round(rect.width * ratio));
      const h = Math.max(1, Math.round(rect.height * ratio));
      if (surface.width !== w || surface.height !== h) {
        surface.width = w;
        surface.height = h;
      }
      const vw = video.videoWidth || 1;
      const vh = video.videoHeight || 1;
      const scale = Math.min(w / vw, h / vh) * view.zoom;
      const width = vw * scale;
      const height = vh * scale;
      ctx.fillStyle = '#101217';
      ctx.fillRect(0, 0, w, h);
      ctx.drawImage(video, (w - width) / 2 + view.x * ratio, (h - height) / 2 + view.y * ratio, width, height);
    }

    function tick() {
      draw();
      if (playing) animation = requestAnimationFrame(tick);
    }
    tick();
    const observer = new ResizeObserver(draw);
    observer.observe(surface);
    video.addEventListener('seeked', draw);
    video.addEventListener('loadeddata', draw);
    return () => {
      observer.disconnect();
      cancelAnimationFrame(animation);
      video.removeEventListener('seeked', draw);
      video.removeEventListener('loadeddata', draw);
    };
  }, [media, playing, resolution, ready, active, view]);

  useEffect(() => {
    const surface = canvas.current;
    if (!surface) return;
    const zoom = (event: WheelEvent) => {
      event.preventDefault();
      const rect = surface.getBoundingClientRect();
      const px = event.clientX - rect.left - rect.width / 2;
      const py = event.clientY - rect.top - rect.height / 2;
      const factor = event.deltaY < 0 ? 1.2 : 1 / 1.2;
      setView((prev) => {
        const nextZoom = Math.max(0.5, Math.min(16, prev.zoom * factor));
        const ratio = nextZoom / prev.zoom;
        if (nextZoom <= 1.01 && factor < 1) return { zoom: 1, x: 0, y: 0 };
        return {
          zoom: nextZoom,
          x: px * (1 - ratio) + prev.x * ratio,
          y: py * (1 - ratio) + prev.y * ratio,
        };
      });
    };
    surface.addEventListener('wheel', zoom, { passive: false });
    return () => surface.removeEventListener('wheel', zoom);
  }, []);

  return (
    <div className="video-stage">
      <canvas
        aria-label="视频画面"
        ref={canvas}
        onDoubleClick={() => onTogglePlayback?.()}
        onPointerDown={(e) => {
          drag.current = { x: e.clientX, y: e.clientY };
          e.currentTarget.setPointerCapture(e.pointerId);
        }}
        onPointerMove={(e) => {
          if (!drag.current) return;
          const x = e.clientX - drag.current.x;
          const y = e.clientY - drag.current.y;
          drag.current = { x: e.clientX, y: e.clientY };
          setView((v) => ({ ...v, x: v.x + x, y: v.y + y }));
        }}
        onLostPointerCapture={() => {
          drag.current = null;
        }}
      />
      {!ready && <p className="video-loading-hint">正在加载视频画面…</p>}
    </div>
  );
});

export default VideoCanvas;
