# PopTools FFI JSON RPC Contract (Frozen for Parallel Codex Implementation)

All C++ controllers call `RustBridge::invoke(method, argsJson)` (or `invokeAsync(...)`), which calls `poptools_invoke(handle, method, args_json)` in `crates/poptools-ffi`.

Response format from `poptools_invoke`:
- Success: `{"ok": <json>}`
- Failure: `{"error": {"code": "<domain|platform|infra|io|json|busy|not_found|invalid|conflict|closed|unknown>", "message": "<utf8>"}}`

Push event callback format (`PopToolsEventCallback` -> `RustBridge::appEventReceived(type, payload)`):
Matches `poptools_app::AppEvent` (`#[serde(tag = "type", content = "payload", rename_all = "snake_case")]`):
- `console_delta`: `{ tool_id, reset, trimmed_count, appended: [{ seq, stream, text }] }`
- `execution_state_changed`: `{ tool_id, running, exit_code, status }`
- `execution_capacity_requested`: `{ requested_tool_id, victim_tool_id, victim_title }`
- `terminal_data`: `{ tab_id, data_base64_or_utf8 }`
- `terminal_tabs_changed`: `null`
- `launcher_state_changed`: `null`
- `recording_state_changed`: `{ recording, exporting, message }`
- `plugin_state_changed`: `{ kind, status, progress, message }`
- `video_state_changed`: `null`
- `update_state_changed`: `{ state, version, progress, message }`

---

## RPC Methods (snake_case args)

### 1. Tools, Custom Scripts, Execution & Console
- `list_tools`: `{ "query"?: string, "mode"?: "added_time"|"name"|"usage"|"custom", "section"?: "custom"|"preset" }` -> `ToolDefinition[]`
- `get_tool`: `{ "tool_id": string }` -> `ToolDefinition`
- `create_custom_tool`: `{ "tool": ToolDefinition }` -> `ToolDefinition`
- `update_custom_tool`: `{ "tool": ToolDefinition }` -> `ToolDefinition`
- `delete_custom_tool`: `{ "tool_id": string }` -> `null`
- `reorder_custom_tools`: `{ "ids": string[] }` -> `null`
- `set_tool_sort_mode`: `{ "mode": "added_time"|"name"|"usage"|"custom" }` -> `null`
- `analyze_tool_adb`: `{ "tool_id": string }` -> `{ "uses_adb": bool, "needs_device": bool, "explicit_target": bool }`
- `export_script_clipboard`: `{ "tool_id": string }` -> `string`
- `import_script_clipboard`: `{ "text": string, "replace_id"?: string }` -> `ToolDefinition` (if duplicate without `replace_id`, returns error `code: "conflict"` with message containing existing id, OR supports `inspect_clipboard_import`!)
- `inspect_clipboard_import`: `{ "text": string }` -> `{ "tool": ToolDefinition, "duplicate": bool, "existing_title": string|null }`
- `run_tool`: `{ "tool_id": string, "values": object }` -> `CapacityDecision` (`{"decision":"start"}` | `{"decision":"start_scrcpy"}` | `{"decision":"already_running"}` | `{"decision":"replacement_pending"}` | `{"decision":"replace","victim_id":string}`)
- `stop_tool`: `{ "tool_id": string }` -> `bool`
- `running_tools`: `{}` -> `string[]`
- `confirm_replacement`: `{}` -> `CapacityDecision`
- `cancel_replacement`: `{}` -> `bool`
- `get_console_snapshot`: `{ "tool_id": string }` -> `ConsoleLine[]`
- `clear_console`: `{ "tool_id": string }` -> `ConsoleDelta`
- `parse_parameter_templates`: `{ "command": string, "args"?: string[], "existing"?: ParameterDefinition[] }` -> `ParameterDefinition[]`

### 2. Settings, Themes, Plugins, Python Doctor, Backup, Updater & App Info
- `get_config`: `{}` -> `AppConfigSchema`
- `save_config`: `{ "config": AppConfigSchema }` -> `null`
- `list_themes`: `{}` -> `ThemeSummary[]` (`[{ id, name }]`)
- `get_theme_config`: `{ "theme_id": string }` -> `object | null`
- `list_plugins`: `{}` -> `[{ "kind": "python"|"android"|"powershell", "record": PluginInstallRecord|null, "resolved_path": string|null, "available": bool }]`
- `install_plugin`: `{ "kind": "python"|"android"|"powershell", "package": PluginPackage, "archive"?: string }` -> `PluginInstallRecord`
- `uninstall_plugin`: `{ "kind": "python"|"android"|"powershell" }` -> `null`
- `probe_runtime`: `{ "kind": "python"|"adb"|"scrcpy"|"powershell"|"bash"|"ffmpeg"|"ffprobe" }` -> `string`
- `inspect_python_script`: `{ "path": string }` -> `string[]`
- `export_workspace_backup`: `{ "target": string }` -> `null`
- `import_workspace_backup`: `{ "source": string }` -> `string` (backup dir path)
- `check_for_updates`: `{ "prereleases"?: bool }` -> `UpdateRelease | null`
- `get_app_info`: `{}` -> `{ "product_name": string, "version": string, "data_dir": string, "resources_dir": string, "scripts_dir": string }`
- `get_user_guide`: `{}` -> `object`

