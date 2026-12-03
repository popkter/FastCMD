use poptools_domain::{AndroidDeviceMode, ParameterKind, ToolDefinition, ToolOrigin, ToolSection};
use serde_json::{json, Value};
use std::{collections::BTreeSet, error::Error, fs, path::Path};

fn definition(id: &str) -> Value {
    json!({
        "id": id, "title": "Sample", "section": "custom",
        "executor": { "kind": "process", "command": "example" }
    })
}

#[test]
fn load_every_bundled_tool_and_round_trip_its_definition() -> Result<(), Box<dyn Error>> {
    let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../resources/tools");
    let mut ids = BTreeSet::new();
    for entry in fs::read_dir(dir)? {
        let file = entry?.path();
        if file.extension().and_then(|s| s.to_str()) != Some("json") {
            continue;
        }
        let content = serde_json::from_slice(&fs::read(&file)?)?;
        let entries = match content {
            Value::Array(array) => array,
            single => vec![single],
        };
        for item in entries {
            let tool = ToolDefinition::from_json_value(item)?;
            tool.validate()?;
            assert_eq!(tool.origin, ToolOrigin::Builtin);
            assert_eq!(tool.section, ToolSection::Preset);
            let encoded = serde_json::to_value(&tool)?;
            let decoded: ToolDefinition = serde_json::from_value(encoded.clone())?;
            assert_eq!(serde_json::to_value(decoded)?, encoded);
            if tool.id == "preset.android.scrcpy" {
                assert_eq!(tool.parameters[0].kind, ParameterKind::Integer);
                assert_eq!(tool.parameters[0].default, "0");
            }
            assert!(ids.insert(tool.id), "duplicate tool in {}", file.display());
        }
    }
    assert_eq!(
        ids,
        [
            "preset.android.recording",
            "preset.android.scrcpy",
            "preset.colors",
            "preset.jira_feishu",
            "preset.video_preview"
        ]
        .map(String::from)
        .into_iter()
        .collect()
    );
    Ok(())
}

#[test]
fn migrate_ids_and_distinguish_builtin_local_tools_from_user_tools() -> Result<(), Box<dyn Error>> {
    for (id, section, origin, expected_id, expected_section) in [
        (
            "online.colors",
            "online",
            None,
            "preset.colors",
            ToolSection::Preset,
        ),
        (
            "local.android.scrcpy",
            "local",
            None,
            "preset.android.scrcpy",
            ToolSection::Preset,
        ),
        (
            "custom.old",
            "local",
            Some("custom"),
            "custom.old",
            ToolSection::Custom,
        ),
        (
            "custom.override",
            "local",
            Some("override"),
            "custom.override",
            ToolSection::Custom,
        ),
    ] {
        let mut json = definition(id);
        json["section"] = section.into();
        if let Some(origin) = origin {
            json["origin"] = origin.into();
        }
        let tool = ToolDefinition::from_json_value(json)?;
        assert_eq!(tool.id, expected_id);
        assert_eq!(tool.section, expected_section);
        assert_eq!(tool.executor.android_device_mode, AndroidDeviceMode::Auto);
    }
    Ok(())
}

#[test]
fn enforce_ascii_tool_ids_unicode_parameter_ids_and_numeric_bounds() -> Result<(), Box<dyn Error>> {
    for id in [
        "",
        "_a",
        ".a",
        "-a",
        "a/b",
        "a\\b",
        "带空格",
        "abc\n",
        &"a".repeat(201),
    ] {
        assert!(
            ToolDefinition::from_json_value(definition(id)).is_err(),
            "{id:?}"
        );
    }
    let mut json = definition(&format!("1{}", "._-a".repeat(49)));
    json["parameters"] = json!([{"id":"记录_2", "label":"名称"}]);
    let mut tool = ToolDefinition::from_json_value(json.clone())?;
    tool.id = "bad/path".to_owned();
    assert!(tool.validate().is_err());
    ToolDefinition::from_json_value(definition(&"a".repeat(200)))?;
    for id in ["", "___", "bad-id", "x y", "dir/name"] {
        json["parameters"][0]["id"] = id.into();
        assert!(
            ToolDefinition::from_json_value(json.clone()).is_err(),
            "{id:?}"
        );
    }
    for (field, value) in [
        ("revision", 0),
        ("timeout_seconds", 0),
        ("timeout_seconds", 86401),
    ] {
        let mut json = definition("ok");
        if field == "revision" {
            json[field] = value.into();
        } else {
            json["executor"][field] = value.into();
        }
        assert!(ToolDefinition::from_json_value(json).is_err());
    }
    Ok(())
}
