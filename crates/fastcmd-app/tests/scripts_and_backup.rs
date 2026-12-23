use fastcmd_app::{
    features::scripts::WorkspaceCatalog, AppError, AppResult, ScriptCatalogService,
    ToolAnalysisService, WorkspaceBackupService,
};
use fastcmd_domain::{
    AndroidDeviceMode, AppPaths, ConfigRepository, ExecutorKind, ToolDefinition, ToolSortMode::*,
};
use fastcmd_infra::storage::config_repository::JsonConfigRepository;
use serde_json::json;
use std::{collections::BTreeMap, fs, path::Path, sync::Arc};
use tempfile::tempdir;

struct Workspace {
    paths: AppPaths,
    config: Arc<JsonConfigRepository>,
    scripts: ScriptCatalogService,
    backup: WorkspaceBackupService,
}
fn workspace(root: &Path) -> AppResult<Workspace> {
    let paths = AppPaths::new(root);
    fastcmd_infra::storage::workspace_paths::ensure_app_paths(&paths)?;
    let catalog = Arc::new(WorkspaceCatalog::load(
        &paths,
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../resources/tools"),
    )?);
    let config = Arc::new(JsonConfigRepository::new(paths.clone()));
    Ok(Workspace {
        paths: paths.clone(),
        config: config.clone(),
        scripts: ScriptCatalogService::new(
            catalog.clone(),
            config,
            Arc::new(ToolAnalysisService::new(paths.clone())),
            Arc::new(fastcmd_app::ParameterStateService::new(
                &paths,
                catalog.clone(),
            )?),
        ),
        backup: WorkspaceBackupService::new(paths, catalog),
    })
}
fn tool(title: &str, command: &str) -> AppResult<ToolDefinition> {
    Ok(ToolDefinition::from_json_value(
        json!({"id":"draft","section":"custom","title":title,"description":"capture","executor":{"kind":"bash","command":command}}),
    )?)
}
#[test]
fn crud_search_sort_and_clipboard_use_persisted_metadata() -> AppResult<()> {
    let tmp = tempdir()?;
    let w = workspace(tmp.path())?;
    let scripts = &w.scripts;
    let a = scripts.create(tool("中文", "echo ${name:private}")?)?;
    let b = scripts.create(tool("Beta", "echo ok")?)?;
    assert!(a.id.starts_with("custom."));
    assert_eq!(a.parameters[0].id, "name");
    for q in ["中文", "zhongwen", "zw"] {
        assert_eq!(
            scripts.search(q, None)?.as_slice(),
            std::slice::from_ref(&a)
        );
    }
    assert_eq!(scripts.search("capture", None)?.len(), 2);
    assert_eq!(scripts.search("BASH", None)?.len(), 2);
    w.config.update(|c| {
        c.custom_tools.added_at.insert(a.id.clone(), 10.0);
        c.custom_tools.added_at.insert(b.id.clone(), 20.0);
    })?;
    scripts.record_tool_use(&b.id)?;
    scripts.record_tool_use(&a.id)?;
    scripts.record_tool_use(&a.id)?;
    let m = w.config.load()?.custom_tools;
    assert_eq!(m.usage_count.get(&a.id), Some(&2));
    assert_eq!(m.recent_tools, [a.id.clone(), b.id.clone()]);
    for (mode, first) in [(AddedTime, &b.id), (Name, &b.id), (Usage, &a.id)] {
        scripts.set_sort_mode(mode)?;
        assert_eq!(&scripts.search("", None)?[0].id, first);
    }
    scripts.reorder(vec![a.id.clone(), b.id.clone()])?;
    assert_eq!(w.config.load()?.custom_tools.sort_mode, Custom);
    assert_eq!(scripts.search("", None)?[0].id, a.id);
    assert!(scripts.reorder(vec![a.id.clone(), a.id.clone()]).is_err());
    let mut change = a.clone();
    change.executor.command = "echo ${other@dir}".into();
    let updated = scripts.update(change)?;
    assert_eq!(updated.revision, 2);
    assert_eq!(updated.parameters[0].id, "other");
    assert!(matches!(scripts.update(a), Err(AppError::Conflict(_))));
    let encoded = scripts.share(&updated.id)?;
    assert!(matches!(
        scripts.import(&encoded),
        Err(AppError::Conflict(_))
    ));
    scripts.delete(&updated.id)?;
    assert!(scripts.get(&updated.id).is_err());
    let imported = scripts.import(&encoded)?;
    assert_eq!(scripts.get(&updated.id)?, imported);
    Ok(())
}
#[test]
fn adb_cache_reuses_results_until_content_or_external_file_changes() -> AppResult<()> {
    let tmp = tempdir()?;
    let w = workspace(tmp.path())?;
    let path = w.paths.scripts_dir().join("entry.sh");
    let t = w.scripts.create(tool("shell", "entry.sh")?)?;
    let analyze = || w.scripts.analysis.analyze(&t);
    let missing = analyze();
    assert!(!missing.uses_adb);
    assert!(Arc::ptr_eq(&missing, &analyze()));
    fs::write(&path, "adb devices")?;
    let first = analyze();
    assert!(first.uses_adb && !first.needs_device);
    assert!(Arc::ptr_eq(&first, &analyze()));
    fs::write(&path, "adb shell getprop")?;
    assert!(analyze().needs_device);
    let mut new = t;
    new.executor.command = "echo clean".into();
    let new = w.scripts.update(new)?;
    assert!(!w.scripts.analysis.analyze(&new).uses_adb);
    Ok(())
}
#[test]
fn imports_merge_both_trees_refresh_registry_and_preserve_preferences() -> AppResult<()> {
    let tmp = tempdir()?;
    let w = workspace(&tmp.path().join("workspace"))?;
    let exported = tmp.path().join("export");
    let t = w.scripts.create(tool("first", "echo hi")?)?;
    fs::write(w.paths.scripts_dir().join("common.sh"), "old")?;
    w.config.update(|c| c.appearance.language = "en".into())?;
    let preferences = fs::read(w.paths.config_file())?;
    w.backup.export(&exported)?;
    assert!(!exported.join("config.json").exists());
    fs::write(exported.join("scripts/common.sh"), "new")?;
    fs::write(exported.join("scripts/imported.sh"), "added")?;
    fs::write(w.paths.scripts_dir().join("unrelated"), "keep")?;
    let mut extra = t.clone();
    extra.id = "custom.imported".into();
    fs::write(
        exported.join("tools/custom/custom.imported.json"),
        serde_json::to_vec(&extra)?,
    )?;
    fs::write(exported.join("config.json"), "ignored")?;
    let backup = w.backup.import(&exported)?;
    assert!(backup.starts_with(w.paths.backups_dir()));
    assert_eq!(fs::read_to_string(backup.join("scripts/common.sh"))?, "old");
    assert!(!backup.join("scripts/imported.sh").exists());
    assert_eq!(
        fs::read_to_string(w.paths.scripts_dir().join("common.sh"))?,
        "new"
    );
    assert!(w.paths.scripts_dir().join("unrelated").exists());
    assert_eq!(fs::read(w.paths.config_file())?, preferences);
    assert_eq!(w.scripts.get("custom.imported")?, extra);
    assert!(w.backup.import(tmp.path()).is_err());
    assert!(w
        .backup
        .export(&w.paths.scripts_dir().join("nested"))
        .is_err());
    Ok(())
}

