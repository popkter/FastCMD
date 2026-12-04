#![allow(clippy::unwrap_used, clippy::expect_used)]

use poptools_ffi::*;
use serde_json::{json, Value};
use std::{
    ffi::{c_char, c_void, CStr, CString},
    path::Path,
    ptr,
    sync::mpsc::{self, Sender},
    time::{Duration, Instant},
};

struct Handle(*mut PopToolsHandle);

impl Drop for Handle {
    fn drop(&mut self) {
        unsafe { poptools_destroy(self.0) };
    }
}

impl Handle {
    fn invoke(&self, method: &str, args: Value) -> Value {
        let method = CString::new(method).unwrap();
        let args = CString::new(args.to_string()).unwrap();
        let result = unsafe { poptools_invoke(self.0, method.as_ptr(), args.as_ptr()) };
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
    unsafe { poptools_free_string(ptr) };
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
        poptools_create(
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
    assert_eq!(plugins.as_array().unwrap().len(), 3);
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
            poptools_video_get_frame(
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
        unsafe { poptools_create(ptr::null(), ptr::null(), None, ptr::null_mut(), &mut error) };
    assert!(handle.is_null());
    assert!(take_string(error).contains("resources_dir"));
    let method = CString::new("list_tools").unwrap();
    let result = unsafe { poptools_invoke(ptr::null_mut(), method.as_ptr(), ptr::null()) };
    let reply: Value = serde_json::from_str(&take_string(result)).unwrap();
    assert_eq!(reply["error"]["code"], "invalid");
    unsafe {
        poptools_destroy(ptr::null_mut());
        poptools_free_string(ptr::null_mut());
        poptools_free_bytes(ptr::null_mut(), 0);
    }
}
