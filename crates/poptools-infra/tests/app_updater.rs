use std::{error::Error, fs};

use poptools_infra::updating::app_updater::{AppUpdater, GithubRelease};
use serde_json::{json, Value};

fn release(tag: &str, asset: &str, preview: bool, draft: bool) -> Value {
    json!({"tag_name":tag, "draft":draft, "prerelease":preview, "assets":[
        {"name":asset, "browser_download_url":"https://example.org/update", "size":3,
         "digest":"sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"}
    ]})
}

#[test]
fn selects_by_version_channel_and_platform() -> Result<(), Box<dyn Error>> {
    let windows = "PopTools-Setup.exe";
    let releases: Vec<GithubRelease> = serde_json::from_value(json!([
        release("v2.10.0-beta.10", windows, true, false),
        release("v2.0.10", windows, false, false),
        release("v2.10.0-beta.2", windows, false, false),
        release("v2.0.9", windows, false, false),
        release("v3.0.0", windows, false, true),
        release("v2.8.0", "PopTools-macos-arm64.zip", false, false),
    ]))?;
    let selected =
        |preview, platform| AppUpdater::select_release(&releases, "2.0.0", preview, platform);
    assert_eq!(
        selected(false, "windows-x64")?.ok_or("stable")?.version,
        "2.0.10"
    );
    assert_eq!(
        selected(true, "windows-x64")?.ok_or("preview")?.version,
        "2.10.0-beta.10"
    );
    assert_eq!(
        selected(true, "macos-arm64")?.ok_or("macos")?.version,
        "2.8.0"
    );
    assert!(selected(false, "windows-arm64")?.is_none());
    assert!(AppUpdater::select_release(&releases, "2.0.10+local", false, "windows-x64")?.is_none());
    Ok(())
}

#[test]
fn verifies_the_selected_digest_against_the_actual_download() -> Result<(), Box<dyn Error>> {
    let file = tempfile::NamedTempFile::new()?;
    let sha = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
    fs::write(file.path(), b"abc")?;
    AppUpdater::verify(file.path(), sha)?;
    fs::write(file.path(), b"bad")?;
    assert!(AppUpdater::verify(file.path(), sha).is_err());
    Ok(())
}
