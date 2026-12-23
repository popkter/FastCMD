#![allow(clippy::unwrap_used, clippy::expect_used)]

use fastcmd_ffi::*;
use serde_json::{json, Value};
use std::{
    ffi::{c_char, c_void, CStr, CString},
    path::Path,
    ptr,
    sync::mpsc::{self, Sender},
    time::{Duration, Instant},
};

struct Handle(*mut FastCmdHandle);

impl Drop for Handle {
    fn drop(&mut self) {
        unsafe { fastcmd_destroy(self.0) };
    }
}

impl Handle {
    fn invoke(&self, method: &str, args: Value) -> Value {
        let method = CString::new(method).unwrap();
        let args = CString::new(args.to_string()).unwrap();
        let result = unsafe { fastcmd_invoke(self.0, method.as_ptr(), args.as_ptr()) };
        let reply = take_string(result);
        serde_json::from_str(&reply).unwrap()
    }

    fn ok(&self, method: &str, args: Value) -> Value {
        let result = self.invoke(method, args);
        result
            .get("ok")
            .unwrap_or_else(|| panic!("{method}: {result}"))
            .clone()
    }
}

fn take_string(ptr: *mut c_char) -> String {
    assert!(!ptr.is_null());
    let value = unsafe { CStr::from_ptr(ptr) }.to_str().unwrap().to_owned();
    unsafe { fastcmd_free_string(ptr) };
    value
}

extern "C" fn event_callback(context: *mut c_void, event: *const c_char) {
    let sender = unsafe { &*context.cast::<Sender<String>>() };
    let event = unsafe { CStr::from_ptr(event) };
    if let Ok(event) = event.to_str() {
        let _ = sender.send(event.to_owned());
    }
}

#[test]
fn ffi_smoke() {
    let data = tempfile::tempdir().unwrap();
    let resources = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../resources");
    let resources = CString::new(resources.to_str().unwrap()).unwrap();
    let data_dir = CString::new(data.path().to_str().unwrap()).unwrap();
    let (sender, receiver) = mpsc::channel::<String>();
    let mut error = ptr::null_mut();
    let raw = unsafe {
        fastcmd_create(
            resources.as_ptr(),
            data_dir.as_ptr(),
            Some(event_callback),
            ptr::from_ref(&sender).cast_mut().cast(),
            &mut error,
        )
    };
    if raw.is_null() {
        panic!("create: {}", take_string(error));
    }
    let handle = Handle(raw);
    assert!(error.is_null());

    let tools = handle.ok("list_tools", json!({}));
    assert!(tools.is_array());
    let presets = handle.ok("list_presets", json!({}));
    let ids: Vec<_> = presets
        .as_array()
        .unwrap()
        .iter()
        .map(|preset| preset["tool_id"].as_str().unwrap())
        .collect();
    assert_eq!(
        ids,
        [
            "preset.android.recording",
            "preset.android.scrcpy",
            "preset.colors",
            "preset.video_preview",
        ]
    );
    let preset_tools = handle.ok("list_tools", json!({"section": "preset", "mode": "name"}));
    assert_eq!(preset_tools.as_array().unwrap().len(), 4);
    assert!(preset_tools
        .as_array()
        .unwrap()
        .iter()
        .all(|tool| tool["section"] == "preset"));
    assert_eq!(
        handle.ok("list_tools", json!({"section": "custom"})),
        json!([])
    );

    assert!(handle.ok("get_config", json!({}))["appearance"].is_object());
    let themes = handle.ok("list_themes", json!({}));
    assert!(themes
        .as_array()
        .unwrap()
        .iter()
        .any(|theme| theme["id"] == "material3"));
    let parameters = handle.ok(
        "parse_parameter_templates",
        json!({
            "command": "echo ${Name:World}",
            "args": ["${Input@file}"]
        }),
    );
    let parameters = parameters.as_array().unwrap();
    assert_eq!(parameters.len(), 2);
    assert_eq!(parameters[0]["label"], "Name");
    assert_eq!(parameters[0]["default"], "World");
    assert_eq!(parameters[1]["label"], "Input");
    assert_eq!(parameters[1]["kind"], "file");

    let tool = handle.ok(
        "create_custom_tool",
        json!({
            "tool": {
                "id": "custom.example",
                "section": "custom",
                "title": "Original title",
                "executor": {"kind": "process", "command": "echo"}
            }
        }),
    );
    let id = tool["id"].as_str().unwrap();
    let exported = handle.ok("export_script_clipboard", json!({"tool_id": id}));
    let text = exported.as_str().unwrap();
    let inspection = handle.ok("inspect_clipboard_import", json!({"text": text}));
    assert_eq!(inspection["duplicate"], true);
    assert_eq!(inspection["existing_title"], "Original title");
    assert_eq!(
        handle.invoke("import_script_clipboard", json!({"text": text}))["error"]["code"],
        "conflict"
    );
    let mut modified = inspection["tool"].clone();
    modified["title"] = json!("Replacement title");
    let replaced = handle.ok(
        "import_script_clipboard",
        json!({
            "text": modified.to_string(), "replace_id": id
        }),
    );
    assert_eq!(replaced["id"], id);
    assert_eq!(replaced["title"], "Replacement title");
    assert_eq!(replaced["revision"], 2);
    assert_eq!(
        handle
            .ok(
                "list_tools",
                json!({"section": "custom", "query": "Replacement"})
            )
            .as_array()
            .unwrap()
            .len(),
        1
    );

    let plugins = handle.ok("list_plugins", json!({}));
    assert_eq!(plugins.as_array().unwrap().len(), 4);
    for plugin in plugins.as_array().unwrap() {
        assert!(plugin.get("record").is_some());
        assert!(plugin.get("resolved_path").is_some());
        assert_eq!(plugin["available"], plugin["resolved_path"].is_string());
    }
    let group = handle.ok(
        "terminal_create_group",
        json!({"title": "Test", "color": "blue"}),
    );
    let groups = handle.ok("terminal_list_tabs", json!({}));
    let group = groups
        .as_array()
        .unwrap()
        .iter()
        .find(|g| g["id"] == group)
        .unwrap();
    assert_eq!(group["title"], "Test");
    assert_eq!(group["tabs"], json!([]));
    let launcher = handle.ok("launcher_get_state", json!({}));
    assert!(launcher["visible"].is_boolean());
    assert!(launcher["open_cards"].is_array());
    assert_eq!(launcher["style"], "panel");
    assert!(launcher.get("returning_cards").is_none());
    for style in ["card", "panel"] {
        handle.ok("launcher_set_style", json!({"style": style}));
        assert_eq!(handle.ok("launcher_get_state", json!({}))["style"], style);
    }
    // The panel drawer cannot expand; only the card style holds an open drawer.
    handle.ok("launcher_set_style", json!({"style": "card"}));
    handle.ok("launcher_set_expanded", json!({"expanded": true}));
    assert_eq!(handle.ok("launcher_get_state", json!({}))["expanded"], true);
    let geometry = handle.ok(
        "launcher_compute_geometry",
        json!({
            "area": {"x": 0, "y": 0, "width": 1280, "height": 720},
            "closed": {"width": 40, "height": 80},
            "expanded": {"width": 320, "height": 480},
            "ratio": 0.5
        }),
    );
    assert_eq!(
        geometry[0],
        json!({"x": 1240, "y": 320, "width": 40, "height": 80})
    );
    assert_eq!(
        geometry[1],
        json!({"x": 920, "y": 240, "width": 320, "height": 480})
    );
    let valid = handle.ok("validate_global_hotkey", json!({"hotkey": " ctrl+alt+k "}));
    assert_eq!(
        valid,
        json!({"valid": true, "normalized": "Ctrl+Alt+K", "error": ""})
    );
    let reserved = handle.ok(
        "validate_global_hotkey",
        json!({"hotkey": "Ctrl+Shift+Esc"}),
    );
    assert_eq!(reserved["valid"], false);
    assert_eq!(reserved["normalized"], "");
    assert!(!reserved["error"].as_str().unwrap().is_empty());
    assert_eq!(handle.ok("running_tools", json!({})), json!([]));
    assert_eq!(
        handle.invoke("missing_method", json!({}))["error"]["code"],
        "not_found"
    );
    assert_eq!(
        handle.invoke("get_tool", json!({}))["error"]["code"],
        "invalid"
    );

    let deadline = Instant::now() + Duration::from_secs(5);
    loop {
        let event = receiver
            .recv_timeout(deadline.saturating_duration_since(Instant::now()))
            .unwrap();
        let event: Value = serde_json::from_str(&event).unwrap();
        if event["type"] == "terminal_tabs_changed" {
            break;
        }
    }

    let frame = CString::new("missing-frame").unwrap();
    let (mut bytes, mut len, mut width, mut height) = (ptr::null_mut(), 0, 0, 0);
    assert_eq!(
        unsafe {
            fastcmd_video_get_frame(
                handle.0,
                frame.as_ptr(),
                &mut bytes,
                &mut len,
                &mut width,
                &mut height,
            )
        },
        0
    );
    assert!(bytes.is_null());
    assert_eq!((len, width, height), (0, 0, 0));

    drop(handle);
}

