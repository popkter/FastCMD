import type {
  LauncherState,
  LauncherStyle,
  WorkArea,
  Size,
  Rect,
  PresetDescriptor,
  AdbDevice,
  AndroidDisplay,
  RecordingStatus,
  VideoState,
  PlaybackSetting,
  CachedFrame,
  ToolSortMode,
  ToolDefinition,
  AdbAnalysis,
  JsonValue,
  CapacityDecision,
  ConsoleLine,
  ConsoleDelta,
  AppConfigSchema,
  ThemeSummary,
  PluginStatus,
  PluginKind,
  PluginPackage,
  PluginInstallRecord,
  Executable,
  UpdateRelease,
  AppInfo,
  TerminalGroupState,
  TerminalTabSpec,
} from './types';

export interface Commands {
  launcher_get_state(): Promise<LauncherState>;
  launcher_set_visible(args: { visible: boolean }): Promise<void>;
  launcher_set_expanded(args: { expanded: boolean }): Promise<void>;
  launcher_set_pinned(args: { pinned: boolean }): Promise<void>;
  launcher_set_style(args: { style: LauncherStyle }): Promise<void>;
  launcher_open_card(args: { toolId: string }): Promise<void>;
  launcher_return_card(args: { toolId: string }): Promise<void>;
  launcher_close_card(args: { toolId: string }): Promise<void>;
  launcher_compute_geometry(args: { area: WorkArea; closed: Size; expanded: Size; ratio: number }): Promise<[Rect, Rect]>;
  list_presets(): Promise<PresetDescriptor[]>;
  android_list_devices(): Promise<AdbDevice[]>;
  android_list_displays(args: { serial: string }): Promise<AndroidDisplay[]>;
  recording_start(args: { serial: string }): Promise<void>;
  recording_stop(): Promise<string>;
  recording_export(args: { parent: string }): Promise<string>;
  recording_status(): Promise<RecordingStatus>;
  video_get_state(): Promise<VideoState>;
  video_open_source(): Promise<string>;
  video_probe(): Promise<void>;
  video_add_files(args: { files: string[] }): Promise<void>;
  video_select(args: { index: number }): Promise<void>;
  video_remove(args: { index: number }): Promise<void>;
  video_seek(args: { seconds: number }): Promise<void>;
  video_scrub(args: { position: number }): Promise<string>;
  video_step(args: { frames: number }): Promise<void>;
  video_request_filmstrip(args: { times: number[]; height: number }): Promise<[number, number[]][]>;
  video_prepare_proxy(args: { height: number }): Promise<string>;
  video_set_playback(args: { setting: PlaybackSetting }): Promise<void>;
  video_extract_frame(args: { frameId: string }): Promise<CachedFrame>;
  list_tools(args: { query?: string | null; mode?: ToolSortMode | null }): Promise<ToolDefinition[]>;
  get_tool(args: { toolId: string }): Promise<ToolDefinition>;
  create_custom_tool(args: { tool: ToolDefinition }): Promise<ToolDefinition>;
  update_custom_tool(args: { tool: ToolDefinition }): Promise<ToolDefinition>;
  delete_custom_tool(args: { toolId: string }): Promise<void>;
  reorder_custom_tools(args: { ids: string[] }): Promise<void>;
  set_tool_sort_mode(args: { mode: ToolSortMode }): Promise<void>;
  analyze_tool_adb(args: { toolId: string }): Promise<AdbAnalysis>;
  export_script_clipboard(args: { toolId: string }): Promise<string>;
  import_script_clipboard(args: { text: string }): Promise<ToolDefinition>;
  run_tool(args: { toolId: string; values: Record<string, JsonValue> }): Promise<CapacityDecision>;
  stop_tool(args: { toolId: string }): Promise<boolean>;
  confirm_replacement(): Promise<CapacityDecision>;
  cancel_replacement(): Promise<boolean>;
  get_console_snapshot(args: { toolId: string }): Promise<ConsoleLine[]>;
  clear_console(args: { toolId: string }): Promise<ConsoleDelta>;
  open_tool_card_window(args: { toolId: string }): Promise<void>;
  get_config(): Promise<AppConfigSchema>;
  save_config(args: { config: AppConfigSchema }): Promise<void>;
  list_themes(): Promise<ThemeSummary[]>;
  get_theme_config(args: { themeId: string }): Promise<JsonValue | null>;
  list_plugins(): Promise<PluginStatus[]>;
  install_plugin(args: { kind: PluginKind; package: PluginPackage; archive?: string | null }): Promise<PluginInstallRecord>;
  uninstall_plugin(args: { kind: PluginKind }): Promise<void>;
  probe_runtime(args: { kind: Executable }): Promise<string>;
  inspect_python_script(args: { path: string }): Promise<string[]>;
  export_workspace_backup(args: { target: string }): Promise<void>;
  import_workspace_backup(args: { source: string }): Promise<string>;
  check_for_updates(args: { prereleases?: boolean | null }): Promise<UpdateRelease | null>;
  get_app_info(): Promise<AppInfo>;
  get_user_guide(): Promise<JsonValue>;
  terminal_list_tabs(): Promise<TerminalGroupState[]>;
  terminal_create_tab(args: { groupId: string; spec: TerminalTabSpec }): Promise<string>;
  terminal_close_tab(args: { tabId: string }): Promise<void>;
  terminal_activate_tab(args: { tabId: string }): Promise<void>;
  terminal_rename_tab(args: { tabId: string; title: string }): Promise<void>;
  terminal_write_input(args: { tabId: string; data: string }): Promise<void>;
  terminal_resize(args: { tabId: string; cols: number; rows: number }): Promise<void>;
  terminal_restart_tab(args: { tabId: string }): Promise<void>;
  terminal_create_group(args: { title: string; color: string }): Promise<string>;
  terminal_update_group(args: { groupId: string; title: string; color: string; collapsed: boolean }): Promise<void>;
  terminal_move_tab_to_group(args: { tabId: string; groupId: string; index: number }): Promise<void>;
}

