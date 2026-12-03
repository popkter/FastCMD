export type JsonValue = null | boolean | number | string | JsonValue[] | { [key: string]: JsonValue };
export type Values = Record<string, JsonValue>;
export type ParameterChoice = string | ParameterOption;
export type TerminalTab = TerminalTabState;
export type TerminalGroup = TerminalGroupState;
export type WorkArea = Rect;
export type PlaybackSetting = { playing: boolean } | { rate: number } | { volume: number } | { resolution: number | null };
export type CapacityDecision = { decision: 'start' | 'start_scrcpy' | 'already_running' | 'replacement_pending' } | { decision: 'replace'; victim_id: string };
export interface PluginStatus { kind: PluginKind; record: PluginInstallRecord | null }
export interface AppInfo { product_name: string; version: string; data_dir: string }
export interface CommandError { code: string; message: string }
export type AppEvent =
  | { type: 'console_delta'; payload: ConsoleDelta }
  | { type: 'execution_state_changed'; payload: { tool_id: string; running: boolean; exit_code: number | null; status: string } }
  | { type: 'execution_capacity_requested'; payload: { requested_tool_id: string; victim_tool_id: string; victim_title: string } }
  | { type: 'terminal_data'; payload: { tab_id: string; data_base64_or_utf8: string } }
  | { type: 'terminal_tabs_changed' | 'launcher_state_changed' | 'video_state_changed' }
  | { type: 'recording_state_changed'; payload: { recording: boolean; exporting: boolean; message: string } }
  | { type: 'plugin_state_changed'; payload: { plugin: PluginKind; busy: boolean; status: string } }
  | { type: 'update_state_changed'; payload: { state: string; version: string | null; progress: number | null } };

export type ToolOrigin = 'builtin' | 'override' | 'custom';

export type ToolSection = 'preset' | 'custom';

export type ExecutorKind = 'internal' | 'process' | 'python' | 'powershell' | 'bash' | 'batch' | 'url';

export type AndroidDeviceMode = 'auto' | 'use' | 'none';

export type ParameterKind = 'text' | 'multiline' | 'integer' | 'number' | 'boolean' | 'choice' | 'radio' | 'file' | 'directory' | 'android_device' | 'secret';

export type ThemeMode = 'system' | 'light' | 'dark';

export type LauncherStyle = 'default' | 'decade' | 'zio';

export type TerminalTabLayout = 'horizontal' | 'vertical';

export type UpdateCheckFrequency = 'daily' | 'weekly' | 'never' | 'startup';

export type ToolSortMode = 'added_time' | 'name' | 'usage' | 'custom';

export type PluginKind = 'python' | 'android' | 'powershell';

export type RuntimeSourceKind = 'managed' | 'custom' | 'auto';

export type HashAlgorithm = 'sha256' | 'sha512';

export type Executable = 'python' | 'adb' | 'scrcpy' | 'powershell' | 'bash';

export interface ParameterOption {
  label: string;
  value: string;
}

export interface ParameterDefinition {
  id: string;
  label: string;
  kind: ParameterKind;
  required: boolean;
  default: JsonValue;
  placeholder: string;
  options: ParameterChoice[];
}

export interface ExecutorDefinition {
  kind: ExecutorKind;
  command: string;
  args: string[];
  cwd: string | null;
  timeout_seconds: number | null;
  encoding: string;
  env: Record<string, string>;
  requirements: string[];
  android_device_mode: AndroidDeviceMode;
}

export interface PresentationDefinition {
  icon: string;
  order: number;
  confirm_before_run: boolean;
  output_mode: string;
}

export interface ToolDefinition {
  schema_version: number;
  id: string;
  revision: number;
  origin: ToolOrigin;
  section: ToolSection;
  title: string;
  description: string;
  tags: string[];
  editable: boolean;
  enabled: boolean;
  executor: ExecutorDefinition;
  parameters: ParameterDefinition[];
  presentation: PresentationDefinition;
}

export interface FloatingPositionConfig {
  screen: string;
  vertical_ratio: number;
}

export interface PendingUpdateRecord {
  version: string;
  file_name: string;
  size: number;
  sha256: string;
}

export interface AppearanceConfig {
  theme_mode: ThemeMode;
  theme_style: string;
  language: string;
  last_section: ToolSection;
  console_expanded: boolean;
  user_guide_seen: boolean;
}

export interface TerminalTabSpec {
  title: string;
  directory: string;
  active: boolean;
}

export interface TerminalGroupSpec {
  collapsed: boolean;
  title: string;
  color: string;
  tabs: TerminalTabSpec[];
}

