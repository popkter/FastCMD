import type { PresetDescriptor } from '../../api/types';
import { GlassSurface } from '../../shared/GlassSurface';
export default function PresetView({descriptor}: {descriptor: PresetDescriptor}) {
  return <GlassSurface className="settings-panel"><h2>{descriptor.component_key.replace(/([a-z])([A-Z])/g, '$1 $2')}</h2>
    <p className="muted">This preset’s controls are planned for Step 6b.</p></GlassSurface>;
}
