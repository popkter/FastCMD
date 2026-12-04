import { useEffect, useState } from 'react';
import { Tooltip } from '../../shared/Tooltip';
import { MaterialIcon } from '../../theme/MaterialIcon';
import './zioDock.css';
import { usePlacement, type LauncherViewProps } from './launcherView';

const dialTicks = Array.from({length: 12}, (_, index) => index);

function Watch({toggle, expanded}: {toggle: () => void; expanded: boolean}) {
  const [time, tick] = useState(() => new Date());
  useEffect(() => { const timer = setInterval(() => tick(new Date()), 1000); return () => clearInterval(timer); }, []);
  return <Tooltip content={`${expanded ? '收起 ZIO 腰带' : '展开 ZIO 腰带'} · ${time.toLocaleTimeString()}`} placement="top">
    <button className="watch" aria-label={expanded ? '收起腰带' : '展开腰带'} aria-expanded={expanded} onClick={toggle}>
      <span className="watch-face">
        {dialTicks.map(i => <span key={i} className={'watch-tick' + (i % 3 === 0 ? ' major' : '')} style={{transform: `rotate(${i * 30}deg)`}}/>)}
        <b>ZI-O</b>
        {[time.getHours() * 30 + time.getMinutes() / 2, time.getMinutes() * 6 + time.getSeconds() / 10, time.getSeconds() * 6].map((angle, i) =>
          <i key={i} className={'hand hand-' + i} style={{transform: 'rotate(' + angle + 'deg)'}}/>)}
        <span className="watch-pivot"/>
      </span>
    </button>
  </Tooltip>;
}

export default function ZioDockView({state, tools, controls, toggle, open}: LauncherViewProps) {
  usePlacement(state.expanded, {width: 48, height: 48}, {width: Math.min(960, Math.max(520, tools.length * 84 + 76)), height: 176});
  return <section aria-label="ZIO 脚本腰带" className={'zio-dock ' + (state.expanded ? 'expanded' : '')}>
    <Watch toggle={toggle} expanded={state.expanded}/>{state.expanded && <div className="belt">{controls}
      <div className="belt-cards">{tools.map(tool => <button key={tool.id} aria-pressed={state.open_cards.includes(tool.id)}
        onClick={() => open(tool.id)}><MaterialIcon name={tool.presentation.icon || 'terminal'} size={22}/><strong>{tool.title}</strong></button>)}
        {!tools.length && <p className="empty">没有匹配的脚本</p>}</div></div>}</section>;
}