export interface TerminalConfig {
  enabled: boolean;
  history_list_view_enabled: boolean;
  tab_layout: TerminalTabLayout;
  sidebar_width: number;
  open_groups: TerminalGroupSpec[];
}

export interface FloatingLauncherConfig {
  enabled: boolean;
  style: LauncherStyle;
  position: FloatingPositionConfig;
  dock_screen: string;
}

export interface ExecutionConfig {
  custom_script_concurrency: number;
  default_timeout_seconds: number;
  confirm_untrusted_commands: boolean;
}

export interface RuntimeSourceConfig {
  provider: RuntimeSourceKind;
  custom_executable: string | null;
  custom_version: string;
}

export interface AndroidConfig extends RuntimeSourceConfig {
  selected_device: string;
  tool_devices: Record<string, string>;
  custom_scrcpy: string | null;
}

export interface UpdateConfig {
  skipped_update_version: string;
  prerelease_updates_enabled: boolean;
  last_update_check_at: number;
  last_auto_update_check_at: number;
  update_check_frequency: UpdateCheckFrequency;
  pending_update: PendingUpdateRecord | null;
}

export interface CustomToolMetadataConfig {
  sort_mode: ToolSortMode;
  order: string[];
  added_at: Record<string, number>;
  usage_count: Record<string, number>;
  recent_tools: string[];
}

export interface AppConfigSchema {
  schema_version: number;
  appearance: AppearanceConfig;
  terminal: TerminalConfig;
  floating_launcher: FloatingLauncherConfig;
  execution: ExecutionConfig;
  python: RuntimeSourceConfig;
  powershell: RuntimeSourceConfig;
  bash: RuntimeSourceConfig;
  android: AndroidConfig;
  update: UpdateConfig;
  custom_tools: CustomToolMetadataConfig;
}

export interface PluginPackage {
  version: string;
  url: string;
  digest: string;
  algorithm: HashAlgorithm;
  inner: string;
}

export interface PluginInstallRecord {
  removed: boolean;
  directory?: string;
  package?: PluginPackage;
}

export interface AdbAnalysis {
  uses_adb: boolean;
  needs_device: boolean;
  explicit_target: boolean;
  reason: string;
}

export interface ConsoleLine {
  seq: number;
  text: string;
  stream: string;
}

export interface ConsoleDelta {
  tool_id: string;
  reset: boolean;
  trimmed_count: number;
  appended: ConsoleLine[];
}

export interface TerminalTabState extends TerminalTabSpec {
  id: string;
  running: boolean;
  exit_code: number | null;
}

export interface TerminalGroupState {
  id: string;
  title: string;
  color: string;
  collapsed: boolean;
  tabs: TerminalTabState[];
}

export interface PresetDescriptor {
  tool_id: string;
  command: string;
  component_key: string;
  keep_alive: boolean;
  tray_accessible: boolean;
  supports_video_drop: boolean;
}

export interface ForegroundWindowInfo {
  pid: number;
  handle: number;
  title: string;
}

export interface LauncherState {
  visible: boolean;
  expanded: boolean;
  pinned: boolean;
  style: LauncherStyle;
  open_cards: string[];
  returning_cards: string[];
  foreground: ForegroundWindowInfo | null;
}

export interface PlaylistEntry {
  path: string;
  name: string;
  position: number;
}

export interface Playlist {
  playlist: PlaylistEntry[];
  selected: string | null;
}

export interface PlaybackState {
  playing: boolean;
  position: number;
  duration: number | null;
  fps: number;
  rate: number;
  volume: number;
  resolution: number | null;
}

export interface VideoState {
  playlist: Playlist;
  playback: PlaybackState;
}

export interface AdbDevice {
  serial: string;
  state: string;
  model: string | null;
  product: string | null;
  device: string | null;
  transport_id: number | null;
}

export interface AndroidDisplay {
  id: number;
  name: string | null;
  resolution: [number, number] | null;
}

export interface ThemeSummary {
  id: string;
  name: string;
}

export interface RecordingStatus {
  recording: boolean;
  capture_directory: string | null;
}

export interface CachedFrame {
  width: number;
  height: number;
  timestamp_secs: number;
  bytes: number[];
}

export interface UpdateRelease {
  version: string;
  name: string;
  url: string;
  size: number;
  sha256: string | null;
  checksum_url: string | null;
}

export interface Size {
  width: number;
  height: number;
}

export interface Rect {
  x: number;
  y: number;
  width: number;
  height: number;
}