#[test]
fn invalid_ffi_inputs() {
    let mut error = ptr::null_mut();
    let handle =
        unsafe { fastcmd_create(ptr::null(), ptr::null(), None, ptr::null_mut(), &mut error) };
    assert!(handle.is_null());
    assert!(take_string(error).contains("resources_dir"));
    let method = CString::new("list_tools").unwrap();
    let result = unsafe { fastcmd_invoke(ptr::null_mut(), method.as_ptr(), ptr::null()) };
    let reply: Value = serde_json::from_str(&take_string(result)).unwrap();
    assert_eq!(reply["error"]["code"], "invalid");
    unsafe {
        fastcmd_destroy(ptr::null_mut());
        fastcmd_free_string(ptr::null_mut());
        fastcmd_free_bytes(ptr::null_mut(), 0);
    }
}

fn open_workspace(data: &Path) -> Handle {
    let resources = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../resources");
    open_workspace_with_resources(data, &resources)
}

fn open_workspace_with_resources(data: &Path, resources: &Path) -> Handle {
    let resources = CString::new(resources.to_str().unwrap()).unwrap();
    let data = CString::new(data.to_str().unwrap()).unwrap();
    let mut error = ptr::null_mut();
    let raw = unsafe {
        fastcmd_create(
            resources.as_ptr(),
            data.as_ptr(),
            None,
            ptr::null_mut(),
            &mut error,
        )
    };
    if raw.is_null() {
        panic!("create: {}", take_string(error));
    }
    assert!(error.is_null());
    Handle(raw)
}

