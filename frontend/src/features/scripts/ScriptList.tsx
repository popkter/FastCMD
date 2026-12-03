import { useState } from 'react';
import { ChevronRight, Code2, FileTerminal, GripVertical, Search } from 'lucide-react';
import type { ToolDefinition, ToolSortMode } from '../../api/types';
import { executors } from './scriptModel';

interface Props {
  tools: ToolDefinition[]; selected?: string; query: string; mode: ToolSortMode;
  kind: string; filter: (kind: string) => void;
  search: (query: string) => void; sort: (mode: ToolSortMode) => void;
  select: (id: string) => void; reorder: (from: string, to: string) => void;
}
export function ScriptList(p: Props) {
  const [target, setTarget] = useState('');
  const canDrag = !p.kind && !p.query;
  const hit = (x: number, y: number) => document.elementFromPoint(x, y)?.closest<HTMLElement>('[data-script-id]')?.dataset.scriptId;
  return <aside className="script-list glass-surface">
    <header><h2>Script library <small>{p.tools.length}</small></h2>
      <div className="search"><Search size={16}/><input id="script-search" aria-label="Search scripts" placeholder="Search scripts…" type="search" value={p.query} onChange={e => p.search(e.target.value)}/><kbd>Ctrl F</kbd></div>
      <div className="filters"><select aria-label="Filter by runtime" value={p.kind} onChange={e => p.filter(e.target.value)}>
        <option value="">All runtimes</option>{executors.map(k => <option key={k}>{k}</option>)}</select>
        <select aria-label="Sort scripts" value={p.mode} onChange={e => p.sort(e.target.value as ToolSortMode)}>
          <option value="added_time">Date added</option><option value="name">Name</option><option value="usage">Most used</option><option value="custom">Custom order</option></select></div></header>
    <div className="library-items">{p.tools.map((tool, index) => <div key={tool.id} data-script-id={tool.id}
      className={'library-row' + (target === tool.id ? ' drop-target' : '')}>
      {canDrag && <button className="grip" aria-label={'Reorder ' + tool.title} title="Drag to reorder, or use the up and down arrows"
        onPointerDown={e => { if (e.button === 0) e.currentTarget.setPointerCapture(e.pointerId); }}
        onPointerMove={e => { if (e.currentTarget.hasPointerCapture(e.pointerId)) setTarget(hit(e.clientX, e.clientY) ?? ''); }}
        onLostPointerCapture={() => setTarget('')}
        onPointerUp={e => {
          if (!e.currentTarget.hasPointerCapture(e.pointerId)) return;
          const to = hit(e.clientX, e.clientY);
          e.currentTarget.releasePointerCapture(e.pointerId);
          if (to && to !== tool.id) p.reorder(tool.id, to);
        }}
        onKeyDown={e => {
          if (e.key !== 'ArrowUp' && e.key !== 'ArrowDown') return;
          e.preventDefault();
          const neighbor = p.tools[index + (e.key === 'ArrowUp' ? -1 : 1)];
          if (neighbor) p.reorder(tool.id, neighbor.id);
        }}><GripVertical size={13}/></button>}
      <button className={'script-item ' + (p.selected === tool.id ? 'selected' : '')} onClick={() => p.select(tool.id)}>
        <span className={'runtime-icon ' + tool.executor.kind}>{tool.executor.kind === 'python' ? <Code2/> : <FileTerminal/>}</span>
        <span className="item-text"><strong>{tool.title}</strong><small>{tool.executor.kind}</small></span><ChevronRight size={14} className="push"/>
      </button>
    </div>)}{!p.tools.length && <p className="empty">No matching scripts</p>}</div>
  </aside>;
}
