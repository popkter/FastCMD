import { useCallback, useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { Tooltip } from '../../shared/Tooltip';
import type { TerminalGroup, TerminalTabLayout } from '../../api/types';
import { call, reportError } from '../../api/tauriClient';

export { groupColors } from './terminalTheme';

interface Props {
  group: TerminalGroup;
  layout: TerminalTabLayout;
  hasActiveTab: boolean;
  edit: () => void;
  add: () => void;
  closeGroupTabs: () => void;
}

export function TerminalGroupPill({
  group,
  layout,
  hasActiveTab,
  edit,
  add,
  closeGroupTabs,
}: Props) {
  const [menu, setMenu] = useState<{ x: number; y: number }>();
  const menuRef = useRef<HTMLDivElement>(null);
  const dismiss = useCallback(() => setMenu(undefined), []);

  useEffect(() => {
    if (!menu) return;
    menuRef.current?.querySelector<HTMLButtonElement>('button')?.focus();
    const onPointerDown = (e: PointerEvent) => {
      if (!menuRef.current?.contains(e.target as Node)) dismiss();
    };
    window.addEventListener('pointerdown', onPointerDown);
    return () => window.removeEventListener('pointerdown', onPointerDown);
  }, [menu, dismiss]);

  const toggleCollapse = () => {
    void call('terminal_update_group', {
      groupId: group.id,
      title: group.title,
      color: group.color,
      collapsed: !group.collapsed,
    }).catch(reportError);
  };

  const collapsedActive = group.collapsed && hasActiveTab;

  return (
    <div
      className={`group-pill row group-color-${group.color || 'slate'}${collapsedActive ? ' collapsed-active' : ''}`}
      onContextMenu={e => {
        e.preventDefault();
        setMenu({ x: e.clientX, y: e.clientY });
      }}
      onDragOver={e => {
        if (e.dataTransfer.types.includes('application/x-pt-terminal')) e.preventDefault();
      }}
      onDrop={e => {
        const tabId = e.dataTransfer.getData('application/x-pt-terminal');
        if (tabId) {
          e.preventDefault();
          void call('terminal_move_tab_to_group', {
            tabId,
            groupId: group.id,
            index: group.tabs.length,
          }).catch(reportError);
        }
      }}
    >
      <Tooltip
        content={group.collapsed ? '展开分组' : '折叠分组'}
        placement={layout === 'vertical' ? 'right' : 'bottom'}
      >
        <button
          className="group-toggle"
          aria-expanded={!group.collapsed}
          onClick={toggleCollapse}
        >
          <i className="group-dot" aria-hidden="true" />
          <span className="group-name">{group.title || '未命名分组'}</span>
          {layout === 'vertical' && (
            <MaterialIcon
              name={group.collapsed ? 'chevron_right' : 'expand_more'}
              size={14}
            />
          )}
        </button>
      </Tooltip>
      <Tooltip content="编辑组名和颜色" placement={layout === 'vertical' ? 'right' : 'bottom'}>
        <button
          className="icon group-action"
          aria-label={'编辑分组 ' + (group.title || '未命名分组')}
          onClick={edit}
        >
          <MaterialIcon name="edit" size={14} />
        </button>
      </Tooltip>
      <Tooltip content="在组内新建终端" placement={layout === 'vertical' ? 'right' : 'bottom'}>
        <button
          className="icon group-action"
          aria-label={'在组内新建终端 ' + (group.title || '未命名分组')}
          onClick={add}
        >
          <MaterialIcon name="add" size={14} />
        </button>
      </Tooltip>
      {menu &&
        createPortal(
          <div
            ref={menuRef}
            className="tab-menu glass-surface"
            role="menu"
            aria-label="分组操作"
            style={{
              left: Math.max(8, Math.min(menu.x, window.innerWidth - 188)),
              top: Math.max(8, Math.min(menu.y, window.innerHeight - 190)),
            }}
            onKeyDown={e => {
              if (e.key === 'Escape') dismiss();
            }}
          >
            <button role="menuitem" onClick={() => { dismiss(); edit(); }}>
              <MaterialIcon name="edit" size={16} />编辑组名和颜色
            </button>
            <button role="menuitem" onClick={() => { dismiss(); add(); }}>
              <MaterialIcon name="add" size={16} />在组内新建终端
            </button>
            <button role="menuitem" onClick={() => { dismiss(); toggleCollapse(); }}>
              <MaterialIcon name={group.collapsed ? 'expand_more' : 'chevron_right'} size={16} />
              {group.collapsed ? '展开分组' : '折叠分组'}
            </button>
            {group.tabs.length > 0 && (
              <>
                <hr className="menu-separator" />
                <button
                  role="menuitem"
                  className="destructive"
                  onClick={() => { dismiss(); closeGroupTabs(); }}
                >
                  <MaterialIcon name="close" size={16} />关闭组内终端
                </button>
              </>
            )}
          </div>,
          document.body,
        )}
    </div>
  );
}