#[test]
fn media_plugin_is_optional_and_uses_one_protected_runtime() {
    use fastcmd_infra::runtime::runtime_environment::strip_verbatim_prefix;

    let root = tempfile::tempdir().unwrap();
    let resources = root.path().join("安装 with spaces/resources");
    let data = root.path().join("data");
    let plugin = data.join("plugins/ffmpeg");
    let media = plugin.join("fixture/runtime/bin");
    std::fs::create_dir_all(resources.join("tools")).unwrap();
    // Missing media must not prevent the rest of the application from starting.
    let handle = open_workspace_with_resources(&data, &resources);
    assert!(handle.ok("get_app_info", json!({})).is_object());
    let missing = handle.invoke("get_media_runtime", json!({}));
    assert!(missing["error"]["message"]
        .as_str()
        .unwrap()
        .contains("FFmpeg"));
    // Old resource files are not a managed installation; Bundled uses staged seeds.
    std::fs::create_dir_all(resources.join("ffmpeg")).unwrap();
    std::fs::write(resources.join("ffmpeg/ffmpeg.exe"), b"old bundled file").unwrap();
    assert!(handle
        .invoke("get_media_runtime", json!({}))
        .get("error")
        .is_some());

    std::fs::create_dir_all(&media).unwrap();
    let ffmpeg = media.join(format!("ffmpeg{}", std::env::consts::EXE_SUFFIX));
    let ffprobe = media.join(format!("ffprobe{}", std::env::consts::EXE_SUFFIX));
    std::fs::write(&ffmpeg, b"fixture").unwrap();
    std::fs::write(&ffprobe, b"fixture").unwrap();
    std::fs::write(plugin.join("fixture/runtime/LICENSE"), b"fixture license").unwrap();
    std::fs::write(plugin.join("fixture/runtime/README.txt"), b"fixture readme").unwrap();
    std::fs::write(
        plugin.join("installed.json"),
        serde_json::to_vec(&json!({
            "removed": false,
            "directory": "fixture",
            "package": { "version": "test", "url": "https://example.com/media.zip",
                "digest": "a".repeat(64), "algorithm": "sha256", "inner": "" }
        }))
        .unwrap(),
    )
    .unwrap();
    assert_eq!(
        handle.ok("get_media_runtime", json!({})),
        json!({
            "ffmpeg": strip_verbatim_prefix(ffmpeg.canonicalize().unwrap()),
            "ffprobe": strip_verbatim_prefix(ffprobe.canonicalize().unwrap()),
        }),
    );
    let runtime = handle.ok("video_acquire_runtime", json!({}));
    assert_eq!(handle.ok("video_acquire_runtime", json!({})), runtime);
    assert_eq!(
        handle.invoke("uninstall_plugin", json!({"kind":"ffmpeg"}))["error"]["code"],
        "busy"
    );
    assert_eq!(
        handle.invoke("install_plugin", json!({"kind":"ffmpeg"}))["error"]["code"],
        "busy"
    );
    handle.ok("video_release_runtime", json!({}));

    // Removing either component rejects the whole pair instead of finding a
    // developer's installed FFmpeg. The metadata and version RPCs agree.
    std::fs::remove_file(&ffprobe).unwrap();
    let partial = handle.invoke("get_media_runtime", json!({}));
    assert_eq!(
        handle.invoke("probe_runtime", json!({"kind": "ffmpeg"})),
        partial
    );
    assert_eq!(
        handle.invoke("probe_runtime", json!({"kind": "ffprobe"})),
        partial
    );
    let source = root.path().join("source.mp4");
    std::fs::write(&source, b"not yet probed").unwrap();
    handle.ok("video_add_files", json!({"files": [source]}));
    assert_eq!(handle.invoke("video_probe", json!({})), partial);
    handle.ok("uninstall_plugin", json!({"kind":"ffmpeg"}));
    assert!(handle
        .invoke("get_media_runtime", json!({}))
        .get("error")
        .is_some());
    let plugins = handle.ok("list_plugins", json!({}));
    let ffmpeg = plugins
        .as_array()
        .unwrap()
        .iter()
        .find(|row| row["kind"] == "ffmpeg")
        .unwrap();
    assert_eq!(ffmpeg["available"], false);
    assert_eq!(ffmpeg["record"]["removed"], true);
}

#[test]
fn corrupt_plugin_records_do_not_block_startup_or_plugin_listing() {
    use fastcmd_domain::{AppPaths, PluginKind};
    use fastcmd_infra::runtime::plugin_service::PluginService;

    let root = tempfile::tempdir().unwrap();
    let resources = root.path().join("resources");
    std::fs::create_dir_all(resources.join("tools")).unwrap();
    let data = root.path().join("data");
    let paths = AppPaths::new(&data);
    let plugin = paths.plugins_dir().join("ffmpeg");
    std::fs::create_dir_all(&plugin).unwrap();
    let record_path = plugin.join("installed.json");
    let corrupt = b"{broken json";
    std::fs::write(&record_path, corrupt).unwrap();

    let handle = open_workspace_with_resources(&data, &resources);
    assert!(handle.ok("get_app_info", json!({})).is_object());
    assert!(!record_path.exists());
    let backups = std::fs::read_dir(paths.backups_dir())
        .unwrap()
        .collect::<Result<Vec<_>, _>>()
        .unwrap();
    assert_eq!(backups.len(), 1);
    assert_eq!(std::fs::read(backups[0].path()).unwrap(), corrupt);
    assert_eq!(
        handle
            .ok("list_plugins", json!({}))
            .as_array()
            .unwrap()
            .len(),
        4
    );
    assert!(handle
        .invoke("get_media_runtime", json!({}))
        .get("error")
        .is_some());

    // Corruption introduced after startup must not make the whole list RPC fail.
    for kind in ["python", "android", "powershell", "ffmpeg"] {
        let directory = paths.plugins_dir().join(kind);
        std::fs::create_dir_all(&directory).unwrap();
        std::fs::write(directory.join("installed.json"), corrupt).unwrap();
    }
    let plugins = handle.ok("list_plugins", json!({}));
    assert_eq!(plugins.as_array().unwrap().len(), 4);
    for row in plugins.as_array().unwrap() {
        assert!(row["record"].is_null());
        assert_eq!(row["available"], false);
        assert!(row["resolved_path"].is_null());
    }
    let failure = handle.invoke("get_media_runtime", json!({}));
    assert!(failure["error"]["message"]
        .as_str()
        .unwrap()
        .contains("修复"));

    // A normal offline seed installation can repair the quarantined plugin.
    let service = PluginService::new(paths);
    service.recover().unwrap();
    let package = service.discover_latest_package(PluginKind::Ffmpeg).unwrap();
    let seed = plugin.join("seed");
    std::fs::create_dir_all(seed.join("runtime/bin")).unwrap();
    std::fs::write(
        seed.join("package.json"),
        serde_json::to_vec(&package).unwrap(),
    )
    .unwrap();
    for name in ["ffmpeg", "ffprobe"] {
        std::fs::write(
            seed.join("runtime/bin")
                .join(format!("{name}{}", std::env::consts::EXE_SUFFIX)),
            b"fixture executable",
        )
        .unwrap();
    }
    for name in ["LICENSE", "README.txt"] {
        std::fs::write(seed.join("runtime").join(name), b"fixture document").unwrap();
    }
    assert!(service.seed(PluginKind::Ffmpeg).unwrap());
    assert!(handle.ok("get_media_runtime", json!({}))["ffmpeg"].is_string());
    let plugins = handle.ok("list_plugins", json!({}));
    let ffmpeg = plugins
        .as_array()
        .unwrap()
        .iter()
        .find(|row| row["kind"] == "ffmpeg")
        .unwrap();
    assert_eq!(ffmpeg["available"], true);
}

