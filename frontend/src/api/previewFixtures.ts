import { newTool, previewParameters } from '../features/scripts/scriptModel';
import type { AppConfigSchema, ExecutorKind, PresetDescriptor, ToolDefinition } from './types';

const runtime = { provider: 'managed' as const, custom_executable: null, custom_version: '' };
export const defaultConfig: AppConfigSchema = {
  schema_version: 2,
  appearance: { theme_mode: 'system', theme_style: 'material3', language: 'en', last_section: 'custom', console_expanded: true, user_guide_seen: false },
  terminal: { enabled: true, history_list_view_enabled: false, tab_layout: 'horizontal', sidebar_width: 200, open_groups: [] },
  floating_launcher: { enabled: true, style: 'default', position: { screen: '', vertical_ratio: 0.5 }, dock_screen: '' },
  execution: { custom_script_concurrency: 2, default_timeout_seconds: 300, confirm_untrusted_commands: true },
  python: runtime, powershell: runtime, bash: { ...runtime, provider: 'auto' },
  android: { ...runtime, selected_device: '', tool_devices: {}, custom_scrcpy: null },
  update: { skipped_update_version: '', prerelease_updates_enabled: false, last_update_check_at: 0, last_auto_update_check_at: 0, update_check_frequency: 'weekly', pending_update: null },
  custom_tools: { sort_mode: 'added_time', order: [], added_at: {}, usage_count: {}, recent_tools: [] },
};
function sample(id: string, title: string, description: string, kind: ExecutorKind, command: string, tags: string[]) {
  const tool: ToolDefinition = { ...newTool(), id, title, description, tags, executor: { ...newTool().executor, kind, command } };
  tool.parameters = previewParameters(tool);
  return tool;
}
export const samples = [
  sample('custom.inventory', 'Workspace inventory', 'List the files in a project directory.', 'powershell', 'Get-ChildItem -Path "${directory@dir:.}"', ['Filesystem']),
  sample('custom.python', 'Python version', 'Print the version of the active Python interpreter.', 'python', 'import sys\nprint(sys.version)', ['Runtime']),
  sample('custom.git', 'Repository status', 'Inspect the current branch and working tree.', 'bash', 'git status --short --branch', ['Git']),
];
export const presets: PresetDescriptor[] = [
  ['preset.video_preview', 'video_preview', 'VideoPreview'],
  ['preset.android.recording', 'recording', 'AndroidRecording'],
  ['preset.android.scrcpy', 'scrcpy', 'AndroidScrcpy'],
  ['preset.colors', 'colors', 'Colors'],
].map(([tool_id, command, component_key]) => ({ tool_id, command, component_key, keep_alive: command !== 'colors', tray_accessible: true, supports_video_drop: command === 'video_preview' }));

export function stored<T>(key: string, initial: T): T {
  try { return JSON.parse(localStorage.getItem('pt.preview.' + key) || 'null') ?? structuredClone(initial); }
  catch { return structuredClone(initial); }
}
export function persist(key: string, value: unknown) { localStorage.setItem('pt.preview.' + key, JSON.stringify(value)); }
