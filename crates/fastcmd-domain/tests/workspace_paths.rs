use fastcmd_domain::{platform_key, single_path_segment, AppPaths};
use std::{env, path::Path};

#[test]
fn paths_are_independent_snapshots() {
    let a = AppPaths::new("first");
    let b = AppPaths::new("second");
    let copy = a.clone();
    let mut derived = copy.scripts_dir();
    derived.push("edited");
    assert_eq!(a, copy);
    assert_ne!(a, b);
    assert_eq!(a.scripts_dir(), Path::new("first").join("scripts"));
    assert_eq!(b.scripts_dir(), Path::new("second").join("scripts"));
}

#[test]
fn required_directories_describe_the_workspace_layout() {
    let paths = AppPaths::new("root");
    let dirs = paths.required_directories();
    assert_eq!(
        dirs,
        [
            paths.custom_tools_dir(),
            paths.override_tools_dir(),
            paths.scripts_dir(),
            paths.outputs_dir(),
            paths.backups_dir(),
            paths.logs_dir(),
            paths.runtime_dir(),
            paths.python_runtime_dir(),
            paths.python_venv_dir(),
            paths.plugins_dir(),
            paths.updates_dir(),
            paths.themes_dir(),
            paths.video_cache_dir(),
        ]
    );
    // The layout is the single source of truth: every directory sits under the
    // workspace root and no accessor-derived file appears among them.
    for dir in &dirs {
        assert!(dir.starts_with("root"), "{dir:?} must live under the root");
        assert_ne!(dir, &paths.config_file());
        assert_ne!(dir, &paths.video_session_file());
        assert_ne!(dir, &paths.parameter_state_file());
    }
}

#[test]
fn platform_keys_match_runtime_manifest_names() {
    let expected = match (env::consts::OS, env::consts::ARCH) {
        ("windows", "x86_64") => Some("windows-x64"),
        ("windows", "aarch64") => Some("windows-arm64"),
        ("macos", "x86_64") => Some("macos-x64"),
        ("macos", "aarch64") => Some("macos-arm64"),
        _ => None,
    };
    assert_eq!(platform_key().ok(), expected);
}

#[test]
fn single_path_segment_rejects_windows_reserved_names() {
    for valid in ["工具 1", "run.py", "CONSOLE", "component", "a b"] {
        assert!(single_path_segment(valid), "{valid:?} should be portable");
    }
    for invalid in [
        "",
        " ",
        "trailing ",
        "trailing.",
        "a/b",
        "a\\b",
        "a:b",
        "a*b",
        "a?b",
        "a\"b",
        "a<b",
        "a>b",
        "a|b",
        "a\u{7}b",
        "CON",
        "PRN",
        "AUX",
        "NUL",
        "CONIN$",
        "CONOUT$",
        "com1",
        "COM9",
        "lpt1.exe",
        "LPT9.",
    ] {
        assert!(
            !single_path_segment(invalid),
            "{invalid:?} must be rejected"
        );
    }
}
