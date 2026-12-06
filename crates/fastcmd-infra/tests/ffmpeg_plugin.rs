use std::{
    env,
    error::Error,
    fs::{self, File},
    io::Write,
    path::Path,
    process::Command,
    sync::atomic::AtomicBool,
};

use fastcmd_domain::{AppPaths, HashAlgorithm, PluginKind, PluginPackage};
use fastcmd_infra::{
    media::MediaRuntimeResolver, runtime::plugin_service::PluginService, InfraError,
};
use sha2::{Digest, Sha256};
use zip::{write::SimpleFileOptions, ZipWriter};

const KIND: PluginKind = PluginKind::Ffmpeg;
const CHILD_DATA: &str = "FASTCMD_FFMPEG_LEASE_TEST_DATA";

fn fixture(archive: &Path, omitted: Option<&str>) -> Result<PluginPackage, Box<dyn Error>> {
    let inner = "ffmpeg-9.1-essentials_build";
    let mut zip = ZipWriter::new(File::create(archive)?);
    for name in [
        "ffmpeg",
        "ffprobe",
        "LICENSE",
        "README.txt",
        "doc/manual.html",
    ] {
        if omitted == Some(name) {
            continue;
        }
        let filename = if matches!(name, "ffmpeg" | "ffprobe") {
            format!("bin/{name}{}", env::consts::EXE_SUFFIX)
        } else {
            name.to_owned()
        };
        zip.start_file(
            format!("{inner}/{filename}"),
            SimpleFileOptions::default().unix_permissions(0o755),
        )?;
        zip.write_all(name.as_bytes())?;
    }
    zip.finish()?;
    Ok(PluginPackage {
        version: "9.1".into(),
        url: "https://example.invalid/ffmpeg.zip".into(),
        digest: hex::encode(Sha256::digest(fs::read(archive)?)),
        algorithm: HashAlgorithm::Sha256,
        inner: inner.into(),
    })
}

#[test]
fn supported_package_is_pinned_without_network_discovery() -> Result<(), Box<dyn Error>> {
    let temp = tempfile::tempdir()?;
    let service = PluginService::new(AppPaths::new(temp.path()));
    let package = service.discover_latest_package(KIND)?;
    let manifest: serde_json::Value = serde_json::from_str(include_str!(
        "../../../resources/vendor/ffmpeg-runtime.json"
    ))?;
    assert_eq!(package.version, manifest["version"]);
    assert_eq!(package.url, manifest["url"]);
    assert!(package.url.starts_with("https://"));
    assert_eq!(package.digest, manifest["sha256"]);
    assert_eq!(package.inner, manifest["inner"]);
    assert_eq!(package.algorithm, HashAlgorithm::Sha256);
    assert!(service.record(KIND)?.is_none());
    Ok(())
}

#[test]
fn install_preserves_upstream_tree_and_repair_replaces_broken_pair() -> Result<(), Box<dyn Error>> {
    let temp = tempfile::tempdir()?;
    let paths = AppPaths::new(temp.path().join("用户 data"));
    let archive = temp.path().join("ffmpeg.zip");
    let package = fixture(&archive, None)?;
    let service = PluginService::new(paths.clone());
    let first = service.install(KIND, &package, &archive)?;
    let resolver = MediaRuntimeResolver::managed(paths.clone());
    let runtime = resolver.resolve()?;
    let installed = runtime
        .ffmpeg
        .parent()
        .and_then(Path::parent)
        .ok_or("missing root")?;
    assert_eq!(fs::read(installed.join("LICENSE"))?, b"LICENSE");
    assert_eq!(fs::read(installed.join("README.txt"))?, b"README.txt");
    assert_eq!(
        fs::read(installed.join("doc/manual.html"))?,
        b"doc/manual.html"
    );
    fs::remove_file(&runtime.ffprobe)?;
    assert!(resolver.resolve().is_err());
    let repaired = service.install(KIND, &package, &archive)?;
    assert_ne!(repaired.directory, first.directory);
    assert!(resolver.resolve()?.ffprobe.is_file());
    assert!(!runtime.ffmpeg.exists());
    PluginService::new(paths).recover()?;
    assert_eq!(service.record(KIND)?, Some(repaired));
    Ok(())
}

