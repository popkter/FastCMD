import { ChevronLeft, ChevronRight, Terminal } from 'lucide-react';
import './edgeDrawer.css';
import { usePlacement, type LauncherViewProps } from './launcherView';

export default function EdgeDrawerView({state, tools, controls, toggle, open}: LauncherViewProps) {
  usePlacement(state.expanded,{width:42,height:96},{width:330,height:465});
  return <section className={'edge-launch ' + (state.expanded ? 'expanded' : 'closed')} aria-label="Edge drawer">
    {state.expanded ? <><header><h2>Scripts</h2><button aria-label="Collapse drawer" onClick={toggle}><ChevronRight/></button></header>
      {controls}<div className="edge-list">{tools.map(tool => <button key={tool.id} onClick={() => open(tool.id)}><Terminal/>{tool.title}</button>)}
      {!tools.length && <p>No matching scripts.</p>}</div></>
      : <button className="edge-notch" aria-label="Expand drawer" onClick={toggle}><ChevronLeft/></button>}</section>;
}
