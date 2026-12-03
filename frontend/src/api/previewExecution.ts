import type { Commands } from './commands';
import type { AppConfigSchema, ConsoleLine, ToolDefinition } from './types';
import { emitPreview } from './previewEvents';
import { persist } from './previewFixtures';

export function previewExecution(config: () => AppConfigSchema, find: (id: string) => ToolDefinition) {
  const logs = new Map<string, ConsoleLine[]>();
  const running = new Map<string, number>();
  let pending: {id: string; victim: string} | null = null;
  let seq = 0;
  function output(id: string, text: string) {
    const line = {seq: ++seq, stream: 'stdout', text};
    for (const tool_id of [id, '']) {
      const lines = logs.get(tool_id) ?? [];
      const trimmed_count = Math.max(0, lines.length + 1 - 10_000);
      lines.splice(0, trimmed_count);
      lines.push(line);
      logs.set(tool_id, lines);
      emitPreview({type: 'console_delta', payload: {tool_id, reset: false, trimmed_count, appended: [line]}});
    }
  }
  function finish(id: string, stopped: boolean) {
    const timer = running.get(id);
    if (timer === undefined) return false;
    window.clearTimeout(timer);
    running.delete(id);
    const status = stopped ? 'Stopped' : 'Preview finished';
    output(id, status);
    emitPreview({type: 'execution_state_changed', payload: {tool_id: id, running: false, status, exit_code: stopped ? null : 0}});
    return true;
  }
  function start(id: string) {
    const tool = find(id);
    const next = config();
    next.custom_tools.usage_count[id] = (next.custom_tools.usage_count[id] ?? 0) + 1;
    persist('config', next);
    const timer = window.setTimeout(() => finish(id, false), 1800);
    running.set(id, timer);
    emitPreview({type: 'execution_state_changed', payload: {tool_id: id, running: true, status: 'Preview running', exit_code: null}});
    output(id, 'Preview run · ' + tool.title + ' (desktop runtime required for execution)');
  }
  return {
    run_tool: async ({toolId}) => {
      if (running.has(toolId)) return {decision: 'already_running'};
      if (pending) return {decision: 'replacement_pending'};
      const victim = running.keys().next().value;
      if (victim && running.size >= config().execution.custom_script_concurrency) {
        pending = {id: toolId, victim};
        emitPreview({type: 'execution_capacity_requested', payload: {requested_tool_id: toolId, victim_tool_id: victim, victim_title: find(victim).title}});
        return {decision: 'replace', victim_id: victim};
      }
      start(toolId);
      return {decision: 'start'};
    },
    confirm_replacement: async () => {
      if (!pending) throw new Error('No pending replacement.');
      const {id, victim} = pending; pending = null;
      if (running.size >= config().execution.custom_script_concurrency) finish(victim, true);
      start(id);
      return {decision: 'start'};
    },
    cancel_replacement: async () => { const hadPending = Boolean(pending); pending = null; return hadPending; },
    stop_tool: async ({toolId}) => finish(toolId, true),
    get_console_snapshot: async ({toolId}) => [...(logs.get(toolId) ?? [])],
    clear_console: async ({toolId}) => {
      logs.delete(toolId);
      const delta = {tool_id: toolId, reset: true, trimmed_count: 0, appended: []};
      emitPreview({type: 'console_delta', payload: delta});
      return delta;
    },
  } satisfies Partial<Commands>;
}
