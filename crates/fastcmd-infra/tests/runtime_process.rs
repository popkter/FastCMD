use fastcmd_domain::{AppConfigSchema, AppPaths, RuntimeSourceKind};
use fastcmd_infra::{
    runtime::{
        background_process::{BackgroundProcess, OutputStream},
        runtime_environment::{Executable, RuntimeEnvironment},
    },
    InfraError,
};
use fastcmd_platform::{create_platform_integration, PlatformError, ProcessTerminator};
use std::{
    env, fs, io,
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicU32, Ordering},
        Arc, Mutex,
    },
    time::Duration,
};
use tempfile::tempdir;
use tokio::process::Command;

const FIXTURE_MODE: &str = "POPTOOLS_TEST_PROCESS_MODE";
const FIXTURE_DIR: &str = "POPTOOLS_TEST_PROCESS_DIR";

fn fixture_command() -> io::Result<std::process::Command> {
    let mut command = std::process::Command::new(env::current_exe()?);
    command.args(["--exact", "spawned_test_process", "--nocapture"]);
    Ok(command)
}

// Reuse the integration test executable as a portable child and grandchild.
#[test]
fn spawned_test_process() -> io::Result<()> {
    let Some(mode) = env::var_os(FIXTURE_MODE) else {
        return Ok(());
    };
    if mode == "streams" {
        println!("fixture stdout");
        eprintln!("fixture stderr");
    } else if let Some(directory) = env::var_os(FIXTURE_DIR) {
        let directory = PathBuf::from(directory);
        if mode == "parent" {
            fs::write(directory.join("root"), std::process::id().to_string())?;
            // The grandchild inherits our output pipes after this process exits.
            let mut grandchild = fixture_command()?.env(FIXTURE_MODE, "grandchild").spawn()?;
            let _waiter = std::thread::spawn(move || grandchild.wait());
        } else if mode == "grandchild" {
            fs::write(directory.join("running"), [])?;
            for _ in 0..500 {
                if directory.join("release").exists() {
                    fs::write(directory.join("released"), [])?;
                    return Ok(());
                }
                std::thread::sleep(Duration::from_millis(10));
            }
        }
    }
    Ok(())
}

#[tokio::test]
async fn streams_each_output_pipe_and_returns_the_exit_status(
) -> Result<(), Box<dyn std::error::Error>> {
    let runner = BackgroundProcess::new(create_platform_integration().process_terminator());
    let mut command = Command::from(fixture_command()?);
    command.env(FIXTURE_MODE, "streams");
    let stdout = Mutex::new(Vec::new());
    let stderr = Mutex::new(Vec::new());
    let status = runner
        .run(&mut command, Duration::from_secs(10), |stream, bytes| {
            let destination = if stream == OutputStream::Stdout {
                &stdout
            } else {
                &stderr
            };
            destination
                .lock()
                .unwrap_or_else(|err| err.into_inner())
                .extend_from_slice(bytes);
        })
        .await?;
    assert!(status.success());
    assert!(String::from_utf8(stdout.into_inner().unwrap_or_default())?.contains("fixture stdout"));
    assert!(String::from_utf8(stderr.into_inner().unwrap_or_default())?.contains("fixture stderr"));
    Ok(())
}

struct ReleaseGrandchild {
    pid: AtomicU32,
    dir: PathBuf,
}

impl ProcessTerminator for ReleaseGrandchild {
    fn terminate_tree(&self, pid: u32) -> Result<(), PlatformError> {
        self.pid.store(pid, Ordering::Relaxed);
        fs::write(self.dir.join("release"), [])?;
        for _ in 0..200 {
            if self.dir.join("released").exists() {
                return Ok(());
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        Err(PlatformError::Operation(
            "grandchild did not acknowledge release".into(),
        ))
    }
}

#[tokio::test]
async fn timeout_keeps_root_pid_for_descendants_that_inherit_pipes(
) -> Result<(), Box<dyn std::error::Error>> {
    let directory = tempdir()?;
    let recorder = Arc::new(ReleaseGrandchild {
        pid: AtomicU32::new(0),
        dir: directory.path().to_owned(),
    });
    let runner = BackgroundProcess::new(recorder.clone());
    let mut command = Command::from(fixture_command()?);
    command
        .env(FIXTURE_MODE, "parent")
        .env(FIXTURE_DIR, directory.path());
    let result = runner
        .run(&mut command, Duration::from_secs(2), |_, _| {})
        .await;
    assert!(matches!(result, Err(InfraError::Timeout)));
    assert!(directory.path().join("running").exists());
    let root: u32 = fs::read_to_string(directory.path().join("root"))?.parse()?;
    assert_eq!(recorder.pid.load(Ordering::Relaxed), root);
    Ok(())
}

fn adb_probe_fixture(dir: &Path, banner: &str) -> io::Result<PathBuf> {
    #[cfg(windows)]
    let (name, script) = (
        "probe.cmd",
        format!("@echo off\r\nif not \"%~1\"==\"version\" exit /b 7\r\necho {banner}\r\n"),
    );
    #[cfg(not(windows))]
    let (name, script) = (
        "probe",
        format!("#!/bin/sh\n[ \"$1\" = version ] || exit 7\nprintf '%s\\n' '{banner}'\n"),
    );
    let path = dir.join(name);
    fs::write(&path, script)?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(&path, fs::Permissions::from_mode(0o755))?;
    }
    Ok(path)
}

#[tokio::test]
async fn custom_runtime_requires_an_external_absolute_path_and_a_matching_version_banner(
) -> Result<(), Box<dyn std::error::Error>> {
    let directory = tempdir()?;
    let paths = AppPaths::new(directory.path().join("workspace"));
    fastcmd_infra::storage::workspace_paths::ensure_app_paths(&paths)?;
    let runtime = RuntimeEnvironment::new(
        paths.clone(),
        create_platform_integration().process_terminator(),
    );
    let mut config = AppConfigSchema::default();
    config.android.runtime.provider = RuntimeSourceKind::Custom;
    config.android.runtime.custom_executable = Some("adb".into());
    assert!(runtime.resolve(Executable::Adb, &config).is_err());
    let managed = adb_probe_fixture(&paths.plugins_dir(), "Android Debug Bridge version 1.0.41")?;
    config.android.runtime.custom_executable = Some(managed.to_string_lossy().into_owned());
    assert!(runtime.resolve(Executable::Adb, &config).is_err());
    let custom = adb_probe_fixture(directory.path(), "Android Debug Bridge version 1.0.41")?;
    config.android.runtime.custom_executable = Some(custom.to_string_lossy().into_owned());
    assert_eq!(runtime.probe(Executable::Adb, &config).await?, "1.0.41");
    adb_probe_fixture(directory.path(), "unrelated app 1.0.41")?;
    assert!(matches!(
        runtime.probe(Executable::Adb, &config).await,
        Err(InfraError::Invalid(_))
    ));
    Ok(())
}
