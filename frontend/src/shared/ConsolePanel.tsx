import { useEffect, useLayoutEffect, useRef, useState, type ReactNode } from 'react';
import { MaterialIcon } from '../theme/MaterialIcon';
import { call, reportError } from '../api/tauriClient';
import { Tooltip } from './Tooltip';
import { useConsole } from './useConsole';

const rowHeight = 24;
export function ConsolePanel({toolId, status, runButton, collapsed, toggle}: {
  toolId: string; status: string; runButton: ReactNode; collapsed: boolean; toggle: () => void;
}) {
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
      <Tooltip content={`复制第 ${i + 1} 行`} placement="left">
        <button className="icon" aria-label={'复制第 ' + (i + 1)} onClick={() => navigator.clipboard.writeText(line.text).catch(reportError)}>
          <MaterialIcon name="content_copy" size={12}/>
        </button>
      </Tooltip>
    </div>);
  }
  const statusKind = status === '运行中' ? 'running' : status === '执行成功' ? 'success' : status.startsWith('执行失败') ? 'error' : 'idle';
  return <section className="console">
    <header className="row"><strong>控制台输出</strong>
      <small className="console-state" data-status={status} data-kind={statusKind}><i/>{status}</small>
      <div className="row push">{runButton}
        <Tooltip content={follow ? '停止跟随输出' : '自动跟随最新输出'} placement="top">
          <button aria-label="跟随输出" aria-pressed={follow} onClick={() => setFollow(!follow)}><MaterialIcon name="vertical_align_bottom" size={15}/></button>
        </Tooltip>
        <Tooltip content="复制全部控制台输出" placement="top">
          <button aria-label="复制输出" onClick={() => navigator.clipboard.writeText(ring.text()).catch(reportError)}><MaterialIcon name="content_copy" size={15}/><span>复制输出</span></button>
        </Tooltip>
        <Tooltip content="清空控制台输出" placement="top">
          <button aria-label="清空" onClick={() => call('clear_console', {toolId}).catch(reportError)}><MaterialIcon name="delete_sweep" size={15}/><span>清空</span></button>
        </Tooltip>
        <Tooltip content={collapsed ? '展开控制台输出' : '收起控制台输出'} placement="top">
          <button className="console-toggle" aria-expanded={!collapsed} aria-label={collapsed ? '展开' : '收起'} onClick={toggle}>
            <MaterialIcon name={collapsed ? 'expand_less' : 'expand_more'} size={17}/><span>{collapsed ? '展开' : '收起'}</span>
          </button>
        </Tooltip></div></header>
    <div className="console-viewport" hidden={collapsed} ref={viewport} onScroll={e => setScroll(e.currentTarget.scrollTop)} tabIndex={0} aria-label="控制台日志">
      {ring.length === 0 && <p className="console-empty">等待脚本输出…</p>}
      <div style={{height: ring.length * rowHeight}}><div style={{transform: 'translateY(' + start * rowHeight + 'px)'}}>{rows}</div></div>
    </div>
    <footer hidden={collapsed}>脚本输出 <small>{ring.length.toLocaleString()} 行</small><span>{status}</span></footer>
  </section>;
}
