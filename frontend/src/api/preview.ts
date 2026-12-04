import { previewLauncher } from './previewLauncher';
import { previewVideo } from './previewVideo';
import { previewExecution } from './previewExecution';
import type { Commands } from './commands';
import type { JsonValue, ToolDefinition } from './types';
import { defaultConfig, persist, presets, samples, stored } from './previewFixtures';
import { previewTerminal } from './previewTerminal';
import { executors, newTool, previewParameters } from '../features/scripts/scriptModel';

const themes = import.meta.glob<JsonValue>('../../../resources/themes/*.json', { eager: true, import: 'default' });
const guide = import.meta.glob<JsonValue>('../../../resources/help/guide.json', {import:'default'});
const config = () => stored('config', defaultConfig);
const tools = () => stored('tools', samples);
const find = (id: string) => {
  const tool = tools().find(t => t.id === id);
  if (!tool) throw new Error('脚本已不存在。');
  return tool;
};
function save(tool: ToolDefinition, create: boolean) {
  if (!tool.title.trim() || !tool.executor.command.trim() || !executors.includes(tool.executor.kind)) throw new Error('请输入脚本名称与外部命令。');
  const list = tools();
  const old = list.find(t => t.id === tool.id);
  if (create ? !!old : old?.revision !== tool.revision) throw { code: 'conflict', message: '脚本标识已存在或脚本已更改。' };
  const next = { ...tool, revision: create ? 1 : tool.revision + 1, parameters: previewParameters(tool) };
  persist('tools', create ? [next, ...list] : list.map(t => t.id === tool.id ? next : t));
  return next;
}
export const preview: Partial<Commands> = {
  ...previewTerminal,
  ...previewExecution(config, find),
  get_config: async () => config(),
  save_config: async ({config}) => persist('config', config),
  list_themes: async () => Object.entries(themes).map(([path, json]) => ({
    id: path.split('/').pop()!.replace('.json', ''), name: (json as {name: string}).name,
  })),
  get_theme_config: async ({themeId}) => themes['../../../resources/themes/' + themeId + '.json'] ?? null,
  list_presets: async () => presets,
  list_tools: async ({query, mode}) => {
    const metadata = config().custom_tools;
    const list = tools().filter(t => [t.title,t.description,t.executor.kind,...t.tags].join(' ').toLowerCase().includes(query?.toLowerCase() || ''));
    switch (mode ?? metadata.sort_mode) {
      case 'name': return list.sort((a,b) => a.title.localeCompare(b.title));
      case 'usage': return list.sort((a,b) => (metadata.usage_count[b.id] || 0) - (metadata.usage_count[a.id] || 0));
      case 'custom': return list.sort((a,b) => metadata.order.indexOf(a.id) - metadata.order.indexOf(b.id));
      default: return list;
    }
  },
  get_tool: async ({toolId}) => find(toolId),
  create_custom_tool: async ({tool}) => save({...tool, id: 'custom.' + crypto.randomUUID()}, true),
  update_custom_tool: async ({tool}) => save(tool, false),
  delete_custom_tool: async ({toolId}) => persist('tools', tools().filter(t => t.id !== toolId)),
  reorder_custom_tools: async ({ids}) => {
    const next = config(); Object.assign(next.custom_tools, {sort_mode: 'custom', order: ids}); persist('config', next);
  },
  set_tool_sort_mode: async ({mode}) => { const next = config(); next.custom_tools.sort_mode = mode; persist('config', next); },
  analyze_tool_adb: async ({toolId}) => {
    const exec = find(toolId).executor;
    const adb = exec.android_device_mode === 'use' || (exec.android_device_mode !== 'none' && /\badb\b/i.test([exec.command,...exec.args,...exec.requirements].join(' ')));
    return {uses_adb: adb, needs_device: adb, explicit_target: false, reason: ''};
  },
  android_list_devices: async () => [],
  export_script_clipboard: async ({toolId}) => {
    const tool = find(toolId);
    const strip = (s: string) => s.replace(/(\$\{[^{}:=]+)([:=])([^{}]*)\}/g, (match, head: string, delimiter: string, value: string) => {
      const [name, kind] = head.slice(2).split('@');
      const options = delimiter === '=' ? name + '=' + value : value;
      const choice = kind === 'choice' || kind === 'radio' || (!kind && options.includes('|'));
      return choice && options.split('|').every(pair => pair.includes('=')) ? match : head + '}';
    });
    const e = tool.executor;
    tool.executor = { ...e, command: strip(e.command), args: e.args.map(strip), cwd: e.cwd && strip(e.cwd), env: Object.fromEntries(Object.entries(e.env).map(([k,v]) => [k,strip(v)])) };
    return JSON.stringify({ format: 'poptools.custom-script', format_version: 1, tool: { ...tool, parameters: tool.parameters.map(({default: _, ...p}) => p) } }, null, 2);
  },
  import_script_clipboard: async ({text}) => {
    const data = JSON.parse(text);
    if (data.format && (data.format !== 'poptools.custom-script' || data.format_version !== 1)) throw new Error('不支持此剪贴板格式。');
    const raw = data.tool ?? data;
    if (typeof raw.title !== 'string' || typeof raw.id !== 'string' || typeof raw.executor?.command !== 'string' || raw.section !== 'custom'
      || (raw.description !== undefined && typeof raw.description !== 'string') || !executors.includes(raw.executor.kind)) throw new Error('剪贴板中没有有效的自定义脚本。');
    const base = newTool();
    return save({...base, ...raw, executor: {...base.executor, ...raw.executor}, origin: 'custom'}, true);
  },
  ...previewLauncher,
  ...previewVideo,
  android_list_displays: async () => [],
  recording_status: async () => ({recording:false,capture_directory:null}),
  list_plugins: async () => (['python','android','powershell'] as const).map(kind => ({kind,record:null})),
  get_user_guide: () => guide['../../../resources/help/guide.json'](),
  get_app_info: async () => ({product_name: 'Pop’s Workbench', version: '2.0.0-alpha.1', data_dir: '浏览器本地存储'}),
};
