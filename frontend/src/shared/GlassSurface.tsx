import type { HTMLAttributes } from 'react';
export function GlassSurface({ className = '', ...props }: HTMLAttributes<HTMLDivElement>) {
  return <div className={'glass-surface ' + className} {...props} />;
}
