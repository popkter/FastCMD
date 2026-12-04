import './terminal.css';
import { lazy, Suspense, useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { Tooltip } from '../../shared/Tooltip';
import type { TerminalGroup, TerminalTabLayout } from '../../api/types';
import { call, release, reportError, subscribe } from '../../api/tauriClient';
import { TitleActions } from '../../shell/TitleActions';
import { TerminalStream } from './terminalStream';
import { TerminalTabBar } from './TerminalTabBar';
import { TerminalGroupDialog } from './TerminalGroupDialog';

const TerminalView = lazy(() =>
  import('./TerminalView').then(module => ({ default: module.TerminalView })),
);

const MIN_SIDEBAR = 140;
const MAX_SIDEBAR = 360;

export default function TerminalPage({ visible }: { visible: boolean }) {
  const stream = useMemo(() => new TerminalStream(), []);
  const [groups, setGroups] = useState<TerminalGroup[]>([]);
  const [layout, setLayout] = useState<TerminalTabLayout>('horizontal');
  const [sidebarWidth, setSidebarWidth] = useState(200);
  const [draggingDivider, setDraggingDivider] = useState(false);
  const [dialog, setDialog] = useState<TerminalGroup | 'new'>();

  const ready = useRef<Promise<unknown>>(Promise.resolve());
  const creating = useRef(false);
  const autoInitialized = useRef(false);
  const resuming = useRef<Set<string>>(new Set());
  const groupsRef = useRef<TerminalGroup[]>([]);
  groupsRef.current = groups;

  const tabs = groups.flatMap(g => g.tabs);
  const active = tabs.find(t => t.active) ?? tabs[0];

  useEffect(() => {
    let alive = true;
    let revision = 0;
    const reload = async () => {
      const current = ++revision;
      const next = await call('terminal_list_tabs');
      if (alive && current === revision) {
        setGroups(next);
      }
      return next;
    };
    const data = stream.connect();
    const changed = subscribe('terminal://tabs', () => {
      void reload().catch(reportError);
    });
    const lagged = subscribe('poptools://lagged', () => {
      void reload().catch(reportError);
    });
    ready.current = Promise.all([data, changed, lagged]).then(reload);
    ready.current.catch(reportError);
    call('get_config')
      .then(config => {
        if (!alive) return;
        setLayout(config.terminal.tab_layout);
        if (config.terminal.sidebar_width) {
          setSidebarWidth(Math.max(MIN_SIDEBAR, Math.min(MAX_SIDEBAR, config.terminal.sidebar_width)));
        }
      })
      .catch(reportError);
    return () => {
      alive = false;
      release(data)();
      release(changed)();
      release(lagged)();
    };
  }, [stream]);

  const add = useCallback(async (id?: string) => {
    if (creating.current) return;
    creating.current = true;
    try {
      await ready.current;
      const latest = await call('terminal_list_tabs');
      const target =
        latest.find(g => g.id === id) ??
        latest.find(g => g.tabs.some(t => t.active)) ??
        latest[0];
      const groupId =
        target?.id ?? (await call('terminal_create_group', { title: '工作区', color: 'blue' }));
      const nextIndex = (target?.tabs.length ?? 0) + 1;
      const tabId = await call('terminal_create_tab', {
        groupId,
        spec: { title: '终端 ' + nextIndex, directory: '', active: false },
      });
      await call('terminal_activate_tab', { tabId });
      window.dispatchEvent(new CustomEvent('workbench-terminal-restarted', { detail: tabId }));
    } finally {
      creating.current = false;
    }
  }, []);

  // Auto-open an initial terminal on first visit, or auto-resume a restored stopped tab.
  useEffect(() => {
    if (!visible) return;
    let cancelled = false;
    void ready.current
      .then(async () => {
        if (cancelled) return;
        const latest = await call('terminal_list_tabs');
        if (cancelled) return;
        const latestTabs = latest.flatMap(g => g.tabs);
        if (latestTabs.length === 0) {
          if (!autoInitialized.current) {
            autoInitialized.current = true;
            await add();
          }
          return;
        }
        autoInitialized.current = true;
        const target = latestTabs.find(t => t.active) ?? latestTabs[0];
        if (target && !target.running && target.exit_code === null && !resuming.current.has(target.id)) {
          resuming.current.add(target.id);
          try {
            await call('terminal_restart_tab', { tabId: target.id });
            window.dispatchEvent(
              new CustomEvent('workbench-terminal-restarted', { detail: target.id }),
            );
          } finally {
            resuming.current.delete(target.id);
          }
        }
      })
      .catch(reportError);
    return () => {
      cancelled = true;
    };
  }, [visible, add]);

  useEffect(() => {
    const shortcut = () => {
      autoInitialized.current = true;
      void add().catch(reportError);
    };
    window.addEventListener('workbench-new-terminal', shortcut);
    return () => window.removeEventListener('workbench-new-terminal', shortcut);
  }, [add]);

  useEffect(() => {
    if (!visible) return;
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.defaultPrevented || document.querySelector('dialog[open]')) return;
      const target = e.target as HTMLElement | null;
      if (target && (target.tagName === 'INPUT' || target.tagName === 'TEXTAREA')) return;
      if (!e.ctrlKey || e.altKey || e.metaKey) return;

      const lower = e.key.toLowerCase();
      if (e.shiftKey && lower === 't') {
        e.preventDefault();
        void add().catch(reportError);
        return;
      }
      if (e.shiftKey && lower === 'w') {
        const current = groupsRef.current.flatMap(g => g.tabs).find(t => t.active)
          ?? groupsRef.current.flatMap(g => g.tabs)[0];
        if (current) {
          e.preventDefault();
          void call('terminal_close_tab', { tabId: current.id }).catch(reportError);
        }
        return;
      }
      if (e.key === 'Tab') {
        const visibleTabs = groupsRef.current.flatMap(g => (g.collapsed ? [] : g.tabs));
        if (visibleTabs.length < 2) return;
        e.preventDefault();
        const currentIndex = visibleTabs.findIndex(t => t.active);
        const step = e.shiftKey ? -1 : 1;
        const nextTab =
          visibleTabs[(Math.max(currentIndex, 0) + step + visibleTabs.length) % visibleTabs.length];
        if (nextTab) {
          void call('terminal_activate_tab', { tabId: nextTab.id }).catch(reportError);
        }
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [visible, add]);

  const toggleLayout = useCallback(() => {
    void (async () => {
      const config = await call('get_config');
      const next: TerminalTabLayout = layout === 'horizontal' ? 'vertical' : 'horizontal';
      await call('save_config', {
        config: { ...config, terminal: { ...config.terminal, tab_layout: next } },
      });
      setLayout(next);
    })().catch(reportError);
  }, [layout]);

  const closeOthers = useCallback((keepTabId: string) => {
    const others = groupsRef.current.flatMap(g => g.tabs).filter(t => t.id !== keepTabId);
    void Promise.all(others.map(t => call('terminal_close_tab', { tabId: t.id }))).catch(reportError);
  }, []);

  const closeGroupTabs = useCallback((groupId: string) => {
    const target = groupsRef.current.find(g => g.id === groupId);
    if (!target) return;
    void Promise.all(target.tabs.map(t => call('terminal_close_tab', { tabId: t.id }))).catch(
      reportError,
    );
  }, []);

  function startResizeSidebar(e: React.PointerEvent<HTMLDivElement>) {
    e.preventDefault();
    const startX = e.clientX;
    const startWidth = sidebarWidth;
    let latestWidth = startWidth;
    setDraggingDivider(true);

    const onMove = (moveEvent: PointerEvent) => {
      latestWidth = Math.max(
        MIN_SIDEBAR,
        Math.min(MAX_SIDEBAR, Math.round(startWidth + moveEvent.clientX - startX)),
      );
      setSidebarWidth(latestWidth);
    };
    const onUp = () => {
      setDraggingDivider(false);
      window.removeEventListener('pointermove', onMove);
      window.removeEventListener('pointerup', onUp);
      void call('get_config')
        .then(config =>
          call('save_config', {
            config: {
              ...config,
              terminal: { ...config.terminal, sidebar_width: latestWidth },
            },
          }),
        )
        .catch(reportError);
    };
    window.addEventListener('pointermove', onMove);
    window.addEventListener('pointerup', onUp);
  }

  const tabsBar = (
    <TerminalTabBar
      groups={groups}
      layout={layout}
      activeId={active?.id}
      edit={setDialog}
      add={id => {
        autoInitialized.current = true;
        void add(id).catch(reportError);
      }}
      closeOthers={closeOthers}
      closeGroupTabs={closeGroupTabs}
      toggleLayout={toggleLayout}
    />
  );

  return (
    <section className="page terminal-page" hidden={!visible}>
      <TitleActions active={visible}>
        {layout === 'horizontal' && tabsBar}
        <Tooltip content="新建终端标签" shortcut="Ctrl+T" placement="bottom">
          <button
            aria-label="新建标签"
            onClick={() => {
              autoInitialized.current = true;
              void add().catch(reportError);
            }}
          >
            <MaterialIcon name="add" size={20} />
          </button>
        </Tooltip>
        <Tooltip content="新建终端分组" placement="bottom">
          <button aria-label="新建分组" onClick={() => setDialog('new')}>
            <MaterialIcon name="create_new_folder" size={18} />
          </button>
        </Tooltip>
        <Tooltip
          content={layout === 'vertical' ? '使用水平标签栏' : '使用垂直标签栏'}
          placement="bottom"
        >
          <button aria-label="切换横/竖标签栏" onClick={toggleLayout}>
            <MaterialIcon name="view_sidebar" size={18} />
          </button>
        </Tooltip>
      </TitleActions>
      <div className={'terminal-workspace ' + layout}>
        {layout === 'vertical' && (
          <>
            <aside
              className="terminal-sidebar-surface glass-surface"
              style={{ width: sidebarWidth }}
            >
              {tabsBar}
            </aside>
            <div
              className={`terminal-sidebar-divider${draggingDivider ? ' dragging' : ''}`}
              role="separator"
              aria-orientation="vertical"
              aria-label="调整终端侧栏宽度"
              onPointerDown={startResizeSidebar}
            >
              <span className="terminal-sidebar-grip" aria-hidden="true" />
            </div>
          </>
        )}
        <div className="terminal-views glass-surface">
          <Suspense fallback={null}>
            {tabs.map(t => (
              <TerminalView
                key={t.id}
                tabId={t.id}
                running={t.running}
                exitCode={t.exit_code}
                visible={visible && t.id === active?.id}
                layout={layout}
                stream={stream}
                toggleLayout={toggleLayout}
              />
            ))}
          </Suspense>
          {!tabs.length && (
            <div className="empty-panel terminal-empty">
              <MaterialIcon name="terminal" size={40} />
              <h2>没有打开的终端</h2>
              <p className="muted">可以前往设置管理插件，或新建终端继续使用。</p>
              <button
                className="primary"
                onClick={() => {
                  autoInitialized.current = true;
                  void add().catch(reportError);
                }}
              >
                <MaterialIcon name="add" size={18} />
                新建终端
              </button>
            </div>
          )}
        </div>
      </div>
      {dialog && (
        <TerminalGroupDialog
          group={dialog === 'new' ? undefined : dialog}
          close={() => setDialog(undefined)}
        />
      )}
    </section>
  );
}