### 3. Terminal (ConPTY + Groups + Tabs)
- `terminal_list_tabs`: `{}` -> `TerminalGroupState[]`
- `terminal_create_group`: `{ "title": string, "color": string }` -> `string` (group_id)
- `terminal_update_group`: `{ "group_id": string, "title": string, "color": string, "collapsed": bool }` -> `null`
- `terminal_reorder_group`: `{ "group_id": string, "index": number }` -> `null`
- `terminal_close_group`: `{ "group_id": string }` -> `null`
- `terminal_create_tab`: `{ "group_id": string, "spec": TerminalTabSpec }` -> `string` (tab_id, spawns live PTY immediately)
- `terminal_close_tab`: `{ "tab_id": string }` -> `null`
- `terminal_activate_tab`: `{ "tab_id": string }` -> `null` (also ensures PTY started)
- `terminal_rename_tab`: `{ "tab_id": string, "title": string }` -> `null`
- `terminal_move_tab`: `{ "tab_id": string, "group_id": string, "index": number }` -> `null`
- `terminal_write_input`: `{ "tab_id": string, "data": string }` -> `null`
- `terminal_resize`: `{ "tab_id": string, "cols": number, "rows": number }` -> `null`
- `terminal_restart_tab`: `{ "tab_id": string }` -> `null`
- `terminal_resume_tabs`: `{}` -> `string[]` (error strings if any)

### 4. Presets (Android ADB, Scrcpy, Recording, Video Preview)
- `list_presets`: `{}` -> `PresetDescriptor[]`
- `android_list_devices`: `{}` -> `AdbDevice[]`
- `android_list_displays`: `{ "serial": string }` -> `AndroidDisplay[]`
- `recording_start`: `{ "serial": string }` -> `null`
- `recording_stop`: `{}` -> `string` (staging dir)
- `recording_export`: `{ "parent": string }` -> `string` (exported dir)
- `recording_discard`: `{}` -> `null`
- `recording_status`: `{}` -> `{ "recording": bool, "capture_directory": string|null, "default_output_directory": string }`
- `video_get_state`: `{}` -> `{ "playlist": { "playlist": [{ "path", "name", "position" }], "selected": string|null }, "playback": { "playing", "position", "duration", "fps", "rate", "volume", "resolution" } }`
- `video_add_files`: `{ "files": string[] }` -> `null`
- `video_select`: `{ "index": number }` -> `null`
- `video_remove`: `{ "index": number }` -> `null`
- `video_reorder`: `{ "from": number, "to": number }` -> `null`
- `video_clear`: `{}` -> `null`
- `video_probe`: `{}` -> `VideoMetadata`
- `video_seek`: `{ "seconds": number }` -> `null`
- `video_scrub`: `{ "position": number }` -> `string` (frame_id for `poptools_video_get_frame`)
- `video_step`: `{ "frames": number }` -> `null`
- `video_set_playback`: `{ "setting": {"playing": bool} | {"rate": number} | {"volume": number} | {"resolution": number|null} }` -> `null`
- `video_request_filmstrip`: `{ "times": number[], "height": number }` -> `[{ "time": number, "png_base64": string }]`
- `video_prepare_proxy`: `{ "height": number }` -> `string` (proxy path)

### 5. Floating Launcher State & Geometry
- `launcher_get_state`: `{}` -> `LauncherState`
- `launcher_set_visible`: `{ "visible": bool }` -> `null`
- `launcher_set_expanded`: `{ "expanded": bool }` -> `null`
- `launcher_set_pinned`: `{ "pinned": bool }` -> `null`
- `launcher_set_style`: `{ "style": "default"|"decade"|"zio" }` -> `null`
- `launcher_open_card`: `{ "tool_id": string }` -> `null`
- `launcher_return_card`: `{ "tool_id": string }` -> `null`
- `launcher_close_card`: `{ "tool_id": string }` -> `null`
- `launcher_compute_geometry`: `{ "area": { "x", "y", "width", "height" }, "closed": { "width", "height" }, "expanded": { "width", "height" }, "ratio": number }` -> `[Rect, Rect]`
