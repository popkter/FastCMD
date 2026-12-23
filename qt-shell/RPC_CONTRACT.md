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
- `get_tool_catalog`: `{ "mode"?: "added_time"|"name"|"usage"|"custom", "section"?: "custom"|"preset", "parameter_tool_ids"?: string[] }` -> `{ "custom_tools": CustomToolMetadataConfig, "running_tools": string[], "tools": (ToolDefinition & { "adb_analysis": { "uses_adb": bool, "needs_device": bool, "explicit_target": bool, "reason": string } })[], "parameter_values": object }` — one round trip for the whole tool list. `mode` defaults to `custom_tools.sort_mode`; each tool entry is the plain `ToolDefinition` JSON plus an `adb_analysis` object identical to the `analyze_tool_adb` response; `parameter_values` maps each requested tool ID that exists to its effective parameter value object (unknown IDs are skipped, not an error).
- `create_custom_tool`: `{ "tool": ToolDefinition }` -> `ToolDefinition`
- `update_custom_tool`: `{ "tool": ToolDefinition }` -> `ToolDefinition`
- `delete_custom_tool`: `{ "tool_id": string }` -> `null`
- `reorder_custom_tools`: `{ "ids": string[] }` -> `null`
- `set_tool_sort_mode`: `{ "mode": "added_time"|"name"|"usage"|"custom" }` -> `null`
- `analyze_tool_adb`: `{ "tool_id": string }` -> `{ "uses_adb": bool, "needs_device": bool, "explicit_target": bool }`
- `export_script_clipboard`: `{ "tool_id": string }` -> `string`
- `import_script_clipboard`: `{ "text": string, "replace_id"?: string }` -> `ToolDefinition` (if duplicate without `replace_id`, returns error `code: "conflict"` with message containing existing id, OR supports `inspect_clipboard_import`!)
- `inspect_clipboard_import`: `{ "text": string }` -> `{ "tool": ToolDefinition, "duplicate": bool, "existing_title": string|null }`
- `run_tool`: `{ "tool_id": string, "values": object, "expected_revision"?: u32 }` -> `CapacityDecision` (`{"decision":"start"}` | `{"decision":"start_scrcpy"}` | `{"decision":"already_running"}` | `{"decision":"replacement_pending"}` | `{"decision":"replace","victim_id":string}`). A stale `expected_revision` returns `conflict` before execution or replacement.
- `stop_tool`: `{ "tool_id": string }` -> `bool`
- `running_tools`: `{}` -> `string[]`
- `project_scrcpy_display` accepts `{"serial": string, "display_id": number}` and returns `null` on success. The serial must identify a device and the display ID must be an integer from 0 to 2147483647. This starts the projection preset when idle, reuses the same device and display, or waits for its old process to exit before starting the selected target.
- `scrcpy_window_session` returns `{"pid": number, "title": string}` for the active Windows embedded projection, or `null`. Pass `{}` and refresh after projection execution state changes.
- `stop_scrcpy_window_session` accepts `{"pid": number, "title": string}` and returns true when it stops that exact launch. Stale window notifications return false.
- `confirm_replacement`: `{}` -> `CapacityDecision`. Revalidates the requested script before stopping the running task. An edited script returns `conflict`, a deleted script returns `not_found`. Both consume the pending request and leave the running task intact.
- `cancel_replacement`: `{}` -> `bool`
- `get_console_snapshot`: `{ "tool_id": string }` -> `ConsoleLine[]`
- `clear_console`: `{ "tool_id": string }` -> `ConsoleDelta`
- `parse_parameter_templates`: `{ "command": string, "args"?: string[], "existing"?: ParameterDefinition[] }` -> `ParameterDefinition[]`
- `get_parameter_values`: `{ "tool_id": string }` -> effective parameter value object (template defaults plus remembered values; excludes Android device controls)
- `set_parameter_values`: `{ "tool_id": string, "values": object }` -> effective value object; accepts partial updates, ignores unknown/invalid values, persists only differences from defaults; secrets remain session-local.
- `reset_parameter_values`: `{ "tool_id": string, "parameter_id"?: string }` -> effective value object after clearing one or all remembered overrides.
- `save_parameter_defaults`: `{ "tool_id": string, "values": object }` -> `ToolDefinition` (rewrites embedded template defaults via `fastcmd_domain::rewrite_parameter_defaults` and persists updated custom tool)
- `analyze_command_adb`: `{ "kind": string, "command": string, "args"?: string[], "android_device_mode"?: string }` -> `{ "uses_adb": bool, "needs_device": bool, "explicit_target": bool }` (live static ADB analysis for unsaved command drafts in CommandEditorDialog)
- `render_parameter_template`: `{ "command": string, "args"?: string[], "values"?: object }` -> `{ "parameters": ParameterDefinition[], "result": string, "error": string|null }` (interactive Help guide parameter template preview)