#[test]
fn invalid_or_cancelled_updates_leave_the_active_installation_intact() -> Result<(), Box<dyn Error>>
{
    let temp = tempfile::tempdir()?;
    let paths = AppPaths::new(temp.path().join("data"));
    let archive = temp.path().join("ffmpeg.zip");
    let package = fixture(&archive, None)?;
    let service = PluginService::new(paths.clone());
    let active = service.install(KIND, &package, &archive)?;
    let executable = service.executable(KIND)?;
    for omitted in ["ffmpeg", "ffprobe", "LICENSE", "README.txt"] {
        let incomplete = fixture(&archive, Some(omitted))?;
        assert!(service.install(KIND, &incomplete, &archive).is_err());
        assert_eq!(service.record(KIND)?, Some(active.clone()));
        assert!(executable.is_file());
    }
    let valid = fixture(&archive, None)?;
    assert!(service
        .install_cancelable(KIND, &valid, &archive, &AtomicBool::new(true))
        .is_err());
    let mut bad_hash = valid;
    bad_hash.digest = "0".repeat(64);
    assert!(service.install(KIND, &bad_hash, &archive).is_err());
    assert_eq!(service.record(KIND)?, Some(active.clone()));
    let directories = fs::read_dir(paths.plugins_dir().join("ffmpeg"))?
        .filter_map(Result::ok)
        .filter(|entry| entry.file_name().to_string_lossy().starts_with(".install-"))
        .count();
    assert_eq!(directories, 1);
    Ok(())
}

#[test]
fn recovery_without_a_seed_does_not_install_ffmpeg() -> Result<(), Box<dyn Error>> {
    let temp = tempfile::tempdir()?;
    let paths = AppPaths::new(temp.path().join("data"));
    let service = PluginService::new(paths.clone());
    let root = paths.plugins_dir().join("ffmpeg");
    let abandoned = root.join(".install-abandoned");
    fs::create_dir_all(&abandoned)?;
    service.recover()?;
    assert!(!abandoned.exists());
    assert!(!service.seed(KIND)?);
    assert!(service.record(KIND)?.is_none());
    assert!(MediaRuntimeResolver::managed(paths).resolve().is_err());
    Ok(())
}

#[test]
fn corrupt_records_are_backed_up_without_removing_runtimes_and_can_be_reinstalled(
) -> Result<(), Box<dyn Error>> {
    for corrupt in [
        "{broken json",
        r#"{"removed":false,"directory":"../outside"}"#,
    ] {
        let temp = tempfile::tempdir()?;
        let paths = AppPaths::new(temp.path().join("data"));
        let archive = temp.path().join("ffmpeg.zip");
        let package = fixture(&archive, None)?;
        let service = PluginService::new(paths.clone());
        service.install(KIND, &package, &archive)?;
        let original = service.executable(KIND)?;
        let record_path = paths.plugins_dir().join("ffmpeg/installed.json");
        fs::write(&record_path, corrupt)?;

        service.recover()?;
        assert!(!record_path.exists());
        assert!(
            original.is_file(),
            "recovery must preserve unknown runtimes"
        );
        assert!(service.record(KIND)?.is_none());
        assert!(MediaRuntimeResolver::managed(paths.clone())
            .resolve()
            .is_err());
        let backups = fs::read_dir(paths.backups_dir())?.collect::<Result<Vec<_>, _>>()?;
        assert_eq!(backups.len(), 1);
        assert!(backups[0]
            .file_name()
            .to_string_lossy()
            .ends_with(".corrupt"));
        assert_eq!(fs::read_to_string(backups[0].path())?, corrupt);

        let repaired = service.install(KIND, &package, &archive)?;
        assert_eq!(service.record(KIND)?, Some(repaired));
        assert!(MediaRuntimeResolver::managed(paths)
            .resolve()?
            .ffprobe
            .is_file());
    }
    Ok(())
}

#[test]
fn unavailable_backup_storage_does_not_block_recovery_or_delete_the_record(
) -> Result<(), Box<dyn Error>> {
    let temp = tempfile::tempdir()?;
    let paths = AppPaths::new(temp.path().join("data"));
    let record_path = paths.plugins_dir().join("ffmpeg/installed.json");
    fs::create_dir_all(record_path.parent().ok_or("missing plugin root")?)?;
    fs::write(&record_path, b"{broken json")?;
    fs::write(paths.backups_dir(), b"not a directory")?;
    PluginService::new(paths).recover()?;
    assert_eq!(fs::read(record_path)?, b"{broken json");
    Ok(())
}

