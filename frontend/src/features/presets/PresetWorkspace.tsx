import { lazy, Suspense, useEffect, useState, type ComponentType, type LazyExoticComponent } from 'react';
import type { PresetDescriptor } from '../../api/types';

export interface PresetProps { descriptor: PresetDescriptor; active: boolean }
const views: Record<string, LazyExoticComponent<ComponentType<PresetProps>>> = {
  VideoPreview: lazy(() => import('./VideoPreviewWorkspace')),
  AndroidRecording: lazy(() => import('./RecordingWorkspace')),
  AndroidScrcpy: lazy(() => import('./ScrcpyWorkspace')),
  Colors: lazy(() => import('./ColorPickerWorkspace')),
};

export default function PresetWorkspace({ presets, selected }: { presets: PresetDescriptor[]; selected: string }) {
  const [visited, setVisited] = useState<Set<string>>(() => new Set());
  useEffect(() => {
    if (presets.some(p => p.tool_id === selected && p.keep_alive)) {
      setVisited(ids => ids.has(selected) ? ids : new Set([...ids, selected]));
    }
  }, [selected, presets]);
  return <div className="preset-content">{presets.map(descriptor => {
    const active = descriptor.tool_id === selected;
    if (!active && !(descriptor.keep_alive && visited.has(descriptor.tool_id))) return null;
    const View = views[descriptor.component_key];
    return <section key={descriptor.tool_id} hidden={!active} className="glass-surface feature-panel">
      <Suspense fallback={<p role="status">Loading workspace…</p>}>
        {View ? <View descriptor={descriptor} active={active}/> : <p>Unknown preset: {descriptor.component_key}</p>}
      </Suspense>
    </section>;
  })}</div>;
}