#[test]
fn tool_catalog_batch_query() {
    let data = tempfile::tempdir().unwrap();
    let handle = open_workspace(data.path());
    let tool = handle.ok(
        "create_custom_tool",
        json!({"tool": {
            "id": "catalog", "section": "custom", "title": "Catalog fixture",
            "executor": {"kind": "process", "command": "echo ${name:default-value}"}
        }}),
    );
    let id = tool["id"].as_str().unwrap();
    let adb_tool = handle.ok(
        "create_custom_tool",
        json!({"tool": {
            "id": "catalog-adb", "section": "custom", "title": "Adb fixture",
            "executor": {"kind": "batch", "command": "adb shell getprop"}
        }}),
    );
    let adb_id = adb_tool["id"].as_str().unwrap();

    let catalog = handle.ok("get_tool_catalog", json!({}));
    assert_eq!(catalog["custom_tools"]["sort_mode"], "added_time");
    assert!(catalog["custom_tools"]["order"].is_array());
    assert_eq!(catalog["running_tools"], json!([]));
    let tools = catalog["tools"].as_array().unwrap();
    let entry = tools.iter().find(|t| t["id"] == json!(id)).unwrap();
    let adb_entry = tools.iter().find(|t| t["id"] == json!(adb_id)).unwrap();
    // The tool entry is the plain ToolDefinition JSON plus `adb_analysis`, whose
    // shape matches the single-tool `analyze_tool_adb` RPC exactly.
    let mut stripped = entry.clone();
    stripped.as_object_mut().unwrap().remove("adb_analysis");
    assert_eq!(stripped, handle.ok("get_tool", json!({"tool_id": id})));
    assert_eq!(entry["adb_analysis"]["uses_adb"], false);
    assert_eq!(entry["adb_analysis"]["needs_device"], false);
    assert_eq!(entry["adb_analysis"]["explicit_target"], false);
    assert!(entry["adb_analysis"]["reason"].is_string());
    assert_eq!(
        entry["adb_analysis"],
        handle.ok("analyze_tool_adb", json!({"tool_id": id}))
    );
    assert_eq!(adb_entry["adb_analysis"]["uses_adb"], true);
    assert_eq!(adb_entry["adb_analysis"]["needs_device"], true);
    assert!(catalog["parameter_values"].as_object().unwrap().is_empty());

    // Batched parameter values: requested tools return their effective values,
    // unknown IDs are skipped without failing the whole batch.
    let batched = handle.ok(
        "get_tool_catalog",
        json!({"parameter_tool_ids": [id, "missing.tool"]}),
    );
    assert_eq!(
        batched["parameter_values"][id],
        json!({"name": "default-value"})
    );
    assert!(batched["parameter_values"].get("missing.tool").is_none());

    // Explicit mode and section filters match the list_tools result exactly.
    handle.ok("set_tool_sort_mode", json!({"mode": "name"}));
    let by_name = handle.ok("get_tool_catalog", json!({"mode": "name"}));
    let listed = handle.ok("list_tools", json!({"mode": "name"}));
    let strip = |tools: &Value| -> Vec<Value> {
        tools
            .as_array()
            .unwrap()
            .iter()
            .map(|t| {
                let mut stripped = t.clone();
                stripped.as_object_mut().unwrap().remove("adb_analysis");
                stripped
            })
            .collect()
    };
    assert_eq!(strip(&by_name["tools"]), listed.as_array().unwrap().clone());
    // Without a mode the persisted config sort mode applies.
    assert_eq!(
        handle.ok("get_tool_catalog", json!({}))["custom_tools"]["sort_mode"],
        "name"
    );
    let presets = handle.ok("get_tool_catalog", json!({"section": "preset"}));
    let preset_tools = presets["tools"].as_array().unwrap();
    assert_eq!(preset_tools.len(), 4);
    assert!(preset_tools.iter().all(|t| t["section"] == "preset"));
    assert!(!presets["parameter_values"]
        .as_object()
        .unwrap()
        .contains_key(id));
}

