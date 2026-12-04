import { useCallback, useEffect, useRef, useState } from 'react';
import { Terminal } from '@xterm/xterm';
import { FitAddon } from '@xterm/addon-fit';
import '@xterm/xterm/css/xterm.css';
import { call, reportError } from '../../api/tauriClient';
import type { TerminalTabLayout } from '../../api/types';
import { MaterialIcon } from '../../theme/MaterialIcon';
import { TerminalContextMenu } from './TerminalContextMenu';
import type { TerminalStream } from './terminalStream';
import { buildTerminalTheme } from './terminalTheme';

interface Props {
  tabId: string;
  running: boolean;
  exitCode: number | null;
  visible: boolean;
  layout: TerminalTabLayout;
  stream: TerminalStream;
  toggleLayout: () => void;
}

interface TerminalController {
  focus: () => void;
  fitAndSync: (forceResize: boolean) => void;
  hasSelection: () => boolean;
  copySelection: () => void;
  pasteClipboard: () => void;
  selectAll: () => void;
  clear: () => void;
  writeRaw: (data: string) => void;
}

export function TerminalView({
  tabId,
  running,
  exitCode,
  visible,
  layout,
  stream,
  toggleLayout,
}: Props) {
  const host = useRef<HTMLDivElement>(null);
  const online = useRef(running);
  online.current = running;
  const controller = useRef<TerminalController | null>(null);
  const [menu, setMenu] = useState<{ x: number; y: number }>();
  const [fallbackText, setFallbackText] = useState<string | null>(null);

  const dismissMenu = useCallback(() => setMenu(undefined), []);

  useEffect(() => {
    const element = host.current;
    if (!element) return;

    let inputs = Promise.resolve();
    const enqueueWrite = (data: string) => {
      if (!online.current || !data) return;
      inputs = inputs
        .then(() => call('terminal_write_input', { tabId, data }))
        .catch(reportError);
    };

    const term = new Terminal({
      cursorBlink: true,
      scrollback: 5000,
      fontSize: 14,
      fontFamily: "Cascadia Mono, Consolas, 'Courier New', monospace",
      allowTransparency: true,
      theme: buildTerminalTheme(),
    });
    const fit = new FitAddon();
    term.loadAddon(fit);

    let opened = false;
    try {
      term.open(element);
      opened = true;
    } catch {
      term.dispose();
    }

    if (!opened) {
      setFallbackText('');
      const detach = stream.attach(tabId, text => {
        setFallbackText(prev => ((prev ?? '') + text).slice(-65536));
      });
      controller.current = {
        focus: () => element.focus(),
        fitAndSync: () => {},
        hasSelection: () => false,
        copySelection: () => {},
        pasteClipboard: () => {},
        selectAll: () => {},
        clear: () => setFallbackText(''),
        writeRaw: enqueueWrite,
      };
      return () => {
        detach();
        controller.current = null;
      };
    }

    setFallbackText(null);
    let lastCols = 0;
    let lastRows = 0;
    let rafId = 0;

    const sendSize = (force: boolean) => {
      if (!online.current || !element.clientWidth || !element.clientHeight) return;
      const cols = Math.max(2, term.cols);
      const rows = Math.max(1, term.rows);
      if (!force && cols === lastCols && rows === lastRows) return;
      lastCols = cols;
      lastRows = rows;
      void call('terminal_resize', { tabId, cols, rows }).catch(reportError);
    };

    const fitNow = () => {
      if (!element.clientWidth || !element.clientHeight) return;
      try {
        fit.fit();
      } catch {
        // Ignore transient zero-dimension measurements during layout transitions.
      }
    };

    const scheduleFit = () => {
      if (rafId) cancelAnimationFrame(rafId);
      rafId = requestAnimationFrame(() => {
        rafId = 0;
        fitNow();
        sendSize(false);
      });
    };

    const copySelection = () => {
      if (!term.hasSelection()) return;
      const text = term.getSelection();
      if (text) void navigator.clipboard?.writeText(text).catch(() => {});
      term.clearSelection();
    };

    const pasteClipboard = () => {
      if (!navigator.clipboard?.readText) return;
      void navigator.clipboard
        .readText()
        .then(text => {
          if (text) enqueueWrite(text);
        })
        .catch(() => {});
    };

    term.attachCustomKeyEventHandler(event => {
      if (event.type !== 'keydown') return true;
      const lower = event.key.toLowerCase();
      if (event.altKey && !event.ctrlKey && !event.metaKey && /^[1-4]$/.test(event.key)) {
        return false;
      }
      if (event.ctrlKey && !event.altKey && !event.metaKey) {
        if (lower === 't' || (event.shiftKey && lower === 'w') || event.key === 'Tab') {
          return false;
        }
        if (lower === 'c' && !event.shiftKey) {
          if (term.hasSelection()) {
            copySelection();
            return false;
          }
          return true;
        }
        if (lower === 'c' && event.shiftKey) {
          copySelection();
          return false;
        }
        if (lower === 'v') {
          return false;
        }
      }
      return true;
    });

    const detach = stream.attach(tabId, text => term.write(text));
    const input = term.onData(enqueueWrite);
    const resized = term.onResize(() => sendSize(false));
    const restarted = (e: Event) => {
      if ((e as CustomEvent<string>).detail === tabId) {
        lastCols = 0;
        lastRows = 0;
        fitNow();
        sendSize(true);
        term.focus();
      }
    };
    window.addEventListener('workbench-terminal-restarted', restarted);

    const observer = new ResizeObserver(scheduleFit);
    observer.observe(element);

    const paint = () => {
      term.options.theme = buildTerminalTheme();
    };
    const themeObserver = new MutationObserver(paint);
    themeObserver.observe(document.documentElement, {
      attributes: true,
      attributeFilter: ['style', 'class', 'data-mode', 'data-theme'],
    });
    paint();
    fitNow();
    void document.fonts?.ready.then(() => {
      fitNow();
      sendSize(false);
    });

    controller.current = {
      focus: () => term.focus(),
      fitAndSync: force => {
        fitNow();
        sendSize(force);
        requestAnimationFrame(() => {
          fitNow();
          sendSize(force);
          term.focus();
        });
      },
      hasSelection: () => term.hasSelection(),
      copySelection,
      pasteClipboard,
      selectAll: () => term.selectAll(),
      clear: () => {
        term.clear();
        enqueueWrite('\x0c');
      },
      writeRaw: enqueueWrite,
    };

    return () => {
      if (rafId) cancelAnimationFrame(rafId);
      window.removeEventListener('workbench-terminal-restarted', restarted);
      observer.disconnect();
      themeObserver.disconnect();
      detach();
      input.dispose();
      resized.dispose();
      term.dispose();
      controller.current = null;
    };
  }, [tabId, stream]);

  useEffect(() => {
    if (visible) {
      controller.current?.fitAndSync(running);
    }
  }, [visible, running]);

  const restartTab = useCallback(() => {
    void call('terminal_restart_tab', { tabId })
      .then(() => {
        window.dispatchEvent(new CustomEvent('workbench-terminal-restarted', { detail: tabId }));
      })
      .catch(reportError);
  }, [tabId]);

  return (
    <div
      className="terminal-view-pane"
      hidden={!visible}
      onMouseDown={() => controller.current?.focus()}
      onContextMenu={e => {
        e.preventDefault();
        setMenu({ x: e.clientX, y: e.clientY });
      }}
    >
      <div className="terminal-view" ref={host} aria-label="终端会话">
        {fallbackText !== null && <pre className="terminal-fallback">{fallbackText}</pre>}
      </div>
      {!running && exitCode !== null && (
        <div className="terminal-exited-bar" role="status">
          <span>终端进程已退出（退出码 {exitCode}）</span>
          <button className="primary" onClick={restartTab}>
            <MaterialIcon name="refresh" size={16} />重启终端
          </button>
        </div>
      )}
      {menu && (
        <TerminalContextMenu
          x={menu.x}
          y={menu.y}
          hasSelection={controller.current?.hasSelection() ?? false}
          running={running}
          layout={layout}
          close={dismissMenu}
          copy={() => { controller.current?.copySelection(); controller.current?.focus(); }}
          paste={() => { controller.current?.pasteClipboard(); controller.current?.focus(); }}
          selectAll={() => { controller.current?.selectAll(); controller.current?.focus(); }}
          clear={() => { controller.current?.clear(); controller.current?.focus(); }}
          restart={restartTab}
          toggleLayout={toggleLayout}
          interrupt={() => { controller.current?.writeRaw('\x03'); controller.current?.focus(); }}
        />
      )}
    </div>
  );
}