#[test]
fn independent_catalogs_reject_duplicate_import_and_stale_revision() -> AppResult<()> {
    let tmp = tempdir()?;
    let a = workspace(tmp.path())?;
    let b = workspace(tmp.path())?;
    let saved = a.scripts.create(tool("tool", "echo one")?)?;
    assert!(matches!(
        b.scripts.import(&a.scripts.share(&saved.id)?),
        Err(AppError::Conflict(_))
    ));
    let mut edited = saved.clone();
    edited.title = "new title".into();
    a.scripts.update(edited)?;
    assert!(matches!(
        b.scripts.update(saved.clone()),
        Err(AppError::Conflict(_))
    ));
    assert_eq!(b.scripts.get(&saved.id)?.title, "new title");
    Ok(())
}

#[test]
fn save_parameter_defaults_persists_command_arguments_and_metadata() -> AppResult<()> {
    let tmp = tempdir()?;
    let w = workspace(tmp.path())?;
    let mut draft = tool(
        "defaults",
        "Var path = ${路径@dir:C:/old}\necho ${path} ${name:old} ${note@multiline}",
    )?;
    draft.executor.args = vec![
        "${path}".into(),
        "${name}".into(),
        "${count@integer:1}".into(),
    ];
    let saved = w.scripts.create(draft)?;
    let values = BTreeMap::from([
        ("path".into(), "D:/new".into()),
        ("name".into(), "new".into()),
        ("count".into(), "02".into()),
        ("note".into(), "first\n{second}".into()),
    ]);
    let updated = w.scripts.save_parameter_defaults(&saved.id, &values)?;
    assert_eq!(updated.revision, saved.revision + 1);
    assert_eq!(
        updated.executor.command,
        "Var path = ${路径@dir:D:/new}\necho ${path} ${name:new} ${note@multiline}"
    );
    assert_eq!(
        updated.executor.args,
        ["${path}", "${name}", "${count@integer:02}"]
    );
    for p in &updated.parameters {
        assert_eq!(p.default.as_str(), values.get(&p.id).map(String::as_str));
    }
    let reopened = workspace(tmp.path())?;
    assert_eq!(reopened.scripts.get(&saved.id)?, updated);
    assert!(w
        .scripts
        .save_parameter_defaults(&saved.id, &BTreeMap::from([("count".into(), "bad".into())]))
        .is_err());
    assert!(w
        .scripts
        .save_parameter_defaults("preset.colors", &values)
        .is_err());
    assert_eq!(w.scripts.get(&saved.id)?, updated);
    Ok(())
}