#[test]
fn parameter_defaults_and_draft_previews() {
    let data = tempfile::tempdir().unwrap();
    let handle = open_workspace(data.path());
    let tool = handle.ok("create_custom_tool", json!({"tool": {
        "id": "draft", "section": "custom", "title": "Parameters",
        "executor": {"kind": "process", "command": "echo ${name:old}", "args": ["${count@integer:1}"]}
    }}));
    let id = tool["id"].as_str().unwrap();
    let updated = handle.ok(
        "save_parameter_defaults",
        json!({"tool_id": id, "values": {"name": "new", "count": "2"}}),
    );
    assert_eq!(updated["executor"]["command"], "echo ${name:new}");
    assert_eq!(updated["executor"]["args"], json!(["${count@integer:2}"]));
    assert_eq!(updated["revision"], tool["revision"].as_u64().unwrap() + 1);
    assert_eq!(handle.ok("get_tool", json!({"tool_id": id})), updated);
    drop(handle);
    let handle = open_workspace(data.path());
    assert_eq!(handle.ok("get_tool", json!({"tool_id": id})), updated);
    for (command, args, uses, needs, explicit) in [
        ("adb", json!(["shell", "getprop"]), true, true, false),
        (
            "adb -s emulator-5554 shell getprop",
            json!([]),
            true,
            false,
            true,
        ),
        ("echo hello", json!([]), false, false, false),
    ] {
        let analysis = handle.ok(
            "analyze_command_adb",
            json!({"kind": "process", "command": command, "args": args}),
        );
        assert_eq!(analysis["uses_adb"], uses);
        assert_eq!(analysis["needs_device"], needs);
        assert_eq!(analysis["explicit_target"], explicit);
    }
    let preview = handle.ok("render_parameter_template", json!({
        "command": "echo ${name:world}", "args": ["${count@integer:1}"], "values": {"name": "中文"}
    }));
    assert_eq!(preview["result"], "echo 中文 1");
    assert_eq!(preview["parameters"].as_array().unwrap().len(), 2);
    assert!(preview["error"].is_null());
    let fallback = handle.ok(
        "render_parameter_template",
        json!({"command": "echo ${name:world}"}),
    );
    assert_eq!(fallback["result"], "echo world");
    assert!(fallback["error"].is_null());
}

#[test]
fn remembered_parameter_rpc_roundtrip_and_reset() {
    let data = tempfile::tempdir().unwrap();
    let handle = open_workspace(data.path());
    let tool = handle.ok("create_custom_tool", json!({"tool": {
        "id": "draft", "section": "custom", "title": "Working values",
        "executor": {"kind": "process", "command": "echo ${name:old} ${flag@boolean:true} ${token@secret}"}
    }}));
    let id = tool["id"].as_str().unwrap();
    let args = json!({"tool_id": id});
    assert_eq!(
        handle.ok("get_parameter_values", args.clone()),
        json!({"name":"old","flag":true,"token":""})
    );
    assert_eq!(handle.ok("set_parameter_values", json!({"tool_id":id,"values":{"name":"","flag":"FALSE","token":"session-only","removed":"ignored"}})),
        json!({"name":"","flag":false,"token":"session-only"}));
    assert_eq!(
        handle.ok(
            "reset_parameter_values",
            json!({"tool_id":id,"parameter_id":"flag"})
        ),
        json!({"name":"","flag":true,"token":"session-only"})
    );
    assert_eq!(handle.ok("get_tool", args.clone()), tool);
    drop(handle);
    let handle = open_workspace(data.path());
    assert_eq!(
        handle.ok("get_parameter_values", args.clone()),
        json!({"name":"","flag":true,"token":""})
    );
    assert_eq!(
        handle.ok("reset_parameter_values", args),
        json!({"name":"old","flag":true,"token":""})
    );
}

#[cfg(windows)]
#[test]
fn gbk_output_fixture() {
    use std::io::Write;
    if std::env::var_os("POPTOOLS_FFI_TEST_GBK").is_some() {
        let mut out = std::io::stdout().lock();
        out.write_all(&[b'\n', 0xB2, 0xE2, 0xCA]).unwrap();
        out.flush().unwrap();
        out.write_all(&[0xD4, 0xD6, 0xD0, 0xCE, 0xC4, b'\n'])
            .unwrap();
        out.flush().unwrap();
        let mut err = std::io::stderr().lock();
        err.write_all(&[0xB2, 0xE2, 0xCA, 0xD4, 0xD6, 0xD0, 0xCE, 0xC4])
            .unwrap();
        err.flush().unwrap();
    }
}

#[cfg(windows)]
#[test]
fn gbk_console_output() {
    let data = tempfile::tempdir().unwrap();
    let handle = open_workspace(data.path());
    let tool = handle.ok(
        "create_custom_tool",
        json!({"tool": {
            "id": "draft", "section": "custom", "title": "GBK fixture",
            "executor": {"kind": "process", "command": std::env::current_exe().unwrap(),
                "args": ["--exact", "gbk_output_fixture", "--nocapture"],
                "encoding": "gbk", "env": {"POPTOOLS_FFI_TEST_GBK": "1"}}
        }}),
    );
    let id = tool["id"].as_str().unwrap();
    assert_eq!(
        handle.ok("run_tool", json!({"tool_id": id, "values": {}}))["decision"],
        "start"
    );
    let deadline = Instant::now() + Duration::from_secs(15);
    loop {
        let lines = handle.ok("get_console_snapshot", json!({"tool_id": id}));
        let lines = lines.as_array().unwrap();
        if ["stdout", "stderr"].iter().all(|stream| {
            lines
                .iter()
                .any(|line| line["stream"] == *stream && line["text"] == "测试中文")
        }) {
            break;
        }
        assert!(Instant::now() < deadline, "{lines:?}");
        std::thread::sleep(Duration::from_millis(50));
    }
}

