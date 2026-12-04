import { useEffect, useRef, useState } from 'react';
import { call, isDesktop } from '../../api/tauriClient';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { PresetTooltip } from './PresetTooltip';

export function clockTime(seconds: number) {
  const ms = Math.max(0, Math.round(seconds * 1000));
  const hours = Math.floor(ms / 3600000);
  const mins = String(Math.floor(ms / 60000) % 60).padStart(2, '0');
  const secs = String(Math.floor(ms / 1000) % 60).padStart(2, '0');
  const frac = String(ms % 1000).padStart(3, '0');
  return (hours > 0 ? String(hours).padStart(2, '0') + ':' : '') + `${mins}:${secs}.${frac}`;
}

const ZOOM_LEVELS = [1, 2, 4, 8, 16];

export default function VideoTimeline({
  position,
  duration,
  fps,
  seek,
  active,
  source,
  fileName = '',
}: {
  position: number;
  duration: number;
  fps: number;
  seek: (n: number) => void;
  active: boolean;
  source: string;
  fileName?: string;
}) {
  const [zoom, setZoom] = useState(1);
  const [frames, setFrames] = useState<{ time: number; url: string }[]>([]);
  const [hoverX, setHoverX] = useState<number | null>(null);
  const [hoverTime, setHoverTime] = useState(0);
  const stripRef = useRef<HTMLDivElement>(null);

  const span = duration ? duration / zoom : 0;
  const start = span ? Math.min(Math.max(0, duration - span), Math.floor(position / span) * span) : 0;

  useEffect(() => {
    setFrames([]);
    if (!active || !duration || !source) return;
    const count = 8;
    const times = Array.from({ length: count }, (_, i) =>
      Math.min(Math.max(0, duration - 0.01), start + (i * span) / count),
    );
    let keep = true;
    const urls: string[] = [];
    const thumbnailVideo = document.createElement('video');

    function extractViaVideoElement() {
      thumbnailVideo.muted = true;
      thumbnailVideo.crossOrigin = 'anonymous';
      let retriedWithoutCors = false;
      const canvas = document.createElement('canvas');
      canvas.height = 54;
      let index = 0;
      const stopVideo = () => {
        thumbnailVideo.onseeked = null;
        thumbnailVideo.onloadeddata = null;
        thumbnailVideo.onerror = null;
      };
      const next = () => {
        if (keep && index < times.length) thumbnailVideo.currentTime = times[index];
        else stopVideo();
      };
      thumbnailVideo.onloadeddata = next;
      thumbnailVideo.onseeked = () => {
        if (!keep) return;
        const vh = thumbnailVideo.videoHeight || 1;
        const vw = thumbnailVideo.videoWidth || 1;
        canvas.width = Math.max(1, Math.round((54 * vw) / vh));
        try {
          canvas.getContext('2d')?.drawImage(thumbnailVideo, 0, 0, canvas.width, 54);
          const frame = { time: times[index++], url: canvas.toDataURL('image/png') };
          setFrames((items) => [...items, frame]);
        } catch {
          // Canvas tainted without CORS or unreadable frame: stop extracting gracefully.
          stopVideo();
          return;
        }
        next();
      };
      thumbnailVideo.onerror = () => {
        if (!keep) return;
        if (!retriedWithoutCors) {
          retriedWithoutCors = true;
          thumbnailVideo.crossOrigin = null;
          thumbnailVideo.removeAttribute('crossorigin');
          thumbnailVideo.src = source;
          thumbnailVideo.load();
          return;
        }
        stopVideo();
      };
      thumbnailVideo.src = source;
    }

    async function thumbnails() {
      if (isDesktop()) {
        try {
          const items = await call('video_request_filmstrip', { times, height: 54 });
          if (keep && items.length > 0) {
            setFrames(
              items.map(([time, bytes]) => {
                const url = URL.createObjectURL(
                  new Blob([new Uint8Array(bytes)], { type: 'image/png' }),
                );
                urls.push(url);
                return { time, url };
              }),
            );
            return;
          }
        } catch {
          // FFmpeg unavailable: fall back seamlessly to native WebView2 video element extraction.
        }
      }
      if (keep) extractViaVideoElement();
    }

    const id = window.setTimeout(() => {
      void thumbnails();
    }, 120);
    return () => {
      keep = false;
      window.clearTimeout(id);
      urls.forEach((url) => URL.revokeObjectURL(url));
      if (thumbnailVideo.hasAttribute('src')) {
        thumbnailVideo.onseeked = null;
        thumbnailVideo.onloadeddata = null;
        thumbnailVideo.onerror = null;
        thumbnailVideo.removeAttribute('src');
        thumbnailVideo.load();
      }
    };
  }, [active, duration, start, span, source]);

  function timeFromPointer(clientX: number): { ratio: number; target: number } {
    const rect = stripRef.current?.getBoundingClientRect();
    if (!rect || !rect.width || !span) return { ratio: 0, target: 0 };
    const ratio = Math.min(1, Math.max(0, (clientX - rect.left) / rect.width));
    return { ratio, target: Math.min(duration, Math.max(0, start + ratio * span)) };
  }

  function stepZoom(delta: number) {
    const idx = ZOOM_LEVELS.indexOf(zoom);
    const nextIdx = Math.min(ZOOM_LEVELS.length - 1, Math.max(0, (idx < 0 ? 0 : idx) + delta));
    setZoom(ZOOM_LEVELS[nextIdx]);
  }

  const ticks = Array.from({ length: 6 }, (_, i) => start + (i * span) / 5);
  const playheadPercent = Math.min(99.8, Math.max(0, ((position - start) / (span || 1)) * 100));

  return (
    <div className="video-timeline">
      <div className="timeline-header">
        <output className="timecode">
          {clockTime(position)} / {clockTime(duration)}
        </output>
        <div className="timeline-zoom-actions">
          <PresetTooltip text="缩小时间轴" placement="top">
            <button
              className="icon"
              aria-label="缩小时间轴"
              disabled={!duration || zoom <= 1}
              onClick={() => stepZoom(-1)}
            >
              <MaterialIcon name="zoom_out" size={18} />
            </button>
          </PresetTooltip>
          <select
            aria-label="时间轴缩放"
            disabled={!duration}
            value={zoom}
            onChange={(e) => setZoom(Number(e.target.value))}
          >
            {ZOOM_LEVELS.map((n) => (
              <option value={n} key={n}>
                {n}×
              </option>
            ))}
          </select>
          <PresetTooltip text="放大时间轴" placement="top">
            <button
              className="icon"
              aria-label="放大时间轴"
              disabled={!duration || zoom >= 16}
              onClick={() => stepZoom(1)}
            >
              <MaterialIcon name="zoom_in" size={18} />
            </button>
          </PresetTooltip>
          <PresetTooltip text="查看完整时间轴" placement="top">
            <button
              className="icon"
              aria-label="查看完整时间轴"
              disabled={!duration || zoom === 1}
              onClick={() => setZoom(1)}
            >
              <MaterialIcon name="fit_screen" size={18} />
            </button>
          </PresetTooltip>
        </div>
      </div>

      <div className="timeline-ruler" aria-hidden="true">
        {ticks.map((t, i) => (
          <span key={i} className="timecode">
            {clockTime(t).split('.')[0]}
          </span>
        ))}
      </div>

      <div
        ref={stripRef}
        className="filmstrip"
        onPointerMove={(e) => {
          const { ratio, target } = timeFromPointer(e.clientX);
          setHoverX(ratio * 100);
          setHoverTime(target);
          if (e.buttons === 1 && duration) seek(target);
        }}
        onPointerDown={(e) => {
          if (!duration) return;
          e.currentTarget.setPointerCapture(e.pointerId);
          seek(timeFromPointer(e.clientX).target);
        }}
        onPointerLeave={() => setHoverX(null)}
      >
        {fileName && <span className="filmstrip-label">{fileName}</span>}
        {frames.map((f) => (
          <button
            key={f.time}
            type="button"
            aria-label={'跳转至 ' + clockTime(f.time)}
            onClick={() => seek(f.time)}
          >
            <img alt="" src={f.url} />
          </button>
        ))}
        {hoverX !== null && duration > 0 && (
          <>
            <i className="hoverhead" style={{ left: `${hoverX}%` }} />
            <span className="hover-time-pill timecode" style={{ left: `${Math.min(92, Math.max(8, hoverX))}%` }}>
              {clockTime(hoverTime)}
            </span>
          </>
        )}
        <i className="playhead" style={{ left: `${playheadPercent}%` }} />
      </div>

      <input
        className="timeline-scrubber"
        aria-label="拖动时间轴"
        type="range"
        min={0}
        max={duration}
        step={1 / (fps || 30)}
        disabled={!duration}
        value={position}
        onChange={(e) => seek(Number(e.target.value))}
      />
      <small className="timeline-hint">
        点击或拖动定位 · 滚轮缩放画面 · 双击或 Space 播放/暂停 · ← / → 逐帧
      </small>
    </div>
  );
}