#[test]
fn draft_analysis_and_template_preview_use_live_inputs() -> AppResult<()> {
    let tmp = tempdir()?;
    let w = workspace(tmp.path())?;
    let analysis = &w.scripts.analysis;
    let draft = analysis.analyze_command_adb(
        ExecutorKind::Process,
        "adb",
        &["shell".into(), "getprop".into()],
        AndroidDeviceMode::Auto,
    );
    assert!(draft.uses_adb && draft.needs_device && !draft.explicit_target);
    let draft = analysis.analyze_command_adb(
        ExecutorKind::Process,
        "adb -s emulator-5554 shell getprop",
        &[],
        AndroidDeviceMode::Auto,
    );
    assert!(draft.uses_adb && !draft.needs_device && draft.explicit_target);
    let draft = analysis.analyze_command_adb(
        ExecutorKind::Bash,
        "echo ${device@android_device}",
        &[],
        AndroidDeviceMode::Auto,
    );
    assert!(!draft.uses_adb && !draft.needs_device);
    let preview = analysis.render_parameter_template(
        "Var enabled = ${启用@boolean:true}\necho ${name:world}",
        &["${enabled}".into(), "${name}".into()],
        &BTreeMap::from([("name".into(), "中文".into())]),
    );
    assert_eq!(preview.error, None);
    assert_eq!(preview.result, "echo 中文 true 中文");
    assert_eq!(preview.parameters.len(), 2);
    let invalid =
        analysis.render_parameter_template("echo ${n@integer:bad}", &[], &BTreeMap::new());
    assert!(invalid.error.is_some());
    assert!(invalid.parameters.is_empty());
    let transient = analysis.render_parameter_template(
        "echo ${n@integer:1}",
        &["${mode@choice:A=1|B=2}".into()],
        &BTreeMap::from([("n".into(), "-".into())]),
    );
    assert!(transient.error.is_some());
    assert_eq!(transient.parameters.len(), 2);
    Ok(())
}

#[cfg(windows)]
#[test]
fn gbk_subprocess_output_fixture() -> std::io::Result<()> {
    use std::io::Write;
    if std::env::var_os("POPTOOLS_TEST_GBK_OUTPUT").is_some() {
        // Write raw bytes to the pipe, bypassing the test harness's text capture.
        let mut out = std::io::stdout().lock();
        out.write_all(&[b'\n', 0xB2, 0xE2, 0xCA])?;
        out.flush()?;
        out.write_all(&[0xD4, 0xD6, 0xD0, 0xCE, 0xC4, b'\n'])?;
        out.flush()?;
        let mut err = std::io::stderr().lock();
        err.write_all(&[0xB2, 0xE2, 0xCA, 0xD4, 0xD6, 0xD0, 0xCE, 0xC4])?;
        err.flush()?;
    }
    Ok(())
}

#[cfg(windows)]
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn gbk_configured_subprocess_reaches_console_exactly() -> AppResult<()> {
    use fastcmd_app::{AppEvent, ApplicationContainer};
    use std::time::Duration;

    let tmp = tempdir()?;
    let app = ApplicationContainer::new(
        AppPaths::new(tmp.path()),
        &Path::new(env!("CARGO_MANIFEST_DIR")).join("../../resources"),
    )?;
    let draft = ToolDefinition::from_json_value(json!({
        "id": "draft", "section": "custom", "title": "GBK fixture",
        "executor": {
            "kind": "process", "command": std::env::current_exe()?,
            "args": ["--exact", "gbk_subprocess_output_fixture", "--nocapture"],
            "encoding": "gbk", "env": {"POPTOOLS_TEST_GBK_OUTPUT": "1"}
        }
    }))?;
    let stored = app.scripts.create(draft)?;
    let mut events = app.events.subscribe();
    app.execution
        .start_tool(&stored.id, Default::default())
        .await?;
    tokio::time::timeout(Duration::from_secs(15), async {
        loop {
            if let Ok(AppEvent::ExecutionStateChanged {
                tool_id,
                running: false,
                exit_code,
                ..
            }) = events.recv().await
            {
                if tool_id == stored.id {
                    assert_eq!(exit_code, Some(0));
                    break;
                }
            }
        }
    })
    .await
    .map_err(|error| AppError::Invalid(error.to_string()))?;
    let lines = app.console.snapshot(&stored.id);
    for stream in ["stdout", "stderr"] {
        assert!(
            lines
                .iter()
                .any(|line| line.stream == stream && line.text == "测试中文"),
            "{lines:?}"
        );
    }
    app.lifecycle.shutdown_all().await;
    Ok(())
}

