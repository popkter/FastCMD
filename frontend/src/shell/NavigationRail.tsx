import { Blocks, FileCode2, PanelLeftClose, PanelLeftOpen, Settings2, SquareTerminal } from 'lucide-react';
export const routes = ['terminal', 'custom', 'preset', 'settings'] as const;
export type Route = typeof routes[number];
const items = {terminal: [SquareTerminal, 'Terminal'], custom: [FileCode2, 'Custom scripts'], preset: [Blocks, 'Presets'], settings: [Settings2, 'Settings']} as const;
export function NavigationRail({route, select, compact, toggle, update}: {route: Route; select: (route: Route) => void; compact: boolean; toggle: () => void; update: boolean}) {
  return <nav aria-label="Workbench" className={'rail ' + (compact ? 'compact' : '')}>
    {routes.map((id,i) => { const [Icon,label] = items[id]; return <button key={id} aria-label={label} aria-current={id === route ? 'page' : undefined}
      title={label + ' (Alt+' + (i+1) + ')'} onClick={() => select(id)}><Icon size={19}/>{!compact && label}{id === 'settings' && update && <i className="dot" aria-label="Update available"/>}</button>; })}
    <button className="rail-toggle" aria-label={compact ? 'Expand navigation' : 'Collapse navigation'} onClick={toggle}>
      {compact ? <PanelLeftOpen/> : <><PanelLeftClose/> Collapse</>}</button>
  </nav>;
}
