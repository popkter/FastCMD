import { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { ArrowDownToLine, Copy, TerminalSquare, Trash2 } from 'lucide-react';
import { call, reportError } from '../api/tauriClient';
import { useConsole } from './useConsole';

const rowHeight = 24;
export function ConsolePanel({toolId}: {toolId: string}) {
  const {ring, version} = useConsole(toolId);
  const viewport = useRef<HTMLDivElement>(null);
  const [height, setHeight] = useState(180);
  const [scroll, setScroll] = useState(0);
  const [follow, setFollow] = useState(true);
  useEffect(() => {
    const el = viewport.current!;
    const observer = new ResizeObserver(() => setHeight(el.clientHeight));
    observer.observe(el);
    return () => observer.disconnect();
  }, []);
  useLayoutEffect(() => {
    const el = viewport.current!;
    if (follow) el.scrollTop = el.scrollHeight;
    setScroll(el.scrollTop);
  }, [follow, version, height, toolId]);
  const start = Math.max(0, Math.min(ring.length, Math.floor(scroll / rowHeight) - 3));
  const end = Math.min(ring.length, start + Math.ceil(height / rowHeight) + 7);
  const rows = [];
  for (let i = start; i < end; i++) {
    const line = ring.at(i)!;
    rows.push(<div className={'log-line ' + (line.stream === 'stderr' ? 'stderr' : '')} key={line.seq}>
      <span className="line-num">{i + 1}</span><code>{line.text}</code>
      <button className="icon" aria-label={'Copy line ' + (i + 1)} onClick={() => navigator.clipboard.writeText(line.text).catch(reportError)}><Copy size={12}/></button>
    </div>);
  }
  return <section className="console">
    <header className="row"><TerminalSquare size={16}/><strong>Console</strong><small>{ring.length.toLocaleString()} lines</small>
      <button className="icon push" aria-label="Auto-scroll" title="Follow output" aria-pressed={follow} onClick={() => setFollow(!follow)}><ArrowDownToLine/></button>
      <button className="icon" aria-label="Copy all output" onClick={() => navigator.clipboard.writeText(ring.text()).catch(reportError)}><Copy/></button>
      <button className="icon" aria-label="Clear console" onClick={() => call('clear_console', {toolId}).catch(reportError)}><Trash2/></button></header>
    <div className="console-viewport" ref={viewport} onScroll={e => setScroll(e.currentTarget.scrollTop)} tabIndex={0} aria-label="Console output">
      {ring.length === 0 && <p className="console-empty">Waiting for output…</p>}
      <div style={{height: ring.length * rowHeight}}><div style={{transform: 'translateY(' + start * rowHeight + 'px)'}}>{rows}</div></div>
    </div>
  </section>;
}
