use fastcmd_domain::{
    AppConfigSchema, GlassPreferences, HashAlgorithm, LauncherStyle, PendingUpdateRecord,
    PluginInstallRecord, PluginKind, RuntimeSourceKind, TerminalGroupSpec, TerminalTabLayout,
    ThemeMode, ToolSection, ToolSortMode, UpdateCheckFrequency,
};
use serde_json::{from_value, json, to_value, Value};
use std::error::Error;

#[test]
fn defaults_are_a_stable_v2_document() -> Result<(), Box<dyn Error>> {
    let config = AppConfigSchema::from_json_value(json!({}))?;
    assert_eq!(config, AppConfigSchema::default());
    assert_eq!(config.schema_version, 2);
    assert_eq!(config.appearance.theme_mode, ThemeMode::System);
    assert_eq!(config.appearance.theme_style, "material3");
    assert_eq!(config.appearance.language, "zh-CN");
    assert_eq!(config.appearance.last_section, ToolSection::Custom);
    assert_eq!(config.execution.custom_script_concurrency, 2);
    assert_eq!(config.bash.provider, RuntimeSourceKind::Auto);
    assert_eq!(config.python.provider, RuntimeSourceKind::Managed);
    assert_eq!(from_value::<AppConfigSchema>(to_value(&config)?)?, config);
    for invalid in [
        Value::Null,
        json!([]),
        json!({"schema_version":3}),
        json!({"schema_version":"v1"}),
    ] {
        assert!(AppConfigSchema::from_json_value(invalid).is_err());
    }
    Ok(())
}

#[test]
fn glass_preferences_default_clamp_and_round_trip() -> Result<(), Box<dyn Error>> {
    let older = AppConfigSchema::from_json_value(json!({
        "schema_version": 2, "appearance": {"theme_style": "glass"}
    }))?;
    assert_eq!(older.appearance.glass, GlassPreferences::default());

    let config = AppConfigSchema::from_json_value(json!({
        "schema_version": 2,
        "appearance": {
            "theme_style": "glass",
            "glass": {"tint": 75, "refraction": -5, "frost": 340, "highlights": "bad"}
        }
    }))?;
    assert_eq!(
        config.appearance.glass,
        GlassPreferences {
            tint: 75,
            refraction: 0,
            frost: 200,
            ..GlassPreferences::default()
        }
    );
    assert_eq!(from_value::<AppConfigSchema>(to_value(&config)?)?, config);
    Ok(())
}

#[test]
fn legacy_config_migrates_to_canonical_sections() -> Result<(), Box<dyn Error>> {
    for (theme, expected_style) in [
        ("zio", LauncherStyle::Zio),
        ("decade", LauncherStyle::Decade),
    ] {
        let config = AppConfigSchema::from_json_value(json!({
            "schema_version": 1,
            "app": {
                "theme":theme, "theme_style":"glass", "last_section":"online", "language":"en-US",
                "window_width":1200, "window_height":600, "window_centered":true,
                "middle_panel_color":"navy", "terminal_enabled":true, "terminal_tab_layout":"vertical",
                "open_terminal_groups":[{"title":"Working","color":"teal","tabs":[{"title":"A","directory":"/projects","active":true}]}],
                "floating_launcher_enabled":false, "floating_launcher_position":{"screen":"external","vertical_ratio":0.82},
                "skipped_update_version":"2.1", "last_update_check_at":421.5, "update_check_frequency":"daily"
            },
            "execution":{"max_parallel":4},
            "android":{"preferred_device":"old-serial","provider":"custom","custom_executable":"/tools/adb","custom_scrcpy":"/tools/scrcpy"},
            "custom_tools":{"sort_mode":"usage","order":["a","a","b"],"added_at":{"a":1.5}},
            "python":{"provider":"custom","custom_executable":"/bin/python","custom_version":"3.12"}
        }))?;
        assert_eq!(config.appearance.theme_mode, ThemeMode::Dark);
        assert_eq!(config.appearance.theme_style, "glass");
        assert_eq!(config.appearance.last_section, ToolSection::Preset);
        assert_eq!(config.appearance.language, "en-US");
        assert_eq!(config.floating_launcher.style, expected_style);
        assert!(!config.floating_launcher.enabled);
        assert_eq!(config.floating_launcher.position.screen, "external");
        assert_eq!(config.terminal.tab_layout, TerminalTabLayout::Vertical);
        assert!(config.terminal.open_groups[0].tabs[0].active);
        assert_eq!(config.execution.custom_script_concurrency, 3);
        assert_eq!(config.android.selected_device, "old-serial");
        assert_eq!(
            config.android.custom_scrcpy.as_deref(),
            Some("/tools/scrcpy")
        );
        assert_eq!(config.android.runtime.provider, RuntimeSourceKind::Custom);
        assert_eq!(config.python.custom_version, "3.12");
        assert_eq!(
            config.update.update_check_frequency,
            UpdateCheckFrequency::Daily
        );
        assert_eq!(config.update.last_auto_update_check_at, 421.5);
        assert_eq!(config.custom_tools.sort_mode, ToolSortMode::Usage);
        assert_eq!(config.custom_tools.order, ["a", "b"]);
        let persisted = to_value(&config)?;
        assert_eq!(persisted["schema_version"], 2);
        assert!(persisted.get("app").is_none());
        for key in [
            "window_width",
            "window_height",
            "window_centered",
            "middle_panel_color",
            "preferred_device",
        ] {
            assert!(!persisted.to_string().contains(key));
        }
        assert_eq!(from_value::<AppConfigSchema>(persisted)?, config);
    }
    let explicit = AppConfigSchema::from_json_value(json!({
        "app":{"theme":"decade","floating_launcher_style":"zio"},
        "android":{"preferred_device":"old","selected_device":"new"}
    }))?;
    assert_eq!(explicit.floating_launcher.style, LauncherStyle::Zio);
    assert_eq!(explicit.android.selected_device, "new");
    Ok(())
}