#[test]
fn saves_all_user_control_defaults_and_builtin_overrides() -> AppResult<()> {
    use fastcmd_domain::ToolOrigin;
    let tmp = tempdir()?;
    let w = workspace(tmp.path())?;
    let mut draft = tool("  ", "echo ${b@boolean:false} ${c@choice:A=1|B=2|C=3} ${r@radio:A=1|B=2} ${n@number:1} ${f@file} ${s@secret}")?;
    draft.tags = vec!["独特标签".into(), "UniqueTag".into()];
    let saved = w.scripts.create(draft)?;
    assert_eq!(saved.title, "未命名命令");
    for q in ["独特标签", "dutebiaoqian", "dtbq", "uniquetag"] {
        assert_eq!(w.scripts.search(q, None)?[0].id, saved.id);
    }
    let values = BTreeMap::from([
        ("b".into(), "true".into()),
        ("c".into(), "3".into()),
        ("r".into(), "2".into()),
        ("n".into(), "2.25".into()),
        ("f".into(), "C:/file".into()),
        ("s".into(), "secret-value".into()),
    ]);
    let updated = w.scripts.save_parameter_defaults(&saved.id, &values)?;
    assert_eq!(updated.executor.command, "echo ${b@boolean:true} ${c@choice:C=3|A=1|B=2} ${r@radio:B=2|A=1} ${n@number:2.25} ${f@file:C:/file} ${s@secret:secret-value}");
    assert_eq!(updated.parameters[0].default, json!("true"));
    assert_eq!(updated.parameters[1].options[0].value(), "3");
    for (id, value) in [("b", "yes"), ("c", ""), ("r", "missing"), ("n", "1e309")] {
        assert!(w
            .scripts
            .save_parameter_defaults(&saved.id, &BTreeMap::from([(id.into(), value.into())]))
            .is_err());
    }
    let builtin = w.scripts.resolve("preset.android.scrcpy")?;
    let override_tool = w.scripts.save_parameter_defaults(
        &builtin.id,
        &BTreeMap::from([("displayId".into(), "2".into())]),
    )?;
    assert_eq!(override_tool.origin, ToolOrigin::Override);
    assert_eq!(override_tool.executor, builtin.executor);
    assert_eq!(override_tool.parameters[0].default, json!("2"));
    let again = w.scripts.save_parameter_defaults(
        &builtin.id,
        &BTreeMap::from([("displayId".into(), "3".into())]),
    )?;
    assert_eq!(again.revision, override_tool.revision + 1);
    let reopened = workspace(tmp.path())?;
    assert_eq!(reopened.scripts.resolve(&builtin.id)?, again);
    assert_eq!(reopened.scripts.resolve(&saved.id)?, updated);
    Ok(())
}

#[test]
fn defaults_respect_override_editability_and_reject_android_device() -> AppResult<()> {
    use fastcmd_domain::{ParameterDefinition, ParameterKind, ToolOrigin, ToolRepository};
    use fastcmd_infra::storage::json_tool_repository::JsonToolRepository;
    let tmp = tempdir()?;
    let w = workspace(tmp.path())?;
    let mut preset = w.scripts.resolve("preset.android.scrcpy")?;
    preset.origin = ToolOrigin::Override;
    preset.executor.command = "scrcpy ${displayId@integer:0}".into();
    let mut device = ParameterDefinition::new("device", "Android device");
    device.kind = ParameterKind::AndroidDevice;
    preset.parameters.push(device);
    let repo = JsonToolRepository::new(w.paths.clone());
    repo.save_tool(&preset)?;
    let values = BTreeMap::from([("displayId".into(), "5".into())]);
    let noneditable = w.scripts.save_parameter_defaults(&preset.id, &values)?;
    assert_eq!(noneditable.executor.command, preset.executor.command);
    assert_eq!(noneditable.parameters[0].default, json!("5"));
    assert!(w
        .scripts
        .save_parameter_defaults(
            &preset.id,
            &BTreeMap::from([("device".into(), "fake-device".into())])
        )
        .is_err());
    let mut editable = noneditable;
    editable.editable = true;
    repo.save_tool(&editable)?;
    let updated = w.scripts.save_parameter_defaults(
        &preset.id,
        &BTreeMap::from([("displayId".into(), "6".into())]),
    )?;
    assert_eq!(updated.executor.command, "scrcpy ${displayId@integer:6}");
    assert_eq!(updated.origin, ToolOrigin::Override);
    assert_eq!(updated.parameters[1].kind, ParameterKind::AndroidDevice);
    assert_eq!(workspace(tmp.path())?.scripts.resolve(&preset.id)?, updated);
    Ok(())
}

