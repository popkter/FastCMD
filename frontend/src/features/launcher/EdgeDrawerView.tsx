import { Tooltip } from '../../shared/Tooltip';
import { MaterialIcon } from '../../theme/MaterialIcon';
import './edgeDrawer.css';
import { usePlacement, type LauncherViewProps } from './launcherView';

export default function EdgeDrawerView({state, tools, controls, toggle, open}: LauncherViewProps) {
  usePlacement(state.expanded, {width: 42, height: 96}, {width: 330, height: 465});
  return <section className={'edge-launch ' + (state.expanded ? 'expanded glass-surface' : 'closed')} aria-label="默认悬浮窗">
    {state.expanded ? <><header><h2>自定义脚本</h2>
      <Tooltip content="收起抽屉" placement="left">
        <button className="icon" aria-label="收起抽屉" onClick={toggle}><MaterialIcon name="chevron_right" size={18}/></button>
      </Tooltip></header>
      {controls}<div className="edge-list">{tools.map(tool => <button key={tool.id} onClick={() => open(tool.id)}>
        <span className="edge-icon" data-kind={tool.executor.kind}>
          <MaterialIcon name={tool.presentation.icon || (tool.executor.kind === 'batch' ? 'smartphone' : 'terminal')} size={16}/>
        </span>
        <span>{tool.title}</span>
      </button>)}
      {!tools.length && <p className="empty">没有匹配的脚本</p>}</div></>
      : <Tooltip content="展开自定义脚本抽屉" placement="left">
        <button className="edge-notch" aria-label="展开抽屉" onClick={toggle}><MaterialIcon name="chevron_left" size={20}/></button>
      </Tooltip>}</section>;
}
