use std::{error::Error, fs, path::Path, time::Duration};

use fastcmd_domain::{
    AppConfigSchema, AppPaths, ConfigRepository, ToolOrigin, ToolRepository, ToolSection,
};
use fastcmd_infra::storage::{
    atomic_json::AtomicJsonFile, config_repository::JsonConfigRepository,
    json_tool_repository::JsonToolRepository,
};
use serde_json::{json, Value};

fn backups(dir: &Path) -> std::io::Result<Vec<Vec<u8>>> {
    fs::read_dir(dir)?
        .map(|entry| fs::read(entry?.path()))
        .collect()
}

#[test]
fn atomic_replacement_and_timestamped_backups_preserve_exact_bytes() -> Result<(), Box<dyn Error>> {
    let workspace = tempfile::tempdir()?;
    let paths = AppPaths::new(workspace.path());
    let file = AtomicJsonFile::new(paths.backups_dir());
    let target = workspace.path().join("nested/state.json");
    assert!(file.backup(&target, "before")?.is_none());
    file.write(&target, &json!({"state":"old"}))?;
    let bytes = fs::read(&target)?;
    let first = file.backup(&target, "before")?.ok_or("missing backup")?;
    let second = file.backup(&target, "before")?.ok_or("missing backup")?;
    assert_ne!(first, second);
    assert_eq!(fs::read(first)?, bytes);
    assert!(second.starts_with(paths.backups_dir()));
    assert!(file
        .write(&target, &std::collections::BTreeMap::from([((1, 2), 1)]))
        .is_err());
    assert_eq!(fs::read(&target)?, bytes);
    file.write(&target, &json!({"state":"new"}))?;
    assert_eq!(
        serde_json::from_slice::<Value>(&fs::read(target)?)?["state"],
        "new"
    );
    assert_eq!(fs::read_dir(workspace.path().join("nested"))?.count(), 1);
    Ok(())
}

#[test]
fn config_migrates_on_disk_and_preserves_the_original() -> Result<(), Box<dyn Error>> {
    let temp = tempfile::tempdir()?;
    let paths = AppPaths::new(temp.path());
    let legacy = br#"{"app":{"language":"en-US","terminal_sidebar_width":315}}"#;
    fs::write(paths.config_file(), legacy)?;
    let repository = JsonConfigRepository::new(paths.clone());
    let migrated = repository.load()?;
    assert_eq!(migrated.appearance.language, "en-US");
    assert_eq!(migrated.terminal.sidebar_width, 315);
    let persisted: Value = serde_json::from_slice(&fs::read(paths.config_file())?)?;
    assert_eq!(persisted["schema_version"], 2);
    assert!(persisted.get("app").is_none());
    assert_eq!(repository.load()?, migrated);
    assert_eq!(backups(&paths.backups_dir())?, [legacy.to_vec()]);
    Ok(())
}

#[test]
fn config_reloads_after_a_length_or_modification_time_change() -> Result<(), Box<dyn Error>> {
    let temp = tempfile::tempdir()?;
    let paths = AppPaths::new(temp.path());
    let repo = JsonConfigRepository::new(paths.clone());
    let path = paths.config_file();
    let save = |lang: &str| {
        fs::write(
            &path,
            json!({"schema_version":2,"appearance":{"language":lang}}).to_string(),
        )
    };
    save("en")?;
    let timestamp = fs::metadata(&path)?.modified()?;
    assert_eq!(repo.load()?.appearance.language, "en");
    save("de-DE")?;
    fs::File::options()
        .write(true)
        .open(&path)?
        .set_modified(timestamp)?;
    assert_eq!(repo.load()?.appearance.language, "de-DE");
    save("en-US")?;
    fs::File::options()
        .write(true)
        .open(&path)?
        .set_modified(timestamp)?;
    assert_eq!(repo.load()?.appearance.language, "de-DE");
    fs::File::options()
        .write(true)
        .open(&path)?
        .set_modified(timestamp + Duration::from_secs(10))?;
    assert_eq!(repo.load()?.appearance.language, "en-US");
    fs::remove_file(path)?;
    assert_eq!(repo.load()?, AppConfigSchema::default());
    Ok(())
}

#[test]
fn corrupt_config_is_backed_up_once_before_default_replacement() -> Result<(), Box<dyn Error>> {
    let temp = tempfile::tempdir()?;
    let paths = AppPaths::new(temp.path());
    fs::write(paths.config_file(), [0xff, 0x01])?;
    let repo = JsonConfigRepository::new(paths.clone());
    assert_eq!(repo.load()?, AppConfigSchema::default());
    assert_eq!(repo.load()?, AppConfigSchema::default());
    assert_eq!(backups(&paths.backups_dir())?, [vec![0xff, 0x01]]);
    assert_eq!(
        serde_json::from_slice::<Value>(&fs::read(paths.config_file())?)?["schema_version"],
        2
    );
    Ok(())
}

