import { useEffect, useRef } from 'react';
import { Terminal } from '@xterm/xterm';
import { FitAddon } from '@xterm/addon-fit';
import '@xterm/xterm/css/xterm.css';
import { call, reportError } from '../../api/tauriClient';
import type { TerminalStream } from './terminalStream';

export function TerminalView({tabId, running, visible, stream}: {tabId: string; running: boolean; visible: boolean; stream: TerminalStream}) {
  const host = useRef<HTMLDivElement>(null);
  const online = useRef(running);
  online.current = running;
  const active = useRef<() => void>(() => {});
  useEffect(() => {
    const element = host.current!;
    const term = new Terminal({cursorBlink: true, scrollback: 5000, fontSize: 14, fontFamily: 'Cascadia Mono, Consolas, monospace'});
    const fit = new FitAddon();
    term.loadAddon(fit);
    term.open(element);
    const detach = stream.attach(tabId, text => term.write(text));
    let inputs = Promise.resolve();
    const input = term.onData(data => {
      if (!online.current) return;
      inputs = inputs.then(() => call('terminal_write_input', {tabId, data})).catch(reportError);
    });
    function resize() {
      if (!element.clientWidth || !element.clientHeight) return;
      fit.fit();
    }
    const sendSize = () => {
      if (online.current && element.clientWidth && element.clientHeight) {
        void call('terminal_resize', {tabId, cols: term.cols, rows: term.rows}).catch(reportError);
      }
    };
    const resized = term.onResize(sendSize);
    const restarted = (e: Event) => { if ((e as CustomEvent<string>).detail === tabId) sendSize(); };
    window.addEventListener('workbench-terminal-restarted', restarted);
    active.current = () => { resize(); sendSize(); term.focus(); };
    const observer = new ResizeObserver(resize);
    observer.observe(element);
    const paint = () => {
      const style = getComputedStyle(document.documentElement);
      term.options.theme = { background: style.getPropertyValue('--pt-terminal-background').trim().slice(0,7) || '#11161e',
        foreground: style.getPropertyValue(style.colorScheme === 'dark' ? '--pt-console-text' : '--pt-text-primary').trim() || '#eef2f8', cursor: style.getPropertyValue('--pt-primary').trim() || '#7777ff' };
    };
    const theme = new MutationObserver(paint);
    theme.observe(document.documentElement, {attributes: true, attributeFilter: ['style']});
    paint(); resize();
    return () => { window.removeEventListener('workbench-terminal-restarted', restarted); observer.disconnect(); theme.disconnect(); detach(); input.dispose(); resized.dispose(); term.dispose(); active.current = () => {}; };
  }, [tabId, stream]);
  useEffect(() => { if (visible) active.current(); }, [visible, running]);
  return <div className="terminal-view" hidden={!visible} ref={host} aria-label="终端会话"/>;
}
