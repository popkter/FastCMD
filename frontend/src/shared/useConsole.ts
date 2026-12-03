import { useEffect, useMemo, useReducer } from 'react';
import { call, release, reportError, subscribe } from '../api/tauriClient';
import type { ConsoleDelta } from '../api/types';
import { ConsoleRing } from './consoleRing';

export function useConsole(toolId: string) {
  const ring = useMemo(() => new ConsoleRing(), [toolId]);
  const [version, changed] = useReducer(n => n + 1, 0);
  useEffect(() => {
    let alive = true;
    let generation = 0;
    let pending: ConsoleRing | undefined;
    let resetDuringSnapshot = false;
    let lastSeq = 0;
    function delta(d: ConsoleDelta) {
      if (!alive || d.tool_id !== toolId) return;
      if (pending) { pending.apply(d); resetDuringSnapshot ||= d.reset; return; }
      // Events already present in the initial snapshot include their eviction.
      if (!d.reset && d.appended.length && d.appended.at(-1)!.seq <= lastSeq) return;
      ring.apply(d);
      lastSeq = d.appended.at(-1)?.seq ?? lastSeq;
      changed();
    }
    async function hydrate() {
      if (!alive) return;
      const request = ++generation;
      const buffered = new ConsoleRing(ring.capacity);
      pending = buffered; resetDuringSnapshot = false;
      try {
        const snapshot = await call('get_console_snapshot', {toolId});
        if (!alive || generation !== request) return;
        ring.apply({reset: true, trimmed_count: 0, appended: resetDuringSnapshot ? [] : snapshot});
        const watermark = ring.at(ring.length - 1)?.seq ?? 0;
        for (let i = 0; i < buffered.length; i++) {
          const line = buffered.at(i)!;
          if (line.seq > watermark) ring.apply({reset: false, trimmed_count: 0, appended: [line]});
        }
        lastSeq = ring.at(ring.length - 1)?.seq ?? 0;
        changed();
      } finally { if (generation === request) pending = undefined; }
    }
    const deltas = subscribe('console://delta', delta);
    const gaps = subscribe('poptools://lagged', () => { void hydrate().catch(reportError); });
    Promise.all([deltas, gaps]).then(hydrate).catch(reportError);
    return () => { alive = false; release(deltas)(); release(gaps)(); };
  }, [toolId, ring]);
  return {ring, version};
}