#[test]
fn invalid_tools_are_quarantined_and_valid_legacy_custom_entries_remain_editable(
) -> Result<(), Box<dyn Error>> {
    let temp = tempfile::tempdir()?;
    let paths = AppPaths::new(temp.path());
    fs::create_dir_all(paths.custom_tools_dir())?;
    let bad = paths.custom_tools_dir().join("broken.json");
    fs::write(&bad, b"{")?;
    fs::write(paths.custom_tools_dir().join("invalid.json"), b"{}")?;
    let good = json!({"id":"custom.ok","section":"local","origin":"override","editable":false,"title":"ok","executor":{"kind":"bash","command":"pwd"}});
    fs::write(
        paths.custom_tools_dir().join("old-name.json"),
        good.to_string(),
    )?;
    let repo = JsonToolRepository::new(paths.clone());
    let found = repo.list_tools()?;
    assert_eq!(found.len(), 1);
    assert_eq!(found[0].section, ToolSection::Custom);
    assert_eq!(found[0].origin, ToolOrigin::Custom);
    assert!(found[0].editable);
    assert!(!bad.exists());
    assert!(paths.custom_tools_dir().join("custom.ok.json").is_file());
    assert_eq!(repo.list_tools()?, found);
    assert_eq!(backups(&paths.backups_dir())?.len(), 2);
    for invalid in ["../escape", "NUL", "C:outside"] {
        assert!(repo.delete_tool(invalid).is_err());
        assert!(repo.remove_override(invalid).is_err());
    }
    assert!(repo.delete_tool("custom.ok")?);
    assert!(!repo.delete_tool("custom.ok")?);
    Ok(())
}

#[test]
fn filename_case_differences_leave_the_tool_readable_and_deletable() -> Result<(), Box<dyn Error>> {
    let temp = tempfile::tempdir()?;
    let paths = AppPaths::new(temp.path());
    fs::create_dir_all(paths.custom_tools_dir())?;
    let tool = json!({"id":"custom.Mixed","section":"custom","title":"Case","executor":{"kind":"bash","command":"pwd"}});
    fs::write(
        paths.custom_tools_dir().join("custom.mixed.json"),
        tool.to_string(),
    )?;
    let repo = JsonToolRepository::new(paths);
    assert_eq!(repo.list_tools()?.len(), 1);
    assert!(repo.delete_tool("custom.Mixed")?);
    assert!(repo.list_tools()?.is_empty());
    Ok(())
}

mod tools {
    use std::{error::Error, path::Path};

    use fastcmd_domain::{AppPaths, ToolDefinition, ToolOrigin, ToolRepository};
    use fastcmd_infra::storage::{
        custom_tool_transfer::{decode_custom_tool, encode_custom_tool},
        json_tool_repository::JsonToolRepository,
        tool_registry::ToolRegistry,
    };
    use serde_json::{json, Value};

    fn script() -> Value {
        json!({
            "id": "custom.shared",
            "title": "日志",
            "section": "custom",
            "origin": "custom",
            "executor": {
                "kind": "powershell",
                "command": "pVal token = ${令牌@secret=private-token}\r\necho ${token} ${mode:On=1|Off=0}",
                "cwd": "${folder@dir:C:/private-folder}",
                "args": ["${arg:private-arg}"],
                "env": {"LOG": "${log=private-log}"}
            },
            "parameters": [{"id":"token", "label":"令牌", "kind":"secret", "default":"private-password"}]
        })
    }

    #[test]
    fn clipboard_removes_only_saved_defaults_and_preserves_the_local_tool(
    ) -> Result<(), Box<dyn Error>> {
        let tool = ToolDefinition::from_json_value(script())?;
        let encoded = encode_custom_tool(&tool)?;
        let exported: Value = serde_json::from_str(&encoded)?;
        assert_eq!(exported["format"], "fastcmd.custom-script");
        assert_eq!(exported["format_version"], 1);
        assert!(exported["tool"]["parameters"][0].get("default").is_none());
        assert!(!encoded.contains("private-"));
        let imported = decode_custom_tool(&encoded)?;
        let mut legacy = exported.clone();
        legacy["format"] = json!("poptools.custom-script");
        assert_eq!(decode_custom_tool(&legacy.to_string())?, imported);
        assert_eq!(
            imported.executor.command,
            "pVal token = ${令牌@secret}\r\necho ${token} ${mode:On=1|Off=0}"
        );
        assert_eq!(imported.executor.cwd.as_deref(), Some("${folder@dir}"));
        assert_eq!(imported.executor.args, ["${arg}"]);
        assert_eq!(imported.executor.env["LOG"], "${log}");
        assert_eq!(imported.parameters[0].default, "");
        assert_eq!(tool, ToolDefinition::from_json_value(script())?);
        Ok(())
    }

