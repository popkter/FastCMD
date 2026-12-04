import { useCallback, useEffect, useRef, useState } from 'react';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { Tooltip } from '../../shared/Tooltip';
import type { TerminalGroup, TerminalTabLayout } from '../../api/types';
import { TerminalGroupPill } from './TerminalGroupPill';
import { TerminalTabItem } from './TerminalTabItem';

interface Props {
  groups: TerminalGroup[];
  activeId?: string;
  layout: TerminalTabLayout;
  edit: (group: TerminalGroup) => void;
  add: (groupId?: string) => void;
  closeOthers: (tabId: string) => void;
  closeGroupTabs: (groupId: string) => void;
  toggleLayout: () => void;
}

export function TerminalTabBar({
  groups,
  activeId,
  layout,
  edit,
  add,
  closeOthers,
  closeGroupTabs,
  toggleLayout,
}: Props) {
  const stripRef = useRef<HTMLDivElement>(null);
  const [overflow, setOverflow] = useState({ left: false, right: false, any: false });

  const totalTabs = groups.reduce((count, g) => count + g.tabs.length, 0);

  const measureOverflow = useCallback(() => {
    const el = stripRef.current;
    if (!el || layout === 'vertical') {
      setOverflow({ left: false, right: false, any: false });
      return;
    }
    const maxScroll = el.scrollWidth - el.clientWidth;
    setOverflow({
      any: maxScroll > 1,
      left: el.scrollLeft > 1,
      right: el.scrollLeft < maxScroll - 1,
    });
  }, [layout]);

  useEffect(() => {
    measureOverflow();
    const el = stripRef.current;
    if (!el || layout === 'vertical') return;
    const observer = new ResizeObserver(measureOverflow);
    observer.observe(el);
    return () => observer.disconnect();
  }, [groups, layout, measureOverflow]);

  const scrollStrip = (delta: number) => {
    const el = stripRef.current;
    if (!el) return;
    el.scrollBy({ left: delta, behavior: 'smooth' });
  };

  return (
    <nav className={'terminal-tabs ' + layout} aria-label="终端分组">
      {layout === 'vertical' && (
        <button
          className="vertical-new-tab"
          aria-label="新建终端"
          onClick={() => add()}
        >
          <MaterialIcon name="add" size={18} />
          <span>新建终端</span>
        </button>
      )}
      {layout === 'horizontal' && overflow.any && (
        <Tooltip content="向左滚动标签" placement="bottom">
          <button
            className="icon tab-scroll-btn"
            aria-label="向左滚动标签"
            disabled={!overflow.left}
            onClick={() => scrollStrip(-100)}
          >
            <MaterialIcon name="chevron_left" size={16} />
          </button>
        </Tooltip>
      )}
      <div
        ref={stripRef}
        className="terminal-tab-strip"
        onScroll={measureOverflow}
        onWheel={e => {
          if (layout !== 'horizontal' || !stripRef.current) return;
          const delta = Math.abs(e.deltaX) > Math.abs(e.deltaY) ? e.deltaX : e.deltaY;
          if (delta !== 0) {
            stripRef.current.scrollLeft += delta;
            measureOverflow();
          }
        }}
      >
        {groups.map(group => {
          const hasActiveTab = group.tabs.some(t => t.id === activeId);
          return (
            <div className={`terminal-group group-color-${group.color || 'slate'}`} key={group.id}>
              <TerminalGroupPill
                group={group}
                layout={layout}
                hasActiveTab={hasActiveTab}
                edit={() => edit(group)}
                add={() => add(group.id)}
                closeGroupTabs={() => closeGroupTabs(group.id)}
              />
              {!group.collapsed &&
                group.tabs.map(tab => (
                  <TerminalTabItem
                    key={tab.id}
                    tab={tab}
                    active={activeId === tab.id}
                    layout={layout}
                    groupColor={group.color || 'slate'}
                    canCloseOthers={totalTabs > 1}
                    closeOthers={closeOthers}
                    toggleLayout={toggleLayout}
                  />
                ))}
            </div>
          );
        })}
      </div>
      {layout === 'horizontal' && overflow.any && (
        <Tooltip content="向右滚动标签" placement="bottom">
          <button
            className="icon tab-scroll-btn"
            aria-label="向右滚动标签"
            disabled={!overflow.right}
            onClick={() => scrollStrip(100)}
          >
            <MaterialIcon name="chevron_right" size={16} />
          </button>
        </Tooltip>
      )}
    </nav>
  );
}
