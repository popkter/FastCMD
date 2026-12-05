use fastcmd_domain::{platform_key, AppPaths};
use std::{env, error::Error, fs, path::Path, process::Command};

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
fn environment_override_is_used() -> Result<(), Box<dyn Error>> {
    // Run the environment-sensitive assertion in a child so parallel tests never share a mutation.
    const CHILD: &str = "POPTOOLS_TEST_EXPECTED_ROOT";
    if let Some(expected) = env::var_os(CHILD) {
        assert_eq!(
            AppPaths::from_environment()?.data_dir(),
            Path::new(&expected)
        );
        return Ok(());
    }
    let temp = tempfile::tempdir()?;
    let workspace = temp.path().join("工作区 with spaces");
    let primary = temp.path().join("primary");
    for (fastcmd, expected) in [
        ("", &workspace),
        (primary.to_str().ok_or("non-UTF-8 path")?, &primary),
    ] {
        let result = Command::new(env::current_exe()?)
            .args(["--exact", "environment_override_is_used"])
            .env("FASTCMD_DATA_DIR", fastcmd)
            .env("POPTOOLS_DATA_DIR", &workspace)
            .env(CHILD, expected)
            .status()?;
        assert!(result.success());
    }
    Ok(())
}

#[test]
fn ensure_creates_directories_and_preserves_workspace_files() -> Result<(), Box<dyn Error>> {
    let temp = tempfile::tempdir()?;
    let root = temp.path().join("new workspace");
    let paths = AppPaths::new(&root);
    assert!(!root.exists());
    paths.ensure()?;
    for (dir, relative) in [
        (paths.tools_dir(), "tools"),
        (paths.custom_tools_dir(), "tools/custom"),
        (paths.override_tools_dir(), "tools/overrides"),
        (paths.scripts_dir(), "scripts"),
        (paths.outputs_dir(), "outputs"),
        (paths.backups_dir(), "backups"),
        (paths.logs_dir(), "logs"),
        (paths.runtime_dir(), "runtime"),
        (paths.python_dir(), "python"),
        (paths.python_runtime_dir(), "python/runtime"),
        (paths.python_venv_dir(), "python/venv"),
        (paths.plugins_dir(), "plugins"),
        (paths.updates_dir(), "updates"),
        (paths.themes_dir(), "themes"),
        (paths.video_cache_dir(), "video-preview-cache"),
    ] {
        assert_eq!(dir, root.join(relative));
        assert!(dir.is_dir());
    }
    assert_eq!(paths.video_session_file(), root.join("video-preview.json"));
    assert_eq!(paths.config_file(), root.join("config.json"));
    assert!(!paths.video_session_file().exists());
    assert!(!paths.config_file().exists());
    fs::write(paths.config_file(), "existing")?;
    paths.ensure()?;
    assert_eq!(fs::read_to_string(paths.config_file())?, "existing");
    assert!(AppPaths::new(paths.config_file()).ensure().is_err());
    Ok(())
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