#[test]
fn remembered_values_are_isolated_from_templates_and_survive_restart() -> AppResult<()> {
    use fastcmd_app::ApplicationContainer;
    let tmp = tempdir()?;
    let paths = AppPaths::new(tmp.path());
    let resources = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../resources");
    let t;
    {
        let c = ApplicationContainer::new(paths.clone(), &resources)?;
        t = c.scripts.create(tool(
            "Working state",
            "echo ${name:abc} ${token@secret:default} ${keep:base} ${removed:x} ${private:old}",
        )?)?;
        let exported = c.scripts.share(&t.id)?;
        let expected = c.parameter_state.set_values(
            &t.id,
            &BTreeMap::from([
                ("name".into(), json!("")),
                ("token".into(), json!("session-only")),
                ("keep".into(), json!("working")),
                ("removed".into(), json!("gone")),
                ("private".into(), json!("not-a-secret-yet")),
            ]),
        )?;
        assert_eq!(expected["name"], "");
        assert_eq!(expected["token"], "session-only");
        assert_eq!(c.scripts.share(&t.id)?, exported);
        let saved = fs::read_to_string(paths.parameter_state_file())?;
        assert!(!saved.contains("session-only") && !saved.contains("token"));
        assert_eq!(c.parameter_state.effective_values(&t.id)?, expected);
    }
    let c = ApplicationContainer::new(paths.clone(), &resources)?;
    let values = c.parameter_state.effective_values(&t.id)?;
    assert_eq!(values["name"], "");
    assert_eq!(values["token"], "default");
    assert_eq!(values["keep"], "working");
    assert_eq!(
        c.parameter_state.reset_values(&t.id, Some("name"))?["name"],
        "abc"
    );
    c.parameter_state.set_values(
        &t.id,
        &BTreeMap::from([("name".into(), json!("different"))]),
    )?;
    c.parameter_state
        .set_values(&t.id, &BTreeMap::from([("name".into(), json!("abc"))]))?;
    let saved: fastcmd_domain::ParameterStateFile =
        serde_json::from_slice(&fs::read(paths.parameter_state_file())?)?;
    assert!(!saved.tools[&t.id].contains_key("name"));
    c.parameter_state
        .set_values(&t.id, &BTreeMap::from([("name".into(), json!("new"))]))?;
    let mut t = c
        .scripts
        .save_parameter_defaults(&t.id, &BTreeMap::from([("name".into(), "new".into())]))?;
    assert_eq!(c.parameter_state.effective_values(&t.id)?["name"], "new");
    let saved: fastcmd_domain::ParameterStateFile =
        serde_json::from_slice(&fs::read(paths.parameter_state_file())?)?;
    assert!(!saved.tools[&t.id].contains_key("name"));
    c.parameter_state
        .set_values(&t.id, &BTreeMap::from([("name".into(), json!("stale"))]))?;
    t.executor.command =
        "echo ${name:changed} ${token@secret:default} ${keep:base} ${private@secret:old}".into();
    let t = c.scripts.update(t)?;
    let values = c.parameter_state.effective_values(&t.id)?;
    assert_eq!(values["name"], "changed");
    assert_eq!(values["keep"], "working");
    assert_eq!(values["private"], "old");
    assert!(!values.contains_key("removed"));
    let saved = fs::read_to_string(paths.parameter_state_file())?;
    assert!(!saved.contains("not-a-secret-yet") && !saved.contains("removed"));
    assert_eq!(c.parameter_state.reset_values(&t.id, None)?["keep"], "base");
    c.parameter_state
        .set_values(&t.id, &BTreeMap::from([("keep".into(), json!("again"))]))?;
    c.scripts.delete(&t.id)?;
    let saved: fastcmd_domain::ParameterStateFile =
        serde_json::from_slice(&fs::read(paths.parameter_state_file())?)?;
    assert!(!saved.tools.contains_key(&t.id));
    Ok(())
}