### 2. Settings, Themes, Plugins, Python Doctor, Backup, Updater & App Info
- `get_config`: `{}` -> `AppConfigSchema`
- `save_config`: `{ "config": AppConfigSchema }` -> `null`
- `list_themes`: `{}` -> `ThemeSummary[]` (`[{ id, name }]`)
- `get_theme_config`: `{ "theme_id": string }` -> `object | null`
- `list_plugins`: `{}` -> `[{ "kind": "python"|"android"|"powershell"|"ffmpeg", "record": PluginInstallRecord|null, "resolved_path": string|null, "available": bool }]`
- `plugin_latest_package`: `{ "kind": "python"|"android"|"powershell"|"ffmpeg" }` -> `PluginPackage` (discovers latest remote release package matching V1; FFmpeg returns the version pinned in the built-in manifest)
- `install_plugin`: `{ "kind": "python"|"android"|"powershell"|"ffmpeg", "package"?: PluginPackage, "archive"?: string }` -> `PluginInstallRecord` (auto-discovers latest package if `package` omitted; emits `plugin_state_changed` progress events and supports cancellation)
- `plugin_cancel_install`: `{ "kind": "python"|"android"|"powershell"|"ffmpeg" }` -> `bool` (cancels active plugin installation)
- `uninstall_plugin`: `{ "kind": "python"|"android"|"powershell"|"ffmpeg" }` -> `null`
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
- `update_download`: `{ "release": UpdateRelease }` -> `string` (downloads the edition's archive/installer under its asset filename, emits incremental progress, and reuses an existing file only after size/digest validation; HTTPS downloads require a valid SHA-256 from the release or its HTTPS sidecar. Offline `file://` fixtures may omit the digest; a local SHA-256 is persisted for deferred installation.)
- `update_cancel_download`: `{}` -> `bool` (cancels active update download)
- `update_get_pending`: `{}` -> `PendingUpdateInfo | null` (rechecks SemVer against the running version, regular-file location, size and SHA-256 in Rust. Expired/corrupt records are cleared and their files inside `updates_dir` are safely removed. The returned path has no Windows verbatim prefix.)
- `update_clear_pending`: `{}` -> `null` (clears the persisted pending record and the application's cached downloaded path)
- `update_install_and_restart`: `{}` -> `bool` (revalidates the pending package, then launches the hidden installer/apply helper; returns false when no verified newer package remains)
- `get_app_info`: `{}` -> `{ "product_name": string, "version": string, "edition": "bundled"|"clean"|"portable"|"development", "repo_url": "https://github.com/popkter/FastCMD", "data_dir": string, "resources_dir": string, "scripts_dir": string }`
- `get_user_guide`: `{}` -> `object`

`UpdateRelease` keeps the original fields `version`, `name` (asset filename), `url`, `size` (bytes), `sha256` and `checksum_url`. It also contains `release_name` (trimmed release title, falling back to `FastCmd <version>`), `notes` (trimmed Markdown or null), `release_page_url` (HTTPS release page), `published_at` (GitHub timestamp or null), `prerelease` (boolean), and `edition` (`bundled`, `clean`, `portable`, or null). Optional string fields `tag_name`, `fallback_url` and `fallback_checksum_url` retain the selected tag and alternate package/sidecar URLs. All added fields have deserialization defaults for older clients. Releases are selected from `popkter/FastCMD` using the running executable's `edition.json`. Within the newest compatible Windows x64 release, Bundled and Clean prefer `FastCmd-windows-x64-Clean-Setup.exe`, then `FastCmd-windows-x64-Setup.exe`, then `FastCmd-Setup.exe`; Portable strictly matches `FastCmd-windows-x64-Portable.zip`. Development builds prefer Clean, Bundled, Portable, then `FastCmd-Setup.exe`. The release `edition` and supported fallback URLs describe the selected asset, not the running edition (e.g. a Bundled installation selecting Clean returns `edition: "clean"` and the `/downloads/tag/{tag}/clean` proxy route). The controller preserves the complete release object when calling `update_download`.

`check_for_updates` tries GitHub first and requests `https://fastcmd.site/api/releases` only if the primary release check fails; a successful result, including `null`, does not fetch the proxy list. Standard Windows x64 assets pair GitHub URLs with official `/downloads/tag/{tag}/{asset}` URLs for the same tag. Missing SHA-256 values may be resolved through the primary HTTPS sidecar and then its fallback. Package download failure retries the alternate HTTPS URL from zero, clearing partial bytes and hash state, emitting progress `0`, and enforcing the same size and SHA-256 checks. User cancellation never starts a fallback. Source selection is automatic and adds no settings or dialog controls. The website's existing `/api/release` and `/downloads/latest/*` contracts remain unchanged.

`PendingUpdateInfo` is `{ "version": string, "name": string, "path": string, "size": number, "sha256": string }`. It describes a verified local package; it does not replace the richer release metadata already held by the controller. While a check is in progress, its async reply owns UI state. The controller maps Rust `current` to `idle` and `ready` to `downloaded`, and preserves a verified pending package when checking fails or returns that same version.

Pending inspection and clearing return `busy` while a download is active, so validation cannot remove a newly published same-name package before its new integrity record is persisted.

### 3. Terminal (ConPTY + Groups + Tabs)
- `terminal_list_tabs`: `{}` -> `TerminalGroupState[]`
- `terminal_create_group`: `{ "title": string, "color": string, "persistent"?: bool }` -> `string` (group_id; `persistent` defaults to `true`; only persistent groups are saved in `terminal.open_groups`)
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
- `video_probe`: `{}` -> `VideoMetadata`. The optional `preview_color_filter` string defaults to empty. Rust selects a fixed FFmpeg filter for YCgCo inputs. Apply it before scaling the original video only. Scrub proxies already include the conversion.
- `video_seek`: `{ "seconds": number }` -> `null`
- `video_scrub`: `{ "position": number }` -> `string` (frame_id for `fastcmd_video_get_frame`)
- `video_step`: `{ "frames": number }` -> `null`
- `video_set_playback`: `{ "setting": {"playing": bool} | {"rate": number} | {"volume": number} | {"resolution": number|null} }` -> `null`
- `video_request_filmstrip`: `{ "times": number[], "height": number }` -> `[{ "time": number, "png_base64": string }]`
- `video_prepare_proxy`: `{ "height": number }` -> `string` (proxy path)

### 5. Floating Launcher State & Geometry
- `launcher_get_state`: `{}` -> `LauncherState` (`style` is `"panel"|"card"`; the legacy `returning_cards` field and `launcher_return_card` are gone)
- `launcher_set_visible`: `{ "visible": bool }` -> `null`
- `launcher_set_expanded`: `{ "expanded": bool }` -> `null`. Only the `"card"` style can hold `expanded == true`; the call is a no-op for `"panel"`.
- `launcher_set_pinned`: `{ "pinned": bool }` -> `null`
- `launcher_set_style`: `{ "style": "panel"|"card" }` -> `null`. Switching to `"panel"` collapses the drawer (`expanded` becomes `false`). Persisted legacy styles map on load: `"card"`/`"default"` -> `"card"`, `"panel"`/`"decade"`/`"zio"`/unknown -> `"panel"`.
- `launcher_open_card`: `{ "tool_id": string }` -> `null`
- `launcher_close_card`: `{ "tool_id": string }` -> `null`
- `launcher_compute_geometry`: `{ "area": { "x", "y", "width", "height" }, "closed": { "width", "height" }, "expanded": { "width", "height" }, "ratio": number }` -> `[Rect, Rect]` (both styles use the shared edge-drawer geometry: closed notch at the right edge, open drawer to its left)
- `validate_global_hotkey`: `{ "hotkey": string }` -> `{ "valid": bool, "normalized": string, "error": string }`. On success `normalized` is the canonical chord in `Ctrl+Alt+Shift+Win+<Key>` order (e.g. `" ctrl+alt+k "` -> `"Ctrl+Alt+K"`); on failure `normalized` is empty and `error` explains why. Requires at least one modifier and exactly one primary key. Supported primary keys: `A`-`Z`, `0`-`9`, `F1`-`F24`, `Space`, `Tab`, `Enter` (alias `Return`), `Backquote` (aliases `` ` ``/`~`), `Minus`, `Equal`, `BracketLeft`, `BracketRight`, `Backslash`, `Semicolon`, `Quote`, `Comma`, `Period`, `Slash`, `Insert`, `Delete` (alias `Del`), `Home`, `End`, `PageUp` (alias `PgUp`), `PageDown` (alias `PgDown`), `Up`, `Down`, `Left`, `Right`. Reserved system combinations are rejected: `Alt+Tab`, `Alt+F4`, `Ctrl+Alt+Delete`, `Win+L`, `Ctrl+C`, `Ctrl+V`, `Ctrl+X`, `Ctrl+Z`, `Ctrl+A`, `Ctrl+S`, `Ctrl+Shift+Esc`.
