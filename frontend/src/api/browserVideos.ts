// File objects stay within the browser session. The desktop runtime owns its playlist.
const sources = new Map<string, string>();
export function rememberVideos(files: File[]) {
  return files.map(file => {
    const id = [file.size, file.lastModified, file.name].join('/');
    if (!sources.has(id)) sources.set(id, URL.createObjectURL(file));
    return id;
  });
}
export const browserVideoUrl = (id: string) => sources.get(id) ?? '';
export function forgetVideo(id: string) {
  const url = sources.get(id);
  if (url) URL.revokeObjectURL(url);
  sources.delete(id);
}