#[test]
fn video_scrub_near_eof() {
    let data = tempfile::tempdir().unwrap();
    let handle = open_workspace(data.path());
    if handle
        .invoke("probe_runtime", json!({"kind": "ffmpeg"}))
        .get("ok")
        .is_none()
        || handle
            .invoke("probe_runtime", json!({"kind": "ffprobe"}))
            .get("ok")
            .is_none()
    {
        eprintln!("Skipping video test: ffmpeg/ffprobe unavailable");
        return;
    }
    let video = data.path().join("test.mp4");
    let status = std::process::Command::new("ffmpeg")
        .args([
            "-v",
            "error",
            "-f",
            "lavfi",
            "-i",
            "testsrc2=size=160x90:rate=24",
            "-t",
            "3",
            "-c:v",
            "mpeg4",
            "-y",
        ])
        .arg(&video)
        .status()
        .unwrap();
    assert!(status.success());
    handle.ok("video_add_files", json!({"files": [video]}));
    handle.ok("video_select", json!({"index": 0}));
    let metadata = handle.ok("video_probe", json!({}));
    assert_eq!(metadata["fps"], 24.0);
    assert_eq!(metadata["duration_secs"], 3.0);
    for position in [2.958333, 2.9791666667, 3.0] {
        let frame = handle.ok("video_scrub", json!({"position": position}));
        let frame = CString::new(frame.as_str().unwrap()).unwrap();
        let (mut bytes, mut len, mut width, mut height) = (ptr::null_mut(), 0, 0, 0);
        assert_eq!(
            unsafe {
                fastcmd_video_get_frame(
                    handle.0,
                    frame.as_ptr(),
                    &mut bytes,
                    &mut len,
                    &mut width,
                    &mut height,
                )
            },
            1,
            "position {position}"
        );
        assert!(!bytes.is_null());
        let png = unsafe { std::slice::from_raw_parts(bytes, len) }.to_vec();
        unsafe { fastcmd_free_bytes(bytes, len) };
        assert!(png.starts_with(b"\x89PNG\r\n\x1a\n"), "position {position}");
        assert_eq!((width, height), (160, 90));
    }
}

#[test]
fn python_doctor_inline_source() {
    let data = tempfile::tempdir().unwrap();
    let handle = open_workspace(data.path());
    let missing = "poptools_ffi_nonexistent_test_package_72c45";
    let report = handle.ok(
        "python_doctor_check",
        json!({"source": format!("import os\nimport json\nimport {missing}\n")}),
    );
    let imports = report["imports"].as_array().unwrap();
    // The inspector may filter standard-library imports before probing.
    assert!(imports.iter().any(|item| item == missing));
    if report["interpreter"].is_null() {
        eprintln!("Skipping interpreter check: {}", report["error"]);
        return;
    }
    assert!(report["error"].is_null(), "{report}");
    assert_eq!(report["missing"], json!([missing]));
}

