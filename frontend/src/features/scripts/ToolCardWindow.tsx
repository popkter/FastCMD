import { useLoad } from '../../shared/useLoad';
import { call } from '../../api/tauriClient';
import type { ToolDefinition } from '../../api/types';
import { ScriptDetailDrawer } from './ScriptDetailDrawer';
import { useExecutionStates } from './useExecutionStates';

export default function ToolCardWindow({toolId}: {toolId: string}) {
  const [tool, refresh] = useLoad<ToolDefinition | null>(toolId, () => call('get_tool', {toolId}), null);
  const states = useExecutionStates();
  return <main className="card-window">{tool ? <ScriptDetailDrawer card key={tool.id + '/' + tool.revision} tool={tool} {...states[tool.id]} onChanged={refresh}/>
    : <p>Loading script…</p>}</main>;
}
