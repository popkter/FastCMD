use std::{
    error::Error,
    fs,
    sync::{atomic::AtomicBool, Arc},
};

use fastcmd_domain::{AppEdition, AppPaths, ConfigRepository};
use fastcmd_infra::{
    storage::config_repository::JsonConfigRepository,
    updating::app_updater::{
        detect_app_edition, download_release, parse_checksum_sidecar,
        resolve_extracted_payload_dir, AppUpdater, GithubRelease, PendingUpdateStore,
        UpdateRelease, GITHUB_REPO, RELEASES_PAGE_URL,
    },
};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};

const BUNDLED: &str = "FastCmd-windows-x64-Setup.exe";
const CLEAN: &str = "FastCmd-windows-x64-Clean-Setup.exe";
const PORTABLE: &str = "FastCmd-windows-x64-Portable.zip";
const LEGACY: &str = "FastCmd-Setup.exe";

fn release(tag: &str, asset: &str, preview: bool, draft: bool) -> Value {
    json!({"tag_name":tag, "draft":draft, "prerelease":preview, "assets":[
        {"name":asset, "browser_download_url":format!("https://github.com/popkter/FastCMD/releases/download/{tag}/{asset}"), "size":3,
         "digest":"sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"}
    ]})
}

#[test]
fn selects_by_version_channel_and_platform() -> Result<(), Box<dyn Error>> {
    let windows = "FastCmd-Setup.exe";
    let releases: Vec<GithubRelease> = serde_json::from_value(json!([
        release("v2.10.0-beta.10", windows, true, false),
        release("v2.0.10", windows, false, false),
        release("v2.10.0-beta.2", windows, false, false),
        release("v2.0.9", windows, false, false),
        release("v3.0.0", windows, false, true),
        release("v2.8.0", "FastCmd-macos-arm64.zip", false, false),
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

#[test]
fn selects_the_latest_compatible_release_and_skips_partial_releases() -> Result<(), Box<dyn Error>>
{
    let releases: Vec<GithubRelease> = serde_json::from_value(json!([
        release("v2.1.0", BUNDLED, false, false),
        release("V2.2.0", CLEAN, false, false),
        release("v2.3.0", PORTABLE, false, false),
        {"tag_name":"v2.4.0"},
    ]))?;
    for (edition, version, name, matched_edition) in [
        (Some(AppEdition::Bundled), "2.2.0", CLEAN, "clean"),
        (Some(AppEdition::Clean), "2.2.0", CLEAN, "clean"),
        (Some(AppEdition::Portable), "2.3.0", PORTABLE, "portable"),
        (None, "2.3.0", PORTABLE, "portable"),
    ] {
        let selected = AppUpdater::select_release_for_edition(
            &releases,
            " V2.0.0 ",
            false,
            "windows-x64",
            edition,
        )?
        .ok_or("missing edition release")?;
        assert_eq!(selected.version, version);
        assert_eq!(selected.name, name);
        assert_eq!(selected.edition.as_deref(), Some(matched_edition));
    }
    for edition in [AppEdition::Bundled, AppEdition::Clean] {
        assert!(AppUpdater::select_release_for_edition(
            &releases,
            "2.2.0",
            true,
            "windows-x64",
            Some(edition),
        )?
        .is_none());
    }
    Ok(())
}

#[test]
fn installed_editions_prefer_clean_and_fall_back_only_to_installers() -> Result<(), Box<dyn Error>>
{
    for (names, expected, matched_edition, fallback_key) in [
        (
            &[BUNDLED, PORTABLE, CLEAN, LEGACY][..],
            Some(CLEAN),
            Some("clean"),
            Some("clean"),
        ),
        (
            &[BUNDLED][..],
            Some(BUNDLED),
            Some("bundled"),
            Some("bundled"),
        ),
        (
            &[LEGACY, PORTABLE, BUNDLED][..],
            Some(BUNDLED),
            Some("bundled"),
            Some("bundled"),
        ),
        (&[LEGACY][..], Some(LEGACY), Some("bundled"), None),
        (&[PORTABLE][..], None, None, None),
    ] {
        let releases = release_with_assets(names)?;
        for edition in [AppEdition::Bundled, AppEdition::Clean] {
            let selected = AppUpdater::select_release_for_edition(
                &releases,
                "2.0.0",
                false,
                "windows-x64",
                Some(edition),
            )?;
            assert_eq!(selected.as_ref().map(|r| r.name.as_str()), expected);
            if let Some(selected) = selected {
                assert_eq!(selected.edition.as_deref(), matched_edition);
                assert_eq!(
                    selected.fallback_url,
                    fallback_key
                        .map(|key| format!("https://fastcmd.site/downloads/tag/v2.1.0/{key}"))
                );
                assert_eq!(
                    selected.fallback_checksum_url,
                    fallback_key.map(|key| format!(
                        "https://fastcmd.site/downloads/tag/v2.1.0/{key}.sha256"
                    ))
                );
            }
        }
    }
    Ok(())
}

fn release_with_assets(names: &[&str]) -> Result<Vec<GithubRelease>, serde_json::Error> {
    let assets: Vec<_> = names
        .iter()
        .map(|name| release("v2.1.0", name, false, false)["assets"][0].clone())
        .collect();
    serde_json::from_value(json!([{"tag_name":"v2.1.0", "assets":assets}]))
}

#[test]
fn portable_only_matches_portable_packages() -> Result<(), Box<dyn Error>> {
    for (names, expected) in [
        (&[CLEAN, BUNDLED, PORTABLE, LEGACY][..], Some(PORTABLE)),
        (&[PORTABLE][..], Some(PORTABLE)),
        (&[CLEAN, BUNDLED, LEGACY][..], None),
    ] {
        let releases = release_with_assets(names)?;
        let selected = AppUpdater::select_release_for_edition(
            &releases,
            "2.0.0",
            false,
            "windows-x64",
            Some(AppEdition::Portable),
        )?;
        assert_eq!(selected.as_ref().map(|r| r.name.as_str()), expected);
        if let Some(selected) = selected {
            assert_eq!(selected.edition.as_deref(), Some("portable"));
            assert_eq!(
                selected.fallback_url.as_deref(),
                Some("https://fastcmd.site/downloads/tag/v2.1.0/portable")
            );
        }
    }
    Ok(())
}

#[test]
fn development_prefers_clean_then_bundled_then_portable_then_legacy() -> Result<(), Box<dyn Error>>
{
    let mut document = release("v2.1.0", LEGACY, false, false);
    for name in [PORTABLE, BUNDLED, CLEAN] {
        let asset = release("v2.1.0", name, false, false)["assets"][0].clone();
        document["assets"]
            .as_array_mut()
            .ok_or("assets")?
            .push(asset);
    }
    for expected in [CLEAN, BUNDLED, PORTABLE, LEGACY] {
        let releases: Vec<GithubRelease> = serde_json::from_value(json!([document.clone()]))?;
        let selected = AppUpdater::select_release(&releases, "2.0.0", false, "windows-x64")?
            .ok_or("development release")?;
        assert_eq!(selected.name, expected);
        document["assets"]
            .as_array_mut()
            .ok_or("assets")?
            .retain(|asset| asset["name"] != expected);
    }
    Ok(())
}

#[test]
fn excludes_unfinished_assets_and_checksum_sidecars() -> Result<(), Box<dyn Error>> {
    let mut unfinished = release("v3.0.0", BUNDLED, false, false);
    unfinished["assets"][0]["state"] = json!("starter");
    let mut uploaded = release("v2.1.0", BUNDLED, false, false);
    uploaded["assets"][0]["state"] = json!("UPLOADED");
    uploaded["assets"]
        .as_array_mut()
        .ok_or("assets")?
        .push(json!({
            "name": format!("{BUNDLED}.sha256"), "size": 100,
            "browser_download_url":"https://example.org/checksum", "state":"starter"
        }));
    let releases: Vec<GithubRelease> = serde_json::from_value(json!([unfinished, uploaded]))?;
    let selected = AppUpdater::select_release(&releases, "2.0.0", false, "windows-x64")?
        .ok_or("uploaded release")?;
    assert_eq!(selected.version, "2.1.0");
    assert_eq!(selected.checksum_url, None);
    Ok(())
}

#[test]
fn preserves_release_metadata_and_falls_back_for_missing_metadata() -> Result<(), Box<dyn Error>> {
    let mut document = release("V2.1.0-beta.1", CLEAN, true, false);
    document["name"] = json!("  FastCmd winter preview  ");
    document["body"] = json!(" \n## Changes\n- Safer updates\n ");
    document["html_url"] = json!("https://github.com/popkter/FastCMD/releases/tag/V2.1.0-beta.1");
    document["published_at"] = json!("2026-12-06T08:00:00Z");
    let releases: Vec<GithubRelease> = serde_json::from_value(json!([document.clone()]))?;
    let selected = AppUpdater::select_release(&releases, "2.0.0", true, "windows-x64")?
        .ok_or("preview release")?;
    assert_eq!(
        selected.release_name.as_deref(),
        Some("FastCmd winter preview")
    );
    assert_eq!(
        selected.notes.as_deref(),
        Some("## Changes\n- Safer updates")
    );
    assert_eq!(
        selected.release_page_url.as_deref(),
        document["html_url"].as_str()
    );
    assert_eq!(
        selected.published_at.as_deref(),
        Some("2026-12-06T08:00:00Z")
    );
    assert!(selected.prerelease);
    assert_eq!(selected.edition.as_deref(), Some("clean"));
    document["name"] = json!(" \n ");
    document["body"] = json!(" ");
    for unsafe_url in [
        "http://example.org/release",
        "javascript:alert(1)",
        "https://",
    ] {
        document["html_url"] = json!(unsafe_url);
        let releases: Vec<GithubRelease> = serde_json::from_value(json!([document.clone()]))?;
        let selected = AppUpdater::select_release(&releases, "2.0.0", true, "windows-x64")?
            .ok_or("preview release")?;
        assert_eq!(
            selected.release_name.as_deref(),
            Some("FastCmd 2.1.0-beta.1")
        );
        assert_eq!(selected.notes, None);
        assert_eq!(
            selected.release_page_url.as_deref(),
            Some("https://github.com/popkter/FastCMD/releases/tag/V2.1.0-beta.1")
        );
    }
    assert_eq!(GITHUB_REPO, "popkter/FastCMD");
    assert_eq!(
        RELEASES_PAGE_URL,
        "https://github.com/popkter/FastCMD/releases"
    );
    let legacy: UpdateRelease = serde_json::from_value(json!({
        "version":"2.1.0", "name":BUNDLED, "url":"file:///test", "size":3,
        "sha256":null, "checksum_url":null,
    }))?;
    assert_eq!(legacy.release_name, None);
    assert_eq!(legacy.edition, None);
    assert_eq!(legacy.tag_name, None);
    assert_eq!(legacy.fallback_url, None);
    assert_eq!(legacy.fallback_checksum_url, None);
    assert!(!legacy.prerelease);
    Ok(())
}

#[test]
fn checksum_sidecars_match_the_requested_asset() {
    let hash = "ab".repeat(32);
    for content in [
        hash.clone(),
        format!("{hash}  {BUNDLED}\n"),
        format!("{hash} *{BUNDLED}"),
        format!("{}  ./{}", hash.to_uppercase(), BUNDLED.to_uppercase()),
        format!("{}  {CLEAN}\n{hash} *./{BUNDLED}\n", "cd".repeat(32)),
    ] {
        assert_eq!(
            parse_checksum_sidecar(&content, BUNDLED),
            Some(hash.clone()),
            "{content}"
        );
    }
    for content in [
        format!("{hash}  {CLEAN}"),
        format!("{hash}  nested/{BUNDLED}"),
        format!("{}  {BUNDLED}", "x".repeat(64)),
        format!("{}  {BUNDLED}", "a".repeat(63)),
        format!("{}  {BUNDLED}", "a".repeat(65)),
        String::new(),
    ] {
        assert_eq!(parse_checksum_sidecar(&content, BUNDLED), None, "{content}");
    }
}

#[test]
fn detects_packaged_editions_without_breaking_development_builds() -> Result<(), Box<dyn Error>> {
    let temp = tempfile::tempdir()?;
    let exe = temp.path().join("fastcmd.exe");
    let manifest = temp.path().join("edition.json");
    assert_eq!(detect_app_edition(None), None);
    assert_eq!(detect_app_edition(Some(&exe)), None);
    for (name, edition) in [
        ("Bundled", AppEdition::Bundled),
        ("Clean", AppEdition::Clean),
        ("Portable", AppEdition::Portable),
    ] {
        fs::write(&manifest, serde_json::to_vec(&json!({"edition":name}))?)?;
        assert_eq!(detect_app_edition(Some(&exe)), Some(edition));
        assert_eq!(AppEdition::parse(&name.to_uppercase()), Some(edition));
        assert_eq!(serde_json::to_value(edition)?, json!(edition.as_str()));
    }
    for invalid in [
        "broken json",
        r#"{"edition":"Unknown"}"#,
        r#"{"edition":42}"#,
        "{}",
    ] {
        fs::write(&manifest, invalid)?;
        assert_eq!(detect_app_edition(Some(&exe)), None);
    }
    Ok(())
}

#[test]
fn resolves_flat_and_wrapped_portable_archives() -> Result<(), Box<dyn Error>> {
    let temp = tempfile::tempdir()?;
    let stage = temp.path();
    assert_eq!(resolve_extracted_payload_dir(stage, "fastcmd.exe"), stage);
    let wrapped = stage.join("FastCmd");
    fs::create_dir(&wrapped)?;
    fs::write(wrapped.join("FASTCMD.EXE"), b"exe")?;
    assert_eq!(resolve_extracted_payload_dir(stage, "fastcmd.exe"), wrapped);
    fs::write(stage.join("edition.json"), b"{}")?;
    assert_eq!(resolve_extracted_payload_dir(stage, "fastcmd.exe"), stage);
    fs::remove_file(stage.join("edition.json"))?;
    fs::remove_file(wrapped.join("FASTCMD.EXE"))?;
    fs::write(wrapped.join("edition.json"), b"{}")?;
    assert_eq!(resolve_extracted_payload_dir(stage, "fastcmd.exe"), wrapped);
    fs::create_dir(stage.join("another-directory"))?;
    assert_eq!(resolve_extracted_payload_dir(stage, "fastcmd.exe"), stage);
    fs::write(stage.join("fastcmd.exe"), b"exe")?;
    assert_eq!(resolve_extracted_payload_dir(stage, "FASTCMD.EXE"), stage);
    Ok(())
}

#[test]
fn pending_info_revalidates_version_size_digest_and_cleans_stale_files(
) -> Result<(), Box<dyn Error>> {
    let temp = tempfile::tempdir()?;
    let paths = AppPaths::new(temp.path());
    fastcmd_infra::storage::workspace_paths::ensure_app_paths(&paths)?;
    let config = Arc::new(JsonConfigRepository::new(paths.clone()));
    let store = PendingUpdateStore::new(paths.clone(), config.clone());
    let path = paths.updates_dir().join(BUNDLED);
    let release = UpdateRelease {
        version: "2.1.0".into(),
        name: BUNDLED.into(),
        sha256: Some(hex::encode(Sha256::digest(b"abc"))),
        size: 3,
        ..UpdateRelease::default()
    };
    fs::write(&path, b"abc")?;
    store.remember(&release, &path)?;
    let info = store.ready_info("V2.0.0")?.ok_or("pending info")?;
    assert_eq!(info.version, "2.1.0");
    assert_eq!(info.name, BUNDLED);
    assert_eq!(info.size, 3);
    assert_eq!(info.sha256, release.sha256.clone().ok_or("digest")?);
    assert_eq!(info.path, path);
    assert_eq!(store.ready("2.0.0")?, Some(path.clone()));
    for current in ["2.1.0", "2.2.0"] {
        fs::write(&path, b"abc")?;
        store.remember(&release, &path)?;
        assert_eq!(store.ready_info(current)?, None);
        assert!(config.load()?.update.pending_update.is_none());
        assert!(!path.exists());
    }
    for corrupted in [b"xyz".as_slice(), b"wrong size".as_slice()] {
        fs::write(&path, b"abc")?;
        store.remember(&release, &path)?;
        fs::write(&path, corrupted)?;
        assert_eq!(store.ready_info("2.0.0")?, None);
        assert!(config.load()?.update.pending_update.is_none());
        assert!(!path.exists());
    }
    fs::write(&path, b"abc")?;
    store.remember(&release, &path)?;
    fs::remove_file(&path)?;
    assert!(store.ready_info("2.0.0")?.is_none());
    assert!(config.load()?.update.pending_update.is_none());
    Ok(())
}

#[test]
fn rejects_unverified_remote_downloads_before_network_or_cache_use() -> Result<(), Box<dyn Error>> {
    let temp = tempfile::tempdir()?;
    fs::write(temp.path().join(BUNDLED), b"abc")?;
    let mut release = UpdateRelease {
        version: "2.1.0".into(),
        name: BUNDLED.into(),
        size: 3,
        url: "https://127.0.0.1:1/update".into(),
        ..UpdateRelease::default()
    };
    for checksum_url in [None, Some("http://127.0.0.1:1/checksum".into())] {
        release.checksum_url = checksum_url;
        let error = download_release(&release, temp.path(), &AtomicBool::new(false), |_| {})
            .err()
            .ok_or("unverified remote unexpectedly accepted")?;
        assert!(error.to_string().contains("SHA-256"));
        assert!(!temp.path().join(format!("{BUNDLED}.part")).exists());
    }
    assert_eq!(fs::read(temp.path().join(BUNDLED))?, b"abc");
    Ok(())
}

#[test]
fn reuses_verified_local_downloads_and_replaces_corrupted_destinations(
) -> Result<(), Box<dyn Error>> {
    let temp = tempfile::tempdir()?;
    let source = temp.path().join("source.zip");
    fs::write(&source, b"abc")?;
    let destination = temp.path().join("downloads");
    let release = UpdateRelease {
        version: "2.1.0".into(),
        name: PORTABLE.into(),
        size: 3,
        sha256: Some(hex::encode(Sha256::digest(b"abc"))),
        url: reqwest::Url::from_file_path(&source)
            .map_err(|_| "file URL")?
            .to_string(),
        ..UpdateRelease::default()
    };
    let cancel = AtomicBool::new(false);
    let path = download_release(&release, &destination, &cancel, |_| {})?;
    fs::write(&path, b"xyz")?;
    download_release(&release, &destination, &cancel, |_| {})?;
    assert_eq!(fs::read(&path)?, b"abc");
    fs::remove_file(&source)?;
    let mut progress = Vec::new();
    assert_eq!(
        download_release(&release, &destination, &cancel, |value| progress
            .push(value))?,
        path
    );
    assert_eq!(progress, vec![1.0]);
    fs::write(&source, b"offline without publisher checksum")?;
    let unverified = UpdateRelease {
        name: "offline.zip".into(),
        size: 0,
        sha256: None,
        ..release
    };
    let path = download_release(&unverified, &destination, &cancel, |_| {})?;
    assert_eq!(fs::read(path)?, b"offline without publisher checksum");
    Ok(())
}
