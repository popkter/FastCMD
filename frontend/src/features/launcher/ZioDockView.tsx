import { useEffect, useState } from 'react';
import './zioDock.css';
import { usePlacement, type LauncherViewProps } from './launcherView';

function Watch({toggle, expanded}: {toggle: () => void; expanded: boolean}) {
  const [time, tick] = useState(() => new Date());
  useEffect(() => { const timer = setInterval(() => tick(new Date()),1000); return () => clearInterval(timer); }, []);
  return <button className="watch" aria-label={expanded ? 'Close watch dock' : 'Open watch dock'} title={time.toLocaleTimeString()} aria-expanded={expanded} onClick={toggle}>
    <span className="watch-face">{[time.getHours()*30+time.getMinutes()/2,time.getMinutes()*6+time.getSeconds()/10,time.getSeconds()*6].map((angle,i) =>
      <i key={i} className={'hand hand-'+i} style={{transform:'rotate('+angle+'deg)'}}/>)}</span></button>;
}
export default function ZioDockView({state, tools, controls, toggle, open}: LauncherViewProps) {
  usePlacement(state.expanded,{width:92,height:92},{width:690,height:210});
  return <section aria-label="Zio dock" className={'zio-dock ' + (state.expanded ? 'expanded' : '')}>
    <Watch toggle={toggle} expanded={state.expanded}/>{state.expanded && <div className="belt">{controls}
      <div className="belt-cards">{tools.map(tool => <button key={tool.id} aria-pressed={state.open_cards.includes(tool.id)}
        onClick={() => open(tool.id)}><small>{tool.executor.kind}</small><strong>{tool.title}</strong></button>)}
        {!tools.length && <p>No matching scripts.</p>}</div></div>}</section>;
}
