import { TitleActions } from '../../shell/TitleActions';
import { useCallback, useEffect, useRef, useState } from 'react';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { open } from '@tauri-apps/plugin-dialog';
import { call, isDesktop, release, reportError, subscribe } from '../../api/tauriClient';
import { rememberVideos } from '../../api/browserVideos';
import { useLoad } from '../../shared/useLoad';
import type { PresetProps } from './PresetWorkspace';
import { PresetTooltip } from './PresetTooltip';
import VideoPlayer from './VideoPlayer';
import { clockTime } from './VideoTimeline';

const VIDEO_EXTENSIONS = ['mp4', 'm4v', 'mov', 'mkv', 'avi', 'webm', 'ts'];

export default function VideoPreviewWorkspace({ active }: PresetProps) {
  const [state, refresh] = useLoad('video', () => call('video_get_state'), null);
  const [drawer, setDrawer] = useState(false);
  const fileInput = useRef<HTMLInputElement>(null);
  const save = useRef<() => Promise<void>>(async () => {});
  const registerSave = useCallback((handler: () => Promise<void>) => {
    save.current = handler;
  }, []);

  useEffect(() => release(subscribe('video://state', refresh)), [refresh]);

  const pick = useCallback(async () => {
    if (!isDesktop()) {
      fileInput.current?.click();
      return;
    }
    const files = await open({
      multiple: true,
      filters: [{ name: '视频文件', extensions: VIDEO_EXTENSIONS }],
    });
    const list = Array.isArray(files) ? files : files ? [files] : [];
    if (list.length) await call('video_add_files', { files: list });
  }, []);

  useEffect(() => {
    if (!active) return;
    function onKey(e: KeyboardEvent) {
      if ((e.ctrlKey || e.metaKey) && !e.altKey && !e.shiftKey && e.key.toLowerCase() === 'o') {
        e.preventDefault();
        pick().catch(reportError);
      }
    }
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [active, pick]);

  const playlist = state?.playlist;
  const selectedEntry = playlist?.playlist.find((item) => item.path === playlist.selected);

  return (
    <div className="video-workspace">
      <TitleActions active={active}>
        <PresetTooltip text="打开本地视频文件 (Ctrl+O)" placement="bottom">
          <button className="primary" onClick={() => pick().catch(reportError)}>
            <MaterialIcon name="folder_open" size={18} />
            打开视频
          </button>
        </PresetTooltip>
        <PresetTooltip text="展开或收起播放列表" placement="bottom">
          <button
            className={drawer ? 'tonal-active' : undefined}
            aria-expanded={drawer}
            onClick={() => setDrawer((openState) => !openState)}
          >
            <MaterialIcon name="playlist_play" size={18} />
            播放列表（{playlist?.playlist.length ?? 0}）
          </button>
        </PresetTooltip>
        <span className="video-title-name">{selectedEntry?.name ?? '视频预览'}</span>
      </TitleActions>

      <input
        hidden
        ref={fileInput}
        type="file"
        multiple
        accept="video/*,.mkv,.ts,.mts"
        onChange={(e) => {
          const files = rememberVideos(Array.from(e.target.files || []));
          e.target.value = '';
          if (files.length) call('video_add_files', { files }).catch(reportError);
        }}
      />

      <div className="video-body">
        {drawer && (
          <aside className="playlist-drawer glass-surface" aria-label="视频播放列表">
            <header className="playlist-drawer-header">
              <strong>播放列表（{playlist?.playlist.length ?? 0}）</strong>
              <PresetTooltip text="关闭播放列表" placement="bottom">
                <button
                  className="icon"
                  aria-label="关闭播放列表"
                  onClick={() => setDrawer(false)}
                >
                  <MaterialIcon name="close" size={18} />
                </button>
              </PresetTooltip>
            </header>
            <button
              className="playlist-add-btn"
              onClick={() => pick().catch(reportError)}
            >
              <MaterialIcon name="folder_open" size={17} />
              添加视频
            </button>
            <div className="playlist">
              {playlist?.playlist.length ? (
                playlist.playlist.map((entry, index) => (
                  <div
                    className={`playlist-row${entry.path === playlist.selected ? ' is-selected' : ''}`}
                    key={entry.path}
                  >
                    <button
                      className="playlist-select-btn"
                      aria-pressed={entry.path === playlist.selected}
                      onClick={() =>
                        save
                          .current()
                          .then(() => call('video_select', { index }))
                          .catch(reportError)
                      }
                    >
                      <span className="playlist-entry-name">{entry.name}</span>
                      <small className="timecode">{clockTime(entry.position)}</small>
                    </button>
                    <PresetTooltip text="移出列表" placement="top">
                      <button
                        className="icon playlist-remove-btn"
                        aria-label={'移出列表 ' + entry.name}
                        onClick={() =>
                          save
                            .current()
                            .then(() => call('video_remove', { index }))
                            .catch(reportError)
                        }
                      >
                        <MaterialIcon name="delete_outline" size={17} />
                      </button>
                    </PresetTooltip>
                  </div>
                ))
              ) : (
                <p className="playlist-empty">打开或拖入视频以添加到列表</p>
              )}
            </div>
          </aside>
        )}

        {playlist?.selected && state ? (
          <VideoPlayer
            key={playlist.selected}
            path={playlist.selected}
            fileName={selectedEntry?.name ?? ''}
            playback={state.playback}
            active={active}
            registerSave={registerSave}
          />
        ) : (
          <div className="empty-video empty-panel">
            <MaterialIcon name="video_library" size={44} />
            <p>拖入视频，或点击文件夹图标打开</p>
            <button className="primary" onClick={() => pick().catch(reportError)}>
              <MaterialIcon name="folder_open" size={17} />
              打开视频
            </button>
          </div>
        )}
      </div>
    </div>
  );
}