#[test]
fn cancellation_and_local_update_dispatch() {
    let data = tempfile::tempdir().unwrap();
    let handle = open_workspace(data.path());
    let info = handle.ok("get_app_info", json!({}));
    assert_eq!(info["repo_url"], "https://github.com/popkter/FastCMD");
    assert!(matches!(
        info["edition"].as_str(),
        Some("bundled" | "clean" | "portable" | "development")
    ));
    assert!(handle.ok("update_get_pending", json!({})).is_null());
    for kind in ["python", "android", "powershell"] {
        assert_eq!(
            handle.ok("plugin_cancel_install", json!({"kind": kind})),
            false
        );
    }
    assert_eq!(handle.ok("python_cancel_install", json!({})), false);
    // Do not interrupt the developer's actual ADB server.
    let mut config = handle.ok("get_config", json!({}));
    config["android"]["provider"] = json!("custom");
    config["android"]["custom_executable"] = json!(data.path().join("missing-adb.exe"));
    handle.ok("save_config", json!({"config": config}));
    assert!(handle.ok("android_stop_services", json!({})).is_null());
    assert_eq!(handle.ok("update_install_and_restart", json!({})), false);
    assert_eq!(handle.ok("update_cancel_download", json!({})), false);
    let archive = data.path().join("source #%.zip");
    // An empty ZIP end-of-central-directory record, not an executable installer.
    let contents = b"PK\x05\x06\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0";
    std::fs::write(&archive, contents).unwrap();
    let url = reqwest::Url::from_file_path(&archive).unwrap().to_string();
    let downloaded = handle.ok(
        "update_download",
        json!({"release": {
            "version": "99.0.0", "name": "test-update.zip", "url": url,
            "size": contents.len(), "sha256": null, "checksum_url": null
        }}),
    );
    assert_eq!(
        std::fs::read(downloaded.as_str().unwrap()).unwrap(),
        contents
    );
    let config = handle.ok("get_config", json!({}));
    assert_eq!(config["update"]["pending_update"]["version"], "99.0.0");
    assert_eq!(
        config["update"]["pending_update"]["file_name"],
        "test-update.zip"
    );
    assert_eq!(handle.ok("update_cancel_download", json!({})), false);
    let pending = handle.ok("update_get_pending", json!({}));
    assert_eq!(pending["version"], "99.0.0");
    assert_eq!(pending["name"], "test-update.zip");
    assert_eq!(pending["path"], downloaded);
    assert!(!pending["path"].as_str().unwrap().starts_with(r"\\?\"));
    assert_eq!(pending["size"], contents.len());
    assert_eq!(pending["sha256"].as_str().unwrap().len(), 64);

    // Resuming uses persisted integrity metadata, including after a process restart.
    drop(handle);
    let handle = open_workspace(data.path());
    assert_eq!(handle.ok("update_get_pending", json!({})), pending);
    let mut changed = contents.to_vec();
    changed[0] ^= 1;
    std::fs::write(downloaded.as_str().unwrap(), changed).unwrap();
    assert!(handle.ok("update_get_pending", json!({})).is_null());
    assert!(handle.ok("get_config", json!({}))["update"]["pending_update"].is_null());
    assert!(!Path::new(downloaded.as_str().unwrap()).exists());
    assert_eq!(handle.ok("update_install_and_restart", json!({})), false);
    assert!(handle.ok("update_clear_pending", json!({})).is_null());
}

#[test]
fn pending_update_clear_and_version_validation() {
    let data = tempfile::tempdir().unwrap();
    let handle = open_workspace(data.path());
    let source = data.path().join("update.zip");
    std::fs::write(&source, b"offline fixture").unwrap();
    let mut release = json!({
        "version": "99.0.0", "name": "pending.zip",
        "url": reqwest::Url::from_file_path(&source).unwrap().to_string(),
        "size": 15, "sha256": null, "checksum_url": null
    });
    handle.ok("update_download", json!({"release": release}));
    assert!(handle.ok("update_get_pending", json!({})).is_object());
    assert!(handle.ok("update_clear_pending", json!({})).is_null());
    assert!(handle.ok("get_config", json!({}))["update"]["pending_update"].is_null());
    assert!(handle.ok("update_get_pending", json!({})).is_null());
    assert_eq!(handle.ok("update_install_and_restart", json!({})), false);

    release["version"] = json!(env!("CARGO_PKG_VERSION"));
    let downloaded = handle.ok("update_download", json!({"release": release}));
    assert!(handle.ok("update_get_pending", json!({})).is_null());
    assert!(handle.ok("get_config", json!({}))["update"]["pending_update"].is_null());
    assert!(!Path::new(downloaded.as_str().unwrap()).exists());
}

#[test]
fn runner_output_fixture() {
    use std::io::Write;
    if std::env::var_os("POPTOOLS_FFI_RUNNER_FIXTURE").is_none() {
        return;
    }
    for (key, expected) in [
        ("PYTHONUTF8", "1"),
        ("PYTHONIOENCODING", "utf-8"),
        ("PYTHONUNBUFFERED", "1"),
        ("NO_COLOR", "1"),
        ("TERM", "dumb"),
        ("POPTOOLS_FLAG", "true"),
    ] {
        assert_eq!(std::env::var(key).unwrap(), expected);
    }
    let cwd = std::env::current_dir().unwrap();
    assert_eq!(cwd.file_name().unwrap(), "fixture cwd");
    let secret = std::env::var("POPTOOLS_SECRET").unwrap();
    let mut stdout = std::io::stdout().lock();
    write!(stdout, "\n\x1b[31m测试\x1b[0m {}", &secret[..4]).unwrap();
    stdout.flush().unwrap();
    std::thread::sleep(Duration::from_millis(40));
    writeln!(stdout, "{}", &secret[4..]).unwrap();
    stdout.flush().unwrap();
    let mut stderr = std::io::stderr().lock();
    write!(stderr, "\x1b]title\x07stderr {secret}\x1b[0m").unwrap();
    stderr.flush().unwrap();
}

#[test]
fn run_tool_rejects_an_outdated_confirmation_before_launch() {
    let data = tempfile::tempdir().unwrap();
    let handle = open_workspace(data.path());
    let mut tool = handle.ok("create_custom_tool", json!({"tool": {
        "id": "draft", "section": "custom", "title": "Confirmation fixture",
        "executor": {"kind": "process", "command": std::env::current_exe().unwrap(), "args": ["--list"]}
    }}));
    let confirmed = tool["revision"].clone();
    tool["executor"]["args"] = json!(["--help"]);
    let updated = handle.ok("update_custom_tool", json!({"tool": tool}));
    assert_ne!(confirmed, updated["revision"]);
    let request = json!({"tool_id": updated["id"], "values": {}, "expected_revision": confirmed});
    let rejected = handle.invoke("run_tool", request.clone());
    assert_eq!(rejected["error"]["code"], "conflict");
    assert_eq!(handle.ok("running_tools", json!({})), json!([]));
    let mut current = request;
    current["expected_revision"] = updated["revision"].clone();
    assert_eq!(handle.ok("run_tool", current)["decision"], "start");
}

#[test]
fn runner_validates_and_renders_all_parts_with_clean_console() {
    let data = tempfile::tempdir().unwrap();
    let handle = open_workspace(data.path());
    let cwd = data.path().join("{fixture}").join("fixture cwd");
    std::fs::create_dir_all(&cwd).unwrap();
    let program = std::env::current_exe().unwrap();
    let secret = "fixture-private-value";
    let command = format!(
        "Var flag = ${{Flag@boolean:true}}\nVar dir = ${{Folder@dir}}\nVar token = ${{Token@secret:{secret}}}\nVar fixture = ${{Fixture:runner_output_fixture}}\nVar program = ${{Program@file}}\n${{program}}",
    );
    let tool = handle.ok("create_custom_tool", json!({"tool": {
        "id": "draft", "section": "custom", "title": "Runner parity",
        "executor": {
            "kind": "process", "command": command,
            "args": ["?flag:--exact", "?flag:${fixture}", "?flag:--nocapture",
                     "?missing:--bad", "?off:--bad", "?nil:--bad", "?empty:--bad", "?zero:--bad"],
            "cwd": "${dir}",
            "env": {"POPTOOLS_FFI_RUNNER_FIXTURE": "1", "POPTOOLS_FLAG": "${flag}", "POPTOOLS_SECRET": "${token}"}
        }
    }}));
    let id = tool["id"].as_str().unwrap();
    let invalid = handle.invoke(
        "run_tool",
        json!({"tool_id": id, "values": {"dir": null, "token": "", "program": &program}}),
    );
    assert_eq!(invalid["error"]["code"], "invalid");
    assert!(invalid["error"]["message"]
        .as_str()
        .unwrap()
        .contains("缺少必填参数：Folder、Token"));
    let lines = handle.ok("get_console_snapshot", json!({"tool_id": id}));
    assert_eq!(lines.as_array().unwrap().len(), 1);
    assert_eq!(lines[0]["text"], "缺少必填参数：Folder、Token");
    assert_eq!(handle.ok("running_tools", json!({})), json!([]));
    assert_eq!(
        handle.ok(
            "run_tool",
            json!({"tool_id": id, "values": {
                "dir": &cwd, "program": &program, "off": false, "nil": null, "empty": "", "zero": 0
            }})
        )["decision"],
        "start"
    );
    let deadline = Instant::now() + Duration::from_secs(15);
    while handle.ok("running_tools", json!({})) != json!([]) {
        assert!(Instant::now() < deadline);
        std::thread::sleep(Duration::from_millis(25));
    }
    let lines = handle.ok("get_console_snapshot", json!({"tool_id": id}));
    let lines = lines.as_array().unwrap();
    assert!(
        lines
            .iter()
            .any(|line| line["stream"] == "stdout" && line["text"] == "测试 ***"),
        "{lines:?}"
    );
    assert!(
        lines
            .iter()
            .any(|line| line["stream"] == "stderr" && line["text"] == "stderr ***"),
        "{lines:?}"
    );
    assert!(
        !lines
            .iter()
            .any(|line| line["text"].as_str().unwrap().contains(secret)),
        "{lines:?}"
    );
}

#[test]
fn parameter_controls_and_overrides_through_ffi() {
    let data = tempfile::tempdir().unwrap();
    let handle = open_workspace(data.path());
    let tool = handle.ok("create_custom_tool", json!({"tool": {
        "id": "draft", "section": "custom", "title": " ", "tags": ["独特标签"],
        "executor": {"kind": "process", "command": "echo ${b@boolean:false} ${c@choice:A=1|B=2} ${r@radio:A=1|B=2}"}
    }}));
    let id = tool["id"].as_str().unwrap();
    assert_eq!(tool["title"], "未命名命令");
    assert_eq!(
        handle.ok("list_tools", json!({"query": "dutebiaoqian"}))[0]["id"],
        id
    );
    let updated = handle.ok(
        "save_parameter_defaults",
        json!({"tool_id": id, "values": {"b": "true", "c": "2", "r": "2"}}),
    );
    assert_eq!(
        updated["executor"]["command"],
        "echo ${b@boolean:true} ${c@choice:B=2|A=1} ${r@radio:B=2|A=1}"
    );
    assert_eq!(updated["parameters"][0]["default"], "true");
    for command in ["${x@directory}", "${x@android_device}", "${x@number:1e309}"] {
        assert!(handle
            .invoke("parse_parameter_templates", json!({"command": command}))
            .get("error")
            .is_some());
    }
    let preview = handle.ok(
        "render_parameter_template",
        json!({"command": "echo ${n@number:1}", "values": {"n": "1e309"}}),
    );
    assert_eq!(preview["parameters"].as_array().unwrap().len(), 1);
    assert!(preview["error"].is_string());
    let preset = handle.ok("get_tool", json!({"tool_id": "preset.android.scrcpy"}));
    let overridden = handle.ok(
        "save_parameter_defaults",
        json!({"tool_id": "preset.android.scrcpy", "values": {"displayId": "8"}}),
    );
    assert_eq!(overridden["origin"], "override");
    assert_eq!(overridden["executor"], preset["executor"]);
    assert_eq!(overridden["parameters"][0]["default"], "8");
    drop(handle);
    let reopened = open_workspace(data.path());
    assert_eq!(
        reopened.ok("get_tool", json!({"tool_id": "preset.android.scrcpy"})),
        overridden
    );
    assert_eq!(reopened.ok("get_tool", json!({"tool_id": id})), updated);
}

#[cfg(windows)]
#[test]
fn batch_runner_does_not_wait_for_stdin() {
    let data = tempfile::tempdir().unwrap();
    let handle = open_workspace(data.path());
    let tool = handle.ok("create_custom_tool", json!({"tool": {
        "id": "draft", "section": "custom", "title": "Batch stdin",
        "executor": {"kind": "batch", "command": "@echo off\nset /p answer=\necho batch-finished", "timeout_seconds": 5}
    }}));
    let id = tool["id"].as_str().unwrap();
    assert_eq!(
        handle.ok("run_tool", json!({"tool_id": id, "values": {}}))["decision"],
        "start"
    );
    let deadline = Instant::now() + Duration::from_secs(10);
    while handle.ok("running_tools", json!({})) != json!([]) {
        assert!(Instant::now() < deadline);
        std::thread::sleep(Duration::from_millis(25));
    }
    let lines = handle.ok("get_console_snapshot", json!({"tool_id": id}));
    assert!(
        lines
            .as_array()
            .unwrap()
            .iter()
            .any(|line| line["text"] == "batch-finished"),
        "{lines:?}"
    );
}
