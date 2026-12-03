import { useState } from 'react';
import { Cast, Clapperboard, Palette, Search, Video, Blocks } from 'lucide-react';
import { call } from '../../api/tauriClient';
import { useLoad } from '../../shared/useLoad';
import PresetWorkspace from './PresetWorkspace';
import './presets.css';

const entries = {
  VideoPreview: ['Video preview', Clapperboard], AndroidRecording: ['Android recording', Video],
  AndroidScrcpy: ['Android mirroring', Cast], Colors: ['Color picker', Palette],
} as const;
export default function PresetFunctionsPage({selected, select, visible}: {
  selected: string; select: (id: string) => void; visible: boolean;
}) {
  const [presets] = useLoad('presets', () => call('list_presets'), []);
  const [query, setQuery] = useState('');
  const current = presets.find(p => p.tool_id === selected) ?? presets[0];
  const items = presets.map(p => {
    const [name, Icon] = entries[p.component_key as keyof typeof entries] ?? [p.component_key, Blocks];
    return { p, name, Icon };
  }).filter(({name, p}) => (name + ' ' + p.component_key).toLowerCase().includes(query.trim().toLowerCase()));
  return <section className="page" hidden={!visible}><header className="page-heading"><h1>Presets</h1></header>
    <div className="scripts-grid"><aside className="glass-surface script-list"><header><h2>Preset library <small>{presets.length}</small></h2>
      <label className="search"><Search size={16}/><input aria-label="Search presets" type="search" value={query} onChange={e => setQuery(e.target.value)}/></label></header>
      <div className="library-items">{items.map(({p, name, Icon}) => <button key={p.tool_id} className={'script-item ' + (current === p ? 'selected' : '')}
        aria-pressed={current === p} onClick={() => select(p.tool_id)}><Icon/>{name}</button>)}
        {!items.length && <p className="empty">No matching presets.</p>}</div></aside>
      <PresetWorkspace presets={presets} selected={visible ? current?.tool_id ?? '' : ''}/>
    </div></section>;
}
