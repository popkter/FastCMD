import type { CSSProperties } from 'react';
import { MATERIAL_ICON_ALIASES, MATERIAL_ICON_PATHS, SUPPORTED_MATERIAL_ICONS } from './materialIconPaths';

export { SUPPORTED_MATERIAL_ICONS };

export interface MaterialIconProps {
  name: string;
  size?: number;
  className?: string;
  style?: CSSProperties;
  spin?: boolean;
}

export function resolveMaterialIcon(name: string): string {
  const normalized = name.trim();
  if (!normalized) return 'terminal';
  if (normalized in MATERIAL_ICON_PATHS) return normalized;
  return MATERIAL_ICON_ALIASES[normalized] ?? normalized;
}

export function hasMaterialIcon(name: string): boolean {
  return resolveMaterialIcon(name) in MATERIAL_ICON_PATHS;
}

export function MaterialIcon({ name, size = 20, className, style, spin }: MaterialIconProps) {
  const resolved = resolveMaterialIcon(name);
  const paths = MATERIAL_ICON_PATHS[resolved];
  const classes = ['material-icon', spin ? 'material-icon-spin' : '', className ?? ''].filter(Boolean).join(' ');
  const mergedStyle = { '--icon-size': `${size}px`, ...style } as CSSProperties;

  if (paths) {
    const list = typeof paths === 'string' ? [paths] : paths;
    return (
      <span aria-hidden="true" className={classes} data-icon={resolved} style={mergedStyle}>
        <svg className="material-icon-svg" viewBox="0 0 24 24" width={size} height={size} fill="currentColor" focusable="false">
          {list.map((d, index) => <path key={index} d={d} />)}
        </svg>
      </span>
    );
  }

  return (
    <span aria-hidden="true" className={`${classes} material-icon-font`} data-icon={resolved} style={mergedStyle}>
      {resolved}
    </span>
  );
}
