import { MaterialIcon } from '../theme/MaterialIcon';

export const routes = ['terminal', 'custom', 'preset', 'settings'] as const;
export type Route = typeof routes[number];
const items = {
  terminal: ['terminal', '终端'],
  custom: ['code', '自定义'],
  preset: ['widgets', '预设'],
  settings: ['settings', '设置'],
} as const;

export function NavigationRail({route, select, update}: {route: Route; select: (route: Route) => void; update: string}) {
  return <nav aria-label="工作台" className="rail">{routes.map((id, index) => {
    const [icon, label] = items[id];
    const shortcut = 'Alt+' + (index + 1);
    return <button key={id} aria-label={label} aria-keyshortcuts={shortcut} aria-current={id === route ? 'page' : undefined} onClick={() => select(id)}>
      <MaterialIcon name={icon} size={20}/>
      <span className="rail-label">{label} ({shortcut})</span>
    </button>;
  })}{update && <button aria-label={update} className="rail-update" onClick={() => select('settings')}>
    <MaterialIcon name="system_update" size={20}/>
    <span className="rail-label">{update}</span>
  </button>}</nav>;
}
