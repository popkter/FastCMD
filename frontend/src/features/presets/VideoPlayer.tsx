import { TitleActions } from '../../shell/TitleActions';
import { useEffect, useRef, useState } from 'react';
import { convertFileSrc } from '@tauri-apps/api/core';
import { call, describeError, isDesktop, reportError } from '../../api/tauriClient';
import { browserVideoUrl } from '../../api/browserVideos';
import type { PlaybackSetting, PlaybackState } from '../../api/types';
import VideoCanvas from './VideoCanvas';
import VideoToolbar from './VideoToolbar';
import VideoTimeline from './VideoTimeline';

export default function VideoPlayer({path, playback, active, registerSave}: {
  path: string; playback: PlaybackState; active: boolean; registerSave: (save: () => Promise<void>) => void;
}) {
  const media = useRef<HTMLVideoElement>(null);
  const resume = useRef(playback.position);
  const saved = useRef(playback.position);
  const [source, setSource] = useState('');
  const [time, setTime] = useState(playback.position);
  const [duration, setDuration] = useState(0);
  const [ready, setReady] = useState(false);
  const [error, setError] = useState('');
  const [proxy, setProxy] = useState(false);
  const [preparing, setPreparing] = useState(false);
  useEffect(() => {
    let alive = true;
    if (isDesktop()) {
      call('video_open_source').then(file => { if (alive) setSource(convertFileSrc(file)); }).catch(e => { if (alive) setError(describeError(e)); });
      call('video_probe').catch(e => { if (alive) reportError(e); });
    } else setSource(browserVideoUrl(path));
    return () => { alive = false; };
  }, [path]);
  async function save() {
    const video = media.current;
    if (!video || !ready || video.currentTime === saved.current) return;
    const seconds = video.currentTime;
    saved.current = seconds;
    try { await call('video_seek',{seconds}); } catch (e) { saved.current = -1; throw e; }
  }
  useEffect(() => {
    registerSave(save);
    return () => registerSave(async () => {});
  }, [ready, registerSave]);
  useEffect(() => {
    const video = media.current;
    if (!video || !ready) return;
    let current = true;
    video.volume = playback.volume;
    video.playbackRate = playback.rate;
    if (active && playback.playing) {
      video.play().catch(e => { if (current && e.name !== 'AbortError') {
        reportError(e); call('video_set_playback',{setting:{playing:false}}).catch(reportError);
      } });
    } else video.pause();
    if (!active && playback.playing) {
      save().then(() => call('video_set_playback',{setting:{playing:false}})).catch(reportError);
    }
    return () => { current = false; };
  }, [active, ready, playback.playing, playback.volume, playback.rate]);
  async function setting(setting: PlaybackSetting) {
    if ('playing' in setting && !setting.playing) await save();
    await call('video_set_playback',{setting});
  }
  function seek(seconds: number) {
    const video = media.current;
    if (video && ready) { video.currentTime = Math.min(duration,Math.max(0,seconds)); setTime(video.currentTime); }
  }
  async function step(frames: number) {
    media.current?.pause();
    await setting({playing:false});
    await call('video_step',{frames});
    const snapshot = await call('video_get_state');
    if (snapshot.playlist.selected === path) seek(snapshot.playback.position);
  }
  const stepRef = useRef(step); stepRef.current = step;
  useEffect(() => {
    if (!active || !ready) return;
    function key(e: KeyboardEvent) {
      if (e.altKey || e.ctrlKey || e.metaKey || (e.target instanceof Element && e.target.closest('input,select,textarea,dialog,[contenteditable=true]'))) return;
      if (e.key !== 'ArrowLeft' && e.key !== 'ArrowRight') return;
      e.preventDefault(); stepRef.current(e.key === 'ArrowRight' ? 1 : -1).catch(reportError);
    }
    window.addEventListener('keydown',key); return () => window.removeEventListener('keydown',key);
  }, [active, ready]);
  async function prepareProxy() {
    setPreparing(true);
    try {
      const file = await call('video_prepare_proxy',{height:playback.resolution ?? 720});
      resume.current = time; setReady(false); setProxy(true); setError(''); setSource(convertFileSrc(file));
    } catch (e) { setError(describeError(e)); } finally { setPreparing(false); }
  }
  return <><video hidden ref={media} src={source || undefined} crossOrigin="anonymous" preload="auto"
    onLoadedMetadata={e => { const v=e.currentTarget; setDuration(Number.isFinite(v.duration) ? v.duration : 0); v.currentTime = resume.current; }}
    onLoadedData={() => setReady(true)} onTimeUpdate={e => {
      const v = e.currentTarget; setTime(v.currentTime);
      if (!v.paused && Math.abs(saved.current-v.currentTime) >= 2) save().catch(reportError);
    }} onSeeked={() => save().catch(reportError)}
    onEnded={() => setting({playing:false}).catch(reportError)}
    onError={() => { setReady(false); setError('无法播放此视频。'); }}/>
    <VideoCanvas media={media} ready={ready} playing={playback.playing} resolution={playback.resolution} active={active}/>
    {error && <p role="status">{error} {isDesktop() && !proxy && <button disabled={preparing} onClick={prepareProxy}>
      {preparing ? '正在生成…' : '生成视频代理'}</button>}</p>}{proxy && <small>正在播放无声代理视频</small>}
    <TitleActions active={active}><VideoToolbar playback={playback} ready={ready} step={n => step(n).catch(reportError)} setting={s => setting(s).catch(reportError)}/></TitleActions>
    <VideoTimeline source={source} position={time} duration={duration || playback.duration || 0} fps={playback.fps} seek={seek} active={active}/>
  </>;
}
