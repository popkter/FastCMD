import { useEffect, useState } from 'react';
import { call, isDesktop, release, reportError } from '../api/tauriClient';
import { subscribeDrop } from '../api/desktop';
import { rememberVideos } from '../api/browserVideos';
const videoFile = /\.(mp4|m4v|mov|mkv|avi|webm|ts)$/i;
export function useVideoDrop(onVideo: (id: string) => void) {
  const [dragging, setDragging] = useState(false);
  useEffect(() => {
    async function add(paths: string[]) {
      const files = paths.filter(p => videoFile.test(p));
      if (!files.length) return;
      const target = (await call('list_presets')).find(p => p.supports_video_drop);
      if (!target) throw new Error('Video preview is unavailable.');
      await call('video_add_files', {files}); onVideo(target.tool_id);
    }
    if (isDesktop()) return release(subscribeDrop((active, paths) => {
      setDragging(active); if (paths) void add(paths).catch(reportError);
    }));
    let depth = 0;
    const enter = (e: DragEvent) => { if (e.dataTransfer?.types.includes('Files')) { e.preventDefault(); depth++; setDragging(true); } };
    const over = (e: DragEvent) => { if (e.dataTransfer?.types.includes('Files')) e.preventDefault(); };
    const leave = () => { depth = Math.max(0, depth - 1); if (!depth) setDragging(false); };
    const drop = (e: DragEvent) => {
      depth = 0; setDragging(false);
      if (!e.dataTransfer?.files.length) return;
      e.preventDefault(); void add(rememberVideos([...e.dataTransfer.files].filter(file => videoFile.test(file.name)))).catch(reportError);
    };
    window.addEventListener('dragenter', enter); window.addEventListener('dragover', over);
    window.addEventListener('dragleave', leave); window.addEventListener('drop', drop);
    return () => { window.removeEventListener('dragenter', enter); window.removeEventListener('dragover', over);
      window.removeEventListener('dragleave', leave); window.removeEventListener('drop', drop); };
  }, [onVideo]);
  return dragging;
}
