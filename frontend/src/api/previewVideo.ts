import type { Commands } from './commands';
import type { VideoState } from './types';
import { forgetVideo } from './browserVideos';
import { emitPreview } from './previewEvents';

const state: VideoState = {
  playlist: { playlist: [], selected: null },
  playback: { playing: false, position: 0, duration: null, fps: 30, volume: 1, rate: 1, resolution: null },
};
const playlist = state.playlist;
const changed = () => emitPreview({type: 'video_state_changed'});
function select(path: string | null) {
  playlist.selected = path;
  state.playback.playing = false;
  state.playback.position = playlist.playlist.find(entry => entry.path === path)?.position ?? 0;
}
function seek(seconds: number) {
  const entry = playlist.playlist.find(item => item.path === playlist.selected);
  if (entry) entry.position = state.playback.position = Math.max(0, seconds);
  changed();
}
export const previewVideo: Partial<Commands> = {
  video_get_state: async () => structuredClone(state),
  video_add_files: async ({files}) => {
    for (const path of files) if (!playlist.playlist.some(item => item.path === path)) {
      playlist.playlist.push({path, name: path.split(/[\\/]/).pop() || path, position: 0});
    }
    if (!playlist.selected) select(playlist.playlist[0]?.path ?? null);
    changed();
  },
  video_select: async ({index}) => { select(playlist.playlist[index].path); changed(); },
  video_remove: async ({index}) => {
    const [entry] = playlist.playlist.splice(index, 1);
    if (entry.path === playlist.selected) select((playlist.playlist[index] ?? playlist.playlist.at(-1))?.path ?? null);
    forgetVideo(entry.path); changed();
  },
  video_set_playback: async ({setting}) => { Object.assign(state.playback,setting); changed(); },
  video_seek: async ({seconds}) => seek(seconds),
  video_step: async ({frames}) => seek(state.playback.position + frames / state.playback.fps),
};
