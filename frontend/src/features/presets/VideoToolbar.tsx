import { MaterialIcon } from '../../theme/MaterialIcon';
import type { PlaybackSetting, PlaybackState } from '../../api/types';
import { PresetTooltip } from './PresetTooltip';

export default function VideoToolbar({
  playback,
  setting,
  step,
  ready,
}: {
  playback: PlaybackState;
  setting: (s: PlaybackSetting) => void;
  step: (frames: number) => void;
  ready: boolean;
}) {
  return (
    <div className="video-tools">
      <PresetTooltip text="上一帧 (←)" placement="top">
        <button
          className="icon"
          aria-label="上一帧"
          disabled={!ready}
          onClick={() => step(-1)}
        >
          <MaterialIcon name="skip_previous" size={20} />
        </button>
      </PresetTooltip>
      <PresetTooltip text={playback.playing ? '暂停 (Space)' : '播放 (Space)'} placement="top">
        <button
          className="primary video-play-btn"
          disabled={!ready}
          onClick={() => setting({ playing: !playback.playing })}
        >
          <MaterialIcon name={playback.playing ? 'pause' : 'play_arrow'} size={20} />
          {playback.playing ? '暂停' : '播放'}
        </button>
      </PresetTooltip>
      <PresetTooltip text="下一帧 (→)" placement="top">
        <button
          className="icon"
          aria-label="下一帧"
          disabled={!ready}
          onClick={() => step(1)}
        >
          <MaterialIcon name="skip_next" size={20} />
        </button>
      </PresetTooltip>

      <label className="video-inline-control">
        <span>倍速</span>
        <select
          aria-label="倍速"
          disabled={!ready}
          value={playback.rate}
          onChange={(e) => setting({ rate: Number(e.target.value) })}
        >
          {[0.25, 0.5, 1, 1.5, 2, 4].map((n) => (
            <option key={n} value={n}>
              {n}×
            </option>
          ))}
        </select>
      </label>

      <label className="video-inline-control">
        <span>分辨率</span>
        <select
          aria-label="分辨率"
          disabled={!ready}
          value={playback.resolution ?? ''}
          onChange={(e) => setting({ resolution: Number(e.target.value) || null })}
        >
          <option value="">原生</option>
          {[360, 480, 720, 1080, 2160].map((n) => (
            <option value={n} key={n}>
              {n}p
            </option>
          ))}
        </select>
      </label>

      <div className="video-volume-group">
        <PresetTooltip text={playback.volume > 0 ? '静音' : '开启声音'} placement="top">
          <button
            className="icon"
            aria-label={playback.volume > 0 ? '静音' : '开启声音'}
            disabled={!ready}
            onClick={() => setting({ volume: playback.volume > 0 ? 0 : 0.8 })}
          >
            <MaterialIcon name={playback.volume > 0 ? 'volume_up' : 'volume_off'} size={18} />
          </button>
        </PresetTooltip>
        <input
          aria-label="音量"
          type="range"
          min="0"
          max="1"
          step="0.01"
          value={playback.volume}
          onChange={(e) => setting({ volume: Number(e.target.value) })}
        />
      </div>
    </div>
  );
}
