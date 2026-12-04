import { MaterialIcon } from '../../theme/MaterialIcon';
import { useEffect, useState } from 'react';
import './zioDock.css';
import { usePlacement, type LauncherViewProps } from './launcherView';

function Watch({toggle, expanded}: {toggle: () => void; expanded: boolean}) {
  const [time, tick] = useState(() => new Date());
  useEffect(() => { const timer = setInterval(() => tick(new Date()),1000); return () => clearInterval(timer); }, []);
  return <button className="watch" aria-label={expanded ? '收起腰带' : '展开腰带'} title={time.toLocaleTimeString()} aria-expanded={expanded} onClick={toggle}>
    <span className="watch-face"><b>ZI-O</b>{[time.getHours()*30+time.getMinutes()/2,time.getMinutes()*6+time.getSeconds()/10,time.getSeconds()*6].map((angle,i) =>
      <i key={i} className={'hand hand-'+i} style={{transform:'rotate('+angle+'deg)'}}/>)}</span></button>;
}
export default function ZioDockView({state, tools, controls, toggle, open}: LauncherViewProps) {
  usePlacement(state.expanded,{width:48,height:48},{width:Math.min(960,Math.max(520,tools.length*84+76)),height:176});
  return <section aria-label="ZIO 脚本腰带" className={'zio-dock ' + (state.expanded ? 'expanded' : '')}>
    <Watch toggle={toggle} expanded={state.expanded}/>{state.expanded && <div className="belt">{controls}
      <div className="belt-cards">{tools.map(tool => <button key={tool.id} aria-pressed={state.open_cards.includes(tool.id)}
        onClick={() => open(tool.id)}><MaterialIcon name={tool.presentation.icon || 'terminal'}/><strong>{tool.title}</strong></button>)}
        {!tools.length && <p>没有匹配的脚本</p>}</div></div>}</section>;
}