#[test]
fn preference_fields_recover_individually() -> Result<(), Box<dyn Error>> {
    let config = AppConfigSchema::from_json_value(json!({
        "schema_version":2,
        "appearance":{"theme_mode":[],"theme_style":"winxp","console_expanded":false},
        "terminal":{"enabled":true,"tab_layout":13,"sidebar_width":1000,
            "open_groups":[{"title":"multi","color":"bad","tabs":[{"directory":"x\0z"},{"directory":"/good","active":true}]}]},
        "floating_launcher":{"style":"decade","position":{"screen":"monitor 2","vertical_ratio":-1}},
        "execution":{"custom_script_concurrency":42,"confirm_untrusted_commands":false,"default_timeout_seconds":0},
        "python":true, "powershell":{"provider":{},"custom_version":"7.5"},
        "update":{"pending_update":{"size":"bad"},"last_auto_update_check_at":12,"last_update_check_at":-2},
        "custom_tools":{"usage_count":{"bad":true,"good":5},"added_at":{"bad":false,"good":3.5},"recent_tools":[3,"valid"]}
    }))?;
    assert_eq!(config.appearance.theme_mode, ThemeMode::System);
    assert_eq!(config.appearance.theme_style, "winxp");
    assert!(!config.appearance.console_expanded);
    assert!(config.terminal.enabled);
    assert_eq!(config.terminal.tab_layout, TerminalTabLayout::Horizontal);
    assert_eq!(config.terminal.sidebar_width, 360);
    assert_eq!(config.terminal.open_groups[0].color, "slate");
    assert_eq!(config.terminal.open_groups[0].tabs.len(), 2);
    assert_eq!(config.terminal.open_groups[0].tabs[0].directory, "");
    assert_eq!(config.terminal.open_groups[0].tabs[1].directory, "/good");
    assert_eq!(config.floating_launcher.position.vertical_ratio, 0.5);
    assert_eq!(config.floating_launcher.position.screen, "monitor 2");
    assert_eq!(config.execution.custom_script_concurrency, 5);
    assert_eq!(config.execution.default_timeout_seconds, 300);
    assert!(!config.execution.confirm_untrusted_commands);
    assert_eq!(config.powershell.provider, RuntimeSourceKind::Managed);
    assert_eq!(config.powershell.custom_version, "7.5");
    assert_eq!(config.update.last_auto_update_check_at, 12.0);
    assert_eq!(config.update.last_update_check_at, 0.0);
    assert!(config.update.pending_update.is_none());
    assert_eq!(config.custom_tools.usage_count.len(), 1);
    assert_eq!(config.custom_tools.added_at["good"], 3.5);
    assert_eq!(config.custom_tools.recent_tools, ["valid"]);
    Ok(())
}

