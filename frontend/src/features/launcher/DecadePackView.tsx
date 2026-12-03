import { useState } from 'react';
import { Layers3 } from 'lucide-react';
import './decadePack.css';
import { usePlacement, type LauncherViewProps } from './launcherView';

export default function DecadePackView({state, tools, controls, toggle, open}: LauncherViewProps) {
  const [flipped, flip] = useState('');
  usePlacement(state.expanded,{width:95,height:115},{width:350,height:480});
  return <section aria-label="Decade pack" className="decade-pack"><header><button className="pack-entry" aria-expanded={state.expanded} onClick={toggle}>
    <Layers3/>{state.expanded ? 'Close pack' : 'Draw deck'}</button></header>
    {state.expanded && <>{controls}<div className="decade-deck">{tools.map(tool => <article key={tool.id} className={flipped === tool.id ? 'flipped' : ''}>
      <button className="deck-face" aria-pressed={flipped === tool.id} onClick={() => flip(flipped === tool.id ? '' : tool.id)}>
        <span className="deck-stripe"/><strong>{tool.title}</strong></button>
      {flipped === tool.id && <div className="deck-back"><p>{tool.description}</p><button onClick={() => open(tool.id)}>Draw card</button></div>}
    </article>)}{!tools.length && <p>No matching scripts.</p>}</div></>}</section>;
}