fn stage_seed(
    paths: &AppPaths,
    package: &PluginPackage,
    omitted: Option<&str>,
) -> Result<(), Box<dyn Error>> {
    let seed = paths.plugins_dir().join("ffmpeg/seed");
    fs::create_dir_all(seed.join("runtime/bin"))?;
    fs::write(seed.join("package.json"), serde_json::to_vec(package)?)?;
    for name in ["ffmpeg", "ffprobe", "LICENSE", "README.txt"] {
        if omitted == Some(name) {
            continue;
        }
        let relative = if matches!(name, "LICENSE" | "README.txt") {
            name.to_owned()
        } else {
            format!("bin/{name}{}", env::consts::EXE_SUFFIX)
        };
        fs::write(seed.join("runtime").join(relative), name.as_bytes())?;
    }
    Ok(())
}

#[test]
fn incomplete_seeds_remain_retryable_and_uninstall_markers_prevent_reactivation(
) -> Result<(), Box<dyn Error>> {
    for omitted in ["ffmpeg", "ffprobe", "LICENSE", "README.txt"] {
        let temp = tempfile::tempdir()?;
        let paths = AppPaths::new(temp.path().join("data"));
        let service = PluginService::new(paths.clone());
        let package = fixture(&temp.path().join("ffmpeg.zip"), None)?;
        let seed = paths.plugins_dir().join("ffmpeg/seed");
        stage_seed(&paths, &package, Some(omitted))?;
        assert!(service.seed(KIND).is_err(), "missing {omitted}");
        assert!(seed.is_dir());
        assert!(service.record(KIND)?.is_none());
        assert!(service.executable(KIND).is_err());
        stage_seed(&paths, &package, None)?;
        assert!(service.seed(KIND)?);
        assert!(!seed.exists());
        assert_eq!(
            service.record(KIND)?.and_then(|record| record.package),
            Some(package.clone())
        );
        assert!(MediaRuntimeResolver::managed(paths.clone())
            .resolve()?
            .ffprobe
            .is_file());

        service.uninstall(KIND)?;
        stage_seed(&paths, &package, None)?;
        let restarted = PluginService::new(paths.clone());
        restarted.recover()?;
        assert!(!restarted.seed(KIND)?);
        assert!(!seed.exists());
        assert!(restarted.record(KIND)?.is_some_and(|record| record.removed));
        assert!(MediaRuntimeResolver::managed(paths).resolve().is_err());
    }
    Ok(())
}

#[test]
fn child_cannot_remove_a_leased_ffmpeg() -> Result<(), Box<dyn Error>> {
    if let Some(data) = env::var_os(CHILD_DATA) {
        let service = PluginService::new(AppPaths::new(data));
        assert!(matches!(service.uninstall(KIND), Err(InfraError::Busy(_))));
    }
    Ok(())
}

#[test]
fn usage_leases_block_mutation_across_processes_until_all_are_released(
) -> Result<(), Box<dyn Error>> {
    let temp = tempfile::tempdir()?;
    let paths = AppPaths::new(temp.path().join("data"));
    let archive = temp.path().join("ffmpeg.zip");
    let package = fixture(&archive, None)?;
    let service = PluginService::new(paths.clone());
    service.install(KIND, &package, &archive)?;
    let first = service.usage_lease(KIND)?;
    let second = service.usage_lease(KIND)?;
    let child = Command::new(env::current_exe()?)
        .args(["--exact", "child_cannot_remove_a_leased_ffmpeg"])
        .env(CHILD_DATA, paths.data_dir())
        .status()?;
    assert!(child.success());
    assert!(matches!(
        service.install(KIND, &package, &archive),
        Err(InfraError::Busy(_))
    ));
    drop(first);
    assert!(matches!(service.uninstall(KIND), Err(InfraError::Busy(_))));
    drop(second);
    service.uninstall(KIND)?;
    let restarted = PluginService::new(paths);
    restarted.recover()?;
    assert!(restarted.record(KIND)?.is_some_and(|record| record.removed));
    assert!(restarted.executable(KIND).is_err());
    Ok(())
}
