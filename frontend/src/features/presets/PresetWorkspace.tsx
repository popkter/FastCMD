import { lazy, Suspense } from 'react';
import { Blocks } from 'lucide-react';
import { call } from '../../api/tauriClient';
import type { PresetDescriptor } from '../../api/types';
import { useLoad } from '../../shared/useLoad';

// Step 6b can register a dedicated lazy component for each component_key.
const PresetView = lazy(() => import('./PresetView'));
export default function PresetWorkspace({selected, select}: {selected: string; select: (id: string) => void}) {
  const [presets] = useLoad<PresetDescriptor[]>('presets', () => call('list_presets'), []);
  const current = presets.find(p => p.tool_id === selected) ?? presets[0];
  return <section className="page"><header className="page-heading"><h1>Presets</h1></header>
    <div className="actions wrap">{presets.map(p => <button key={p.tool_id} aria-pressed={p === current}
      onClick={() => select(p.tool_id)}><Blocks/>{p.component_key.replace(/([a-z])([A-Z])/g, '$1 $2')}</button>)}</div>
    {current && <Suspense fallback={null}><PresetView descriptor={current}/></Suspense>}</section>;
}
