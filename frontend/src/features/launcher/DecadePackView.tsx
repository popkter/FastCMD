import { useState } from 'react';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { Tooltip } from '../../shared/Tooltip';
import arrows from '../../../../resources/icons/decade-arrows.svg';
import back from '../../../../resources/icons/decade-arrows-back.svg';
import camera from '../../../../resources/icons/decade-camera.svg';
import './decadePack.css';
import { usePlacement, type LauncherViewProps } from './launcherView';

export default function DecadePackView({state, tools, controls, toggle, open}: LauncherViewProps) {
  const [flipped, flip] = useState('');
  usePlacement(state.expanded, {width: 95, height: 115}, {width: 350, height: 480});
  return <section aria-label="Decade 卡盒" className={'decade-pack ' + (state.expanded ? 'expanded' : 'closed')}><header>
    <Tooltip content={state.expanded ? '收起 Decade 卡盒' : '展开 Decade 卡盒'} placement="left">
      <button className="pack-entry" aria-label={state.expanded ? '收起卡盒' : '展开卡盒'} aria-expanded={state.expanded} onClick={toggle}>
        <span className="pack-plate"><i/>DCD</span><b>{state.expanded ? 'DECADE / 脚本卡包' : 'DECADE'}</b><img src={state.expanded ? back : arrows} alt=""/>
      </button>
    </Tooltip></header>
    {state.expanded && <>{controls}<div className="decade-deck">{tools.map(tool => <article key={tool.id} className={flipped === tool.id ? 'flipped' : ''}>
      <button className="deck-face" aria-pressed={flipped === tool.id} onClick={() => flip(flipped === tool.id ? '' : tool.id)}>
        <span className="deck-stripe"/><strong>{tool.title}</strong><img className="deck-camera" src={camera} alt=""/>
        <span className="deck-art"><MaterialIcon name={tool.presentation.icon || 'terminal'} size={30}/></span></button>
      {flipped === tool.id && <div className="deck-back"><p>{tool.description || '点击下方按钮抽取独立执行卡片'}</p><button onClick={() => open(tool.id)}>抽取卡片</button></div>}
    </article>)}{!tools.length && <p className="empty">没有匹配的脚本</p>}</div><footer>{tools.length} 张卡牌<span>点击抽卡</span></footer></>}</section>;
}
