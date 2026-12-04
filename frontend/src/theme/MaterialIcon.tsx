import type { CSSProperties } from 'react';

const fallback: Record<string,string> = {close:'×',add:'+',search:'⌕',expand_more:'⌄',expand_less:'⌃',chevron_right:'›',play_arrow:'▶',stop:'■'};

export function MaterialIcon({name, size = 20}: {name: string; size?: number}) {
  return <span aria-hidden="true" className="material-icon" style={{'--icon-size': size + 'px'} as CSSProperties}>{document.fonts ? name : fallback[name] ?? '▫'}</span>;
}
