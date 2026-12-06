# FastCmd FFI JSON RPC Contract

All C++ controllers call `RustBridge::invoke(method, argsJson)` (or `invokeAsync(...)`), which calls `fastcmd_invoke(handle, method, args_json)` in `crates/fastcmd-ffi`.

Response format from `fastcmd_invoke`:
- Success: `{"ok": <json>}`
- Failure: `{"error": {"code": "<domain|platform|infra|io|json|busy|not_found|invalid|conflict|closed|unknown>", "message": "<utf8>"}}`

Push event callback format (`FastCmdEventCallback` -> `RustBridge::appEventReceived(type, payload)`):
Matches `fastcmd_app::AppEvent` (`#[serde(tag = "type", content = "payload", rename_all = "snake_case")]`):
- `console_delta`: `{ tool_id, reset, trimmed_count, appended: [{ seq, stream, text }] }`
- `execution_state_changed`: `{ tool_id, running, exit_code, status }`
- `execution_capacity_requested`: `{ requested_tool_id, victim_tool_id, victim_title }`
- `terminal_data`: `{ tab_id, data_base64_or_utf8 }`
- `terminal_tabs_changed`: `null`
- `launcher_state_changed`: `null`
- `recording_state_changed`: `{ recording, exporting, message }`
- `plugin_state_changed`: `{ plugin, busy, status }` (download progress may be encoded as `downloading:<percent>` in status)
- `video_state_changed`: `null`
- `update_state_changed`: `{ state, version, progress }`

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
- `project_scrcpy_display` accepts `{"serial": string, "display_id": number}` and returns `null` on success. The serial must identify a device and the display ID must be an integer from 0 to 2147483647. This starts the projection preset when idle, reuses the same device and display, or waits for its old process to exit before starting the selected target.
- `scrcpy_window_session` returns `{"pid": number, "title": string}` for the active Windows embedded projection, or `null`. Pass `{}` and refresh after projection execution state changes.
- `stop_scrcpy_window_session` accepts `{"pid": number, "title": string}` and returns true when it stops that exact launch. Stale window notifications return false.
- `confirm_replacement`: `{}` -> `CapacityDecision`
- `cancel_replacement`: `{}` -> `bool`
- `get_console_snapshot`: `{ "tool_id": string }` -> `ConsoleLine[]`
- `clear_console`: `{ "tool_id": string }` -> `ConsoleDelta`
- `parse_parameter_templates`: `{ "command": string, "args"?: string[], "existing"?: ParameterDefinition[] }` -> `ParameterDefinition[]`
- `save_parameter_defaults`: `{ "tool_id": string, "values": object }` -> `ToolDefinition` (rewrites embedded template defaults via `fastcmd_domain::rewrite_parameter_defaults` and persists updated custom tool)
- `analyze_command_adb`: `{ "kind": string, "command": string, "args"?: string[], "android_device_mode"?: string }` -> `{ "uses_adb": bool, "needs_device": bool, "explicit_target": bool }` (live static ADB analysis for unsaved command drafts in CommandEditorDialog)
- `render_parameter_template`: `{ "command": string, "args"?: string[], "values"?: object }` -> `{ "parameters": ParameterDefinition[], "result": string, "error": string|null }` (interactive Help guide parameter template preview)

### 2. Settings, Themes, Plugins, Python Doctor, Backup, Updater & App Info
- `get_config`: `{}` -> `AppConfigSchema`
- `save_config`: `{ "config": AppConfigSchema }` -> `null`
- `list_themes`: `{}` -> `ThemeSummary[]` (`[{ id, name }]`)
- `get_theme_config`: `{ "theme_id": string }` -> `object | null`
- `list_plugins`: `{}` -> `[{ "kind": "python"|"android"|"powershell"|"ffmpeg", "record": PluginInstallRecord|null, "resolved_path": string|null, "available": bool }]`
- `plugin_latest_package`: `{ "kind": "python"|"android"|"powershell" }` -> `PluginPackage` (discovers latest remote release package matching V1)
- `install_plugin`: `{ "kind": "python"|"android"|"powershell", "package"?: PluginPackage, "archive"?: string }` -> `PluginInstallRecord` (auto-discovers latest package if `package` omitted; emits `plugin_state_changed` progress events and supports cancellation)
- `plugin_cancel_install`: `{ "kind": "python"|"android"|"powershell" }` -> `bool` (cancels active plugin installation)
- `uninstall_plugin`: `{ "kind": "python"|"android"|"powershell" }` -> `null`
- `android_stop_services`: `{}` -> `null` (runs `adb kill-server` and stops background Android/scrcpy services)
- `probe_runtime`: `{ "kind": "python"|"adb"|"scrcpy"|"powershell"|"bash"|"ffmpeg"|"ffprobe" }` -> `string`
- `get_media_runtime`: `{}` -> `{ "ffmpeg": string, "ffprobe": string }` (absolute paths from the same managed FFmpeg plugin installation). Missing or incomplete plugins return an install/repair error without blocking application startup. Bundled includes offline seeds for all plugins, including FFmpeg, and activates them at startup. Clean and Portable install FFmpeg on demand through `install_plugin` with `kind: "ffmpeg"`. Media `probe_runtime` still returns a version banner. FFmpeg does not use a custom runtime configuration section.
- `video_acquire_runtime`: `{}` -> the same pair of paths, holding an idempotent desktop usage lease. Qt must acquire before starting decoders. Plugin install/update/repair/uninstall are rejected while this lease or any Rust media job is active, including across processes.
- `video_release_runtime`: `{}` -> `null`. Qt must stop its audio, stream, seek and warm workers before releasing. Rust metadata, frame, filmstrip and proxy jobs hold independent leases until completion; this call does not cancel them.
- `inspect_python_script`: `{ "path": string }` -> `string[]`
- `python_doctor_check`: `{ "path"?: string, "source"?: string }` -> `{ "imports": string[], "missing": string[], "interpreter": string|null, "error": string|null }` (parses imports and probes active Python interpreter for actual missing packages)
- `python_install_dependencies`: `{ "packages": string[] }` -> `null` (runs `pip install` via active Python interpreter, emits `plugin_state_changed` status events, supports cancellation)
- `python_cancel_install`: `{}` -> `bool` (cancels active Python dependency installation)
- `export_workspace_backup`: `{ "target": string }` -> `null`
- `import_workspace_backup`: `{ "source": string }` -> `string` (backup dir path)
- `check_for_updates`: `{ "prereleases"?: bool }` -> `UpdateRelease | null`
- `update_download`: `{ "release": UpdateRelease }` -> `string` (downloads release archive/installer with streaming `update_state_changed` progress & SHA-256 verification if digest provided, returns local path)
- `update_cancel_download`: `{}` -> `bool` (cancels active update download)
- `update_install_and_restart`: `{}` -> `bool` (launches downloaded installer / schedules apply script for restart)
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
- `android_list_processes`: `{ "serial": string }` -> `[{ "pid": number, "name": string, "user": string }]` (runs `adb -s <serial> shell ps -A` with fallback `ps`)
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
- `video_scrub`: `{ "position": number }` -> `string` (frame_id for `fastcmd_video_get_frame`)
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
