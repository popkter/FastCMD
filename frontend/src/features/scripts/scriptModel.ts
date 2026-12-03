import type { ExecutorKind, ParameterDefinition, ParameterKind, ToolDefinition } from '../../api/types';

export const executors: ExecutorKind[] = ['powershell', 'bash', 'python', 'process', 'batch', 'url'];
export function newTool(): ToolDefinition {
  return {
    schema_version: 1, id: 'custom.draft', revision: 1, origin: 'custom', section: 'custom',
    title: '', description: '', tags: [], editable: true, enabled: true, parameters: [],
    executor: { kind: 'powershell', command: '', args: [], cwd: null, timeout_seconds: 300,
      encoding: 'utf-8', env: {}, requirements: [], android_device_mode: 'auto' },
    presentation: { icon: 'terminal', order: 100, confirm_before_run: false, output_mode: 'console' },
  };
}

const kinds = new Set('text multiline integer number boolean choice radio file directory android_device secret'.split(' '));
// This local preview is advisory. Saving uses the synchronized definitions returned by Rust.
export function previewParameters(tool: ToolDefinition): ParameterDefinition[] {
  const executor = tool.executor;
  const source = [executor.command, ...executor.args, executor.cwd, ...Object.values(executor.env)].join('\n');
  const result = new Map<string, ParameterDefinition>();
  const tokens = source.matchAll(/(?:^[ \t]*(?:var|pval)[ \t]+([^\s:=]+)[ \t]*[:=][ \t]*)?\$\{([^{}\r\n]+)\}/gim);
  for (const match of tokens) {
    const parts = /^([^@:=]+)(?:@([^:=]+))?(?:[:=](.*))?$/.exec(match[2]);
    if (!parts) continue;
    const [, label, suffix, raw = ''] = parts;
    const id = (match[1]?.split('@')[0] || label).trim();
    const existing = tool.parameters.find(p => p.id === id);
    if (result.has(id) && !match[1] && !raw && !suffix) continue;
    const optionText = match[2].includes(':') ? raw : match[2];
    const pairs = optionText.split('|');
    const choice = suffix === 'choice' || suffix === 'radio' || (!suffix && pairs.length > 1);
    const options = choice && pairs.every(s => s.includes('=')) ? pairs.map(pair => {
      const split = pair.indexOf('=');
      return { label: pair.slice(0, split).trim(), value: pair.slice(split + 1).trim() };
    }) : [];
    const kind = suffix === 'dir' ? 'directory' : kinds.has(suffix) ? suffix as ParameterKind
      : options.length ? 'choice' : existing?.kind ?? 'text';
    result.set(id, { id, label: match[1] ? label.trim() : existing?.label ?? label.trim(), kind, required: existing?.required ?? true,
      placeholder: existing?.placeholder ?? '', options,
      default: kind === 'boolean' ? raw.toLowerCase() === 'true' : options[0]?.value ?? raw });
  }
  return [...result.values()];
}
