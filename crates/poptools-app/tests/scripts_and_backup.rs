use poptools_app::{
    features::scripts::WorkspaceCatalog, AppError, AppResult, ScriptCatalogService,
    ToolAnalysisService, WorkspaceBackupService,
};
use poptools_domain::{AppPaths, ConfigRepository, ToolDefinition, ToolSortMode::*};
use poptools_infra::storage::config_repository::JsonConfigRepository;
use serde_json::json;
use std::{fs, path::Path, sync::Arc};
use tempfile::tempdir;

struct Workspace {
    paths: AppPaths,
    config: Arc<JsonConfigRepository>,
    scripts: ScriptCatalogService,
    backup: WorkspaceBackupService,
}
fn workspace(root: &Path) -> AppResult<Workspace> {
    let paths = AppPaths::new(root);
    paths.ensure()?;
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
