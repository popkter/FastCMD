import { useState } from 'react';
import type { ToolDefinition, ToolSortMode } from '../../api/types';
import { Tooltip } from '../../shared/Tooltip';
import { MaterialIcon } from '../../theme/MaterialIcon';

interface Props {
  tools: ToolDefinition[]; selected?: string; query: string; mode: ToolSortMode;
  kind: string; filter: (kind: string) => void;
  search: (query: string) => void; sort: (mode: ToolSortMode) => void;
  select: (id: string) => void; reorder: (from: string, to: string) => void;
  quickRun: (id: string) => void; openCard: (id: string) => void;
}

const sortLabels: Record<ToolSortMode, string> = {
  name: '按名称排序',
  usage: '按使用次数排序',
  added_time: '按添加时间排序',
  custom: '自定义排序',
};

export function ScriptList(p: Props) {
  const [target, setTarget] = useState('');
  const canDrag = !p.kind && !p.query;
  return <aside className="script-list glass-surface">
    <header><div className="search"><MaterialIcon name="search" size={18}/>
      <input id="script-search" type="search" aria-label="搜索脚本" placeholder="搜索名称、说明或标签..." value={p.query} onChange={e => p.search(e.target.value)}/>
      {p.query && <Tooltip content="清除搜索" placement="top">
        <button className="icon" aria-label="清除搜索" onClick={() => p.search('')}><MaterialIcon name="close" size={16}/></button>
      </Tooltip>}</div>
      <div className="filters">{[['', '全部'], ['adb', 'ADB'], ['powershell', 'PowerShell'], ['python', 'Python']].map(([id, label]) =>
        <button key={id} aria-pressed={p.kind === id} onClick={() => p.filter(id)}>{label}</button>)}</div></header>
    <div className="list-heading"><span>脚本名称</span>
      <Tooltip content={`排序：${sortLabels[p.mode]}`} placement="top">
        <label className="list-sort"><MaterialIcon name="sort" size={18}/><select aria-label="脚本排序" value={p.mode} onChange={e => p.sort(e.target.value as ToolSortMode)}>
          <option value="name">名称</option><option value="usage">使用次数</option><option value="added_time">添加时间</option><option value="custom">自定义排序</option></select></label>
      </Tooltip></div>
    <div className="library-items">{p.tools.map((tool, index) => <div key={tool.id} className={'library-row' + (target === tool.id ? ' drop-target' : '')}
      draggable={canDrag} onDragStart={e => e.dataTransfer.setData('application/x-pt-script', tool.id)}
      onDragOver={e => { if (canDrag && e.dataTransfer.types.includes('application/x-pt-script')) { e.preventDefault(); setTarget(tool.id); } }}
      onDragEnd={() => setTarget('')} onDrop={e => {
        const from = e.dataTransfer.getData('application/x-pt-script');
        if (canDrag && from) { e.preventDefault(); p.reorder(from, tool.id); } setTarget('');
      }}>
      <button className={'script-item ' + (p.selected === tool.id ? 'selected' : '')} aria-pressed={p.selected === tool.id} onClick={() => p.select(tool.id)} onDoubleClick={() => p.quickRun(tool.id)}
        onKeyDown={e => {
          if (!['ArrowUp', 'ArrowDown'].includes(e.key) || e.ctrlKey || e.metaKey || e.shiftKey) return;
          e.preventDefault(); const next = p.tools[index + (e.key === 'ArrowUp' ? -1 : 1)]; if (!next) return;
          if (e.altKey) { if (canDrag) p.reorder(tool.id, next.id); }
          else {
            p.select(next.id);
            e.currentTarget.closest('.library-items')?.querySelectorAll<HTMLButtonElement>('.script-item')[p.tools.indexOf(next)]?.focus();
          }
        }}>
        <span className="runtime-icon" data-kind={tool.executor.kind}>
          <MaterialIcon name={tool.presentation.icon || (tool.executor.kind === 'batch' ? 'smartphone' : 'terminal')} size={16}/>
        </span>
        <strong>{tool.title}</strong>
        <MaterialIcon name="chevron_right" size={16} className="row-chevron"/>
      </button>
      <div className="quick-actions">
        <Tooltip content="运行脚本" placement="top">
          <button aria-label={'运行 ' + tool.title} onClick={() => p.quickRun(tool.id)}><MaterialIcon name="play_arrow" size={16}/></button>
        </Tooltip>
        <Tooltip content="打开独立卡片" placement="top">
          <button aria-label={'打开独立卡片 ' + tool.title} onClick={() => p.openCard(tool.id)}><MaterialIcon name="open_in_new" size={16}/></button>
        </Tooltip>
      </div>
    </div>)}{!p.tools.length && <p className="empty">没有匹配的脚本</p>}</div>
    <footer>{p.tools.length} 个脚本<span className="push">双击运行 · ↑ / ↓ 切换</span></footer>
  </aside>;
}