#[test]
fn pending_updates_validate_portably_before_use() -> Result<(), Box<dyn Error>> {
    let record =
        json!({"version":" v2 ", "file_name":"更新.zip", "size":150, "sha256":"AB".repeat(32)});
    let valid: PendingUpdateRecord = from_value(record.clone())?;
    assert_eq!(valid.version, "v2");
    assert_eq!(valid.sha256, "ab".repeat(32));
    valid.validate()?;
    for name in [
        "",
        ".",
        "..",
        "../file",
        r"..\file",
        r"C:asset",
        "/asset",
        "bad\0name",
        ".. ",
        "NUL.zip",
        r"\\host\file",
    ] {
        let mut invalid = record.clone();
        invalid["file_name"] = name.into();
        assert!(
            from_value::<PendingUpdateRecord>(invalid).is_err(),
            "{name:?}"
        );
    }
    for (field, bad) in [
        ("size", json!(0)),
        ("size", json!(-2)),
        ("version", json!(" ")),
        ("sha256", json!("a".repeat(63))),
        ("sha256", json!("g".repeat(64))),
    ] {
        let mut invalid = record.clone();
        invalid[field] = bad;
        assert!(from_value::<PendingUpdateRecord>(invalid).is_err());
    }
    Ok(())
}

#[test]
fn terminal_groups_restore_explicit_and_legacy_persistence() -> Result<(), Box<dyn Error>> {
    assert!(TerminalGroupSpec::default().persistent);
    assert!(from_value::<TerminalGroupSpec>(json!({}))?.persistent);
    for (mut group, persistent) in [
        (json!({"title":"", "color":"slate"}), false),
        (
            json!({"title":"", "color":"slate", "persistent":true}),
            true,
        ),
        (json!({"title":"Working", "color":"slate"}), true),
        (json!({"title":"", "color":"blue"}), true),
        (
            json!({"title":"Working", "color":"blue", "persistent":false}),
            false,
        ),
        (
            json!({"title":"", "color":"slate", "persistent":"true"}),
            false,
        ),
    ] {
        group["tabs"] = json!([{"title":"Shell", "directory":"/work", "active":true}]);
        let config = AppConfigSchema::from_json_value(json!({
            "schema_version":2,
            "terminal":{"open_groups":[group]}
        }))?;
        assert_eq!(config.terminal.open_groups.len(), 1);
        assert_eq!(config.terminal.open_groups[0].persistent, persistent);
        assert_eq!(config.terminal.open_groups[0].tabs.len(), 1);
        assert_eq!(from_value::<AppConfigSchema>(to_value(&config)?)?, config);
    }
    Ok(())
}

#[test]
fn terminal_titles_count_characters_and_invalid_directories_are_rejected(
) -> Result<(), Box<dyn Error>> {
    let group: TerminalGroupSpec = from_value(json!({
        "title":"组".repeat(65),"color":"blue","tabs":[{"title":"🚀".repeat(61),"directory":"/work","active":true}]
    }))?;
    assert_eq!(group.title, "组".repeat(60));
    assert_eq!(group.tabs[0].title, "🚀".repeat(60));
    assert_eq!(group.color, "blue");
    group.validate()?;
    let invalid_color: TerminalGroupSpec = from_value(json!({"color":"cyan"}))?;
    assert_eq!(invalid_color.color, "slate");
    assert!(from_value::<TerminalGroupSpec>(json!({"tabs":[{"directory":"x\0y"}]})).is_err());
    Ok(())
}

#[test]
fn plugin_records_enforce_exclusion_and_safe_directory_names() -> Result<(), Box<dyn Error>> {
    let package = json!({"version":"3.12", "url":"https://example.org/python.zip", "algorithm":"sha512", "digest":"c".repeat(128), "inner":"tools"});
    let record: PluginInstallRecord =
        from_value(json!({"directory":"3.12-0123abcd", "package":package}))?;
    assert_eq!(
        record.package.as_ref().map(|p| p.algorithm),
        Some(HashAlgorithm::Sha512)
    );
    record.validate()?;
    assert!(from_value::<PluginInstallRecord>(json!({"removed":true}))?.removed);
    for name in [
        "",
        ".",
        "..",
        "../old",
        r"..\old",
        r"C:\outside",
        "C:relative",
        "NUL",
        "bad\0name",
    ] {
        assert!(
            from_value::<PluginInstallRecord>(json!({"directory":name})).is_err(),
            "{name:?}"
        );
    }
    assert!(
        from_value::<PluginInstallRecord>(json!({"removed":true, "directory":"active"})).is_err()
    );
    assert!(from_value::<PluginInstallRecord>(json!({"removed":true, "package":package})).is_err());
    assert_eq!(to_value(PluginKind::Powershell)?, "powershell");
    Ok(())
}
