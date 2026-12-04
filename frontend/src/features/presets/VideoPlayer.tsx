import { useCallback, useEffect, useRef, useState } from 'react';
import { convertFileSrc } from '@tauri-apps/api/core';
import { call, describeError, isDesktop, reportError } from '../../api/tauriClient';
import { browserVideoUrl } from '../../api/browserVideos';
import type { PlaybackSetting, PlaybackState } from '../../api/types';
import VideoCanvas, { type VideoCanvasHandle } from './VideoCanvas';
import VideoToolbar from './VideoToolbar';
import VideoTimeline from './VideoTimeline';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { PresetTooltip } from './PresetTooltip';

function cleanHostPath(raw: string): string {
  if (raw.startsWith('\\\\?\\UNC\\')) return '\\\\' + raw.slice(8);
  if (raw.startsWith('\\\\?\\')) return raw.slice(4);
  return raw;
}

export default function VideoPlayer({
  path,
  fileName,
  playback,
  active,
  registerSave,
}: {
  path: string;
  fileName: string;
  playback: PlaybackState;
  active: boolean;
  registerSave: (save: () => Promise<void>) => void;
}) {
  const media = useRef<HTMLVideoElement>(null);
  const canvasRef = useRef<VideoCanvasHandle>(null);
  const resume = useRef(playback.position);
  const saved = useRef(playback.position);
  const [source, setSource] = useState('');
  const [useCors, setUseCors] = useState(true);
  const [time, setTime] = useState(playback.position);
  const [duration, setDuration] = useState(0);
  const [ready, setReady] = useState(false);
  const [error, setError] = useState('');
  const [proxy, setProxy] = useState(false);
  const [preparing, setPreparing] = useState(false);
  const [zoomPercent, setZoomPercent] = useState(100);
  const [toast, setToast] = useState<{ text: string; isError: boolean } | null>(null);
  const toastTimer = useRef<number | null>(null);

  const showToast = useCallback((text: string, isError = false) => {
    setToast({ text, isError });
    if (toastTimer.current !== null) window.clearTimeout(toastTimer.current);
    toastTimer.current = window.setTimeout(() => setToast(null), 2400);
  }, []);

  useEffect(() => {
    return () => {
      if (toastTimer.current !== null) window.clearTimeout(toastTimer.current);
    };
  }, []);

  useEffect(() => {
    let alive = true;
    setReady(false);
    setError('');
    setProxy(false);
    setUseCors(true);
    if (isDesktop()) {
      call('video_open_source')
        .then((file) => {
          if (alive) setSource(convertFileSrc(cleanHostPath(file)));
        })
        .catch((e) => {
          if (alive) setError(describeError(e));
        });
      // Probe metadata in background for exact fps/duration; do not pop an error toast if ffprobe is absent.
      call('video_probe').catch(() => {});
    } else {
      setSource(browserVideoUrl(path));
    }
    return () => {
      alive = false;
    };
  }, [path]);

  const save = useCallback(async () => {
    const video = media.current;
    if (!video || !ready || video.currentTime === saved.current) return;
    const seconds = video.currentTime;
    saved.current = seconds;
    try {
      await call('video_seek', { seconds });
    } catch (e) {
      saved.current = -1;
      throw e;
    }
  }, [ready]);

  useEffect(() => {
    registerSave(save);
    return () => registerSave(async () => {});
  }, [save, registerSave]);

  useEffect(() => {
    const video = media.current;
    if (!video || !ready) return;
    let current = true;
    video.volume = playback.volume;
    video.playbackRate = playback.rate;
    if (active && playback.playing) {
      video.play().catch((e) => {
        if (current && e.name !== 'AbortError') {
          reportError(e);
          call('video_set_playback', { setting: { playing: false } }).catch(reportError);
        }
      });
    } else {
      video.pause();
    }
    if (!active && playback.playing) {
      save()
        .then(() => call('video_set_playback', { setting: { playing: false } }))
        .catch(reportError);
    }
    return () => {
      current = false;
    };
  }, [active, ready, playback.playing, playback.volume, playback.rate, save]);

  const setting = useCallback(
    async (next: PlaybackSetting) => {
      if ('playing' in next && !next.playing) await save();
      await call('video_set_playback', { setting: next });
    },
    [save],
  );

  const effectiveDuration = duration || playback.duration || 0;

  const seek = useCallback(
    (seconds: number) => {
      const video = media.current;
      if (video && ready) {
        const clamped = Math.min(effectiveDuration || Infinity, Math.max(0, seconds));
        video.currentTime = clamped;
        setTime(video.currentTime);
      }
    },
    [ready, effectiveDuration],
  );

  const step = useCallback(
    async (frames: number) => {
      media.current?.pause();
      await setting({ playing: false });
      await call('video_step', { frames });
      const snapshot = await call('video_get_state');
      if (snapshot.playlist.selected === path) seek(snapshot.playback.position);
    },
    [path, seek, setting],
  );

  const stepRef = useRef(step);
  stepRef.current = step;
  const toggleRef = useRef(() => {
    setting({ playing: !playback.playing }).catch(reportError);
  });
  toggleRef.current = () => {
    setting({ playing: !playback.playing }).catch(reportError);
  };

  useEffect(() => {
    if (!active || !ready) return;
    function key(e: KeyboardEvent) {
      if (
        e.altKey ||
        e.ctrlKey ||
        e.metaKey ||
        (e.target instanceof Element &&
          e.target.closest('input,select,textarea,dialog,[contenteditable=true]'))
      ) {
        return;
      }
      if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') {
        e.preventDefault();
        stepRef.current(e.key === 'ArrowRight' ? 1 : -1).catch(reportError);
      } else if (e.key === ' ') {
        e.preventDefault();
        toggleRef.current();
      }
    }
    window.addEventListener('keydown', key);
    return () => window.removeEventListener('keydown', key);
  }, [active, ready]);

  async function prepareProxy() {
    setPreparing(true);
    try {
      const file = await call('video_prepare_proxy', { height: playback.resolution ?? 720 });
      resume.current = time;
      setReady(false);
      setProxy(true);
      setError('');
      setUseCors(true);
      setSource(convertFileSrc(cleanHostPath(file)));
    } catch (e) {
      setError(describeError(e));
    } finally {
      setPreparing(false);
    }
  }

  async function captureFrame() {
    if (!canvasRef.current) return;
    try {
      await canvasRef.current.copyScreenshot();
      showToast('截图已复制到剪贴板', false);
    } catch (e) {
      showToast(describeError(e) || '截图失败，请重试', true);
    }
  }

  return (
    <div className="video-player-layout">
      <video
        key={`${source}-${useCors ? 'cors' : 'nocors'}`}
        className="video-source-hidden"
        ref={media}
        src={source || undefined}
        crossOrigin={useCors ? 'anonymous' : undefined}
        preload="auto"
        playsInline
        onLoadedMetadata={(e) => {
          const v = e.currentTarget;
          setDuration(Number.isFinite(v.duration) ? v.duration : 0);
          v.currentTime = resume.current;
        }}
        onLoadedData={() => setReady(true)}
        onTimeUpdate={(e) => {
          const v = e.currentTarget;
          setTime(v.currentTime);
          if (!v.paused && Math.abs(saved.current - v.currentTime) >= 2) {
            save().catch(reportError);
          }
        }}
        onSeeked={() => save().catch(reportError)}
        onEnded={() => setting({ playing: false }).catch(reportError)}
        onError={() => {
          if (useCors && source) {
            setUseCors(false);
            return;
          }
          setReady(false);
          setError('无法直接解码此视频格式，可尝试生成兼容代理视频。');
        }}
      />

      <VideoCanvas
        ref={canvasRef}
        media={media}
        ready={ready}
        playing={playback.playing}
        resolution={playback.resolution}
        active={active}
        onZoomChange={setZoomPercent}
        onTogglePlayback={() => {
          if (ready) setting({ playing: !playback.playing }).catch(reportError);
        }}
      />

      <div className="video-controls-bar">
        <VideoToolbar
          playback={playback}
          ready={ready}
          step={(n) => step(n).catch(reportError)}
          setting={(s) => setting(s).catch(reportError)}
        />
        <span className="video-controls-divider" aria-hidden="true" />
        <PresetTooltip text="恢复完整画面；滚轮缩放，放大后拖动平移" placement="top">
          <button
            className="text-button video-aux-btn"
            disabled={!ready}
            onClick={() => canvasRef.current?.resetView()}
          >
            <MaterialIcon name="fit_screen" size={18} />
            {zoomPercent !== 100 ? `${zoomPercent}% · 复位` : '适应画面'}
          </button>
        </PresetTooltip>
        <PresetTooltip text="截取当前可见画面并复制到剪贴板" placement="top">
          <button
            className="text-button video-aux-btn"
            disabled={!ready}
            onClick={() => void captureFrame()}
          >
            <MaterialIcon name="photo_camera" size={18} />
            截图
          </button>
        </PresetTooltip>
      </div>

      {error && (
        <div role="status" className="video-status-banner is-error">
          <MaterialIcon name="error" size={18} />
          <span>{error}</span>
          {isDesktop() && !proxy && (
            <button disabled={preparing} onClick={prepareProxy}>
              {preparing ? '正在生成…' : '生成视频代理'}
            </button>
          )}
        </div>
      )}

      {proxy && <small className="video-proxy-badge">正在播放无声兼容代理视频</small>}

      <VideoTimeline
        source={source}
        fileName={fileName}
        position={time}
        duration={effectiveDuration}
        fps={playback.fps}
        seek={seek}
        active={active}
      />

      {toast && (
        <div role="status" className={`preset-floating-toast${toast.isError ? ' is-error' : ''}`}>
          <MaterialIcon name={toast.isError ? 'error' : 'check_circle'} size={20} />
          <span>{toast.text}</span>
        </div>
      )}
    </div>
  );
}
