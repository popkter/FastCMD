import { MaterialIcon } from '../../theme/MaterialIcon';
import './edgeDrawer.css';
import { usePlacement, type LauncherViewProps } from './launcherView';

export default function EdgeDrawerView({state, tools, controls, toggle, open}: LauncherViewProps) {
  usePlacement(state.expanded,{width:42,height:96},{width:330,height:465});
  return <section className={'edge-launch ' + (state.expanded ? 'expanded' : 'closed')} aria-label="默认悬浮窗">
    {state.expanded ? <><header><h2>自定义脚本</h2><button aria-label="收起抽屉" onClick={toggle}><MaterialIcon name="chevron_right"/></button></header>
      {controls}<div className="edge-list">{tools.map(tool => <button key={tool.id} onClick={() => open(tool.id)}><MaterialIcon name="terminal"/>{tool.title}</button>)}
      {!tools.length && <p>没有匹配的脚本</p>}</div></>
      : <button className="edge-notch" aria-label="展开抽屉" onClick={toggle}><MaterialIcon name="chevron_left"/></button>}</section>;
}