    #[test]
    fn clipboard_supports_legacy_raw_definitions_and_validates_imports(
    ) -> Result<(), Box<dyn Error>> {
        let mut raw = script();
        raw["origin"] = json!("override");
        raw["section"] = json!("local");
        raw["enabled"] = json!(false);
        raw["editable"] = json!(false);
        let imported = decode_custom_tool(&raw.to_string())?;
        assert_eq!(imported.origin, ToolOrigin::Custom);
        assert!(imported.enabled && imported.editable);

        let valid: Value = serde_json::from_str(&encode_custom_tool(&imported)?)?;
        for (field, value) in [
            ("format_version", json!(2)),
            ("format_version", json!(true)),
            ("format", json!("other")),
            ("extra", json!(1)),
        ] {
            let mut invalid = valid.clone();
            invalid[field] = value;
            assert!(decode_custom_tool(&invalid.to_string()).is_err());
        }
        for (field, value) in [
            ("section", "preset"),
            ("id", "../invalid"),
            ("unknown", "field"),
        ] {
            let mut invalid = script();
            invalid[field] = json!(value);
            assert!(decode_custom_tool(&invalid.to_string()).is_err());
        }
        for (field, value) in [("kind", "internal"), ("command", "  ")] {
            let mut invalid = script();
            invalid["executor"][field] = json!(value);
            assert!(decode_custom_tool(&invalid.to_string()).is_err());
        }
        for text in ["", "[]", "null", "{"] {
            assert!(decode_custom_tool(text).is_err());
        }
        Ok(())
    }

    #[test]
    fn registry_merges_four_real_presets_with_overrides_and_custom_tools(
    ) -> Result<(), Box<dyn Error>> {
        let data = tempfile::tempdir()?;
        let paths = AppPaths::new(data.path());
        let repository = JsonToolRepository::new(paths);
        let bundled = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../resources/tools");
        let registry = ToolRegistry::load(&bundled, &repository)?;
        let ids: Vec<_> = registry.all().into_iter().map(|t| t.id.as_str()).collect();
        assert_eq!(
            ids,
            [
                "preset.android.recording",
                "preset.android.scrcpy",
                "preset.video_preview",
                "preset.colors"
            ]
        );

        let mut colors = registry
            .get("preset.colors")
            .ok_or("missing colors")?
            .clone();
        colors.origin = ToolOrigin::Override;
        colors.title = "My palette".into();
        repository.save_tool(&colors)?;
        let mut removed = colors.clone();
        removed.id = "preset.retired".into();
        repository.save_tool(&removed)?;
        repository.save_tool(&ToolDefinition::from_json_value(script())?)?;

        let registry = ToolRegistry::load(&bundled, &repository)?;
        assert_eq!(registry.all().len(), 5);
        assert_eq!(registry.all()[0].id, "custom.shared");
        assert_eq!(registry.get("preset.colors"), Some(&colors));
        assert!(registry.get("preset.retired").is_none());
        colors.enabled = false;
        repository.save_tool(&colors)?;
        let registry = ToolRegistry::load(&bundled, &repository)?;
        assert!(registry.all().iter().all(|tool| tool.id != colors.id));
        repository.remove_override(&colors.id)?;
        let registry = ToolRegistry::load(&bundled, &repository)?;
        assert_eq!(
            registry.get(&colors.id).map(|t| t.origin),
            Some(ToolOrigin::Builtin)
        );
        Ok(())
    }
}

#[test]
fn parameter_state_atomic_roundtrip_and_recovery() -> Result<(), Box<dyn std::error::Error>> {
    use fastcmd_domain::{AppPaths, ParameterStateFile};
    use fastcmd_infra::storage::parameter_state_store::ParameterStateStore;
    let tmp = tempfile::tempdir()?;
    let paths = AppPaths::new(tmp.path());
    let store = ParameterStateStore::new(&paths);
    assert_eq!(store.load()?, ParameterStateFile::default());
    let state: ParameterStateFile =
        serde_json::from_value(serde_json::json!({"tools":{"custom.one":{"text":""}}}))?;
    store.save(&state)?;
    assert_eq!(store.load()?, state);
    std::fs::write(paths.parameter_state_file(), b"broken json")?;
    assert_eq!(store.load()?, ParameterStateFile::default());
    assert_eq!(store.load()?, ParameterStateFile::default());
    let backup = std::fs::read_dir(paths.backups_dir())?
        .next()
        .ok_or("missing backup")??
        .path();
    assert_eq!(std::fs::read(backup)?, b"broken json");
    Ok(())
}
