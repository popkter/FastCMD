use fastcmd_app::{AppError, AppEvent, AppResult, ApplicationContainer};
use fastcmd_domain::{
    AppPaths, CapacityDecision, ConfigRepository, LauncherStyle, PluginKind, ResourceGuard,
    ResourceKind, RuntimeSourceKind, TerminalTabSpec, ToolDefinition,
};
use fastcmd_infra::runtime::runtime_environment::strip_verbatim_prefix;
use fastcmd_platform::{
    DesktopBackdrop, DesktopBackdropAdapter, ForegroundMonitor, ForegroundWindowInfo,
    PlatformError, ProcessTerminator, Size, WindowChromeAdapter, WorkArea,
};
use serde_json::json;
use std::{
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc,
    },
    time::Duration,
};
use tempfile::tempdir;

type Callback = Box<dyn Fn(ForegroundWindowInfo) + Send + Sync>;
#[derive(Default)]
struct Desktop {
    changed: parking_lot::Mutex<Option<Callback>>,
    unsubscribed: Arc<AtomicBool>,
    close_signal: Option<PathBuf>,
}
struct Subscription(Arc<AtomicBool>);
impl Drop for Subscription {
    fn drop(&mut self) {
        self.0.store(true, Ordering::Release);
    }
}
impl ForegroundMonitor for Desktop {
    fn current_foreground(&self) -> Option<ForegroundWindowInfo> {
        None
    }
    fn subscribe(&self, f: Callback) -> Result<Box<dyn Send + Sync>, PlatformError> {
        *self.changed.lock() = Some(f);
        Ok(Box::new(Subscription(self.unsubscribed.clone())))
    }
}
impl WindowChromeAdapter for Desktop {
    fn set_dark_titlebar(&self, _: u64, _: bool) -> Result<(), PlatformError> {
        Ok(())
    }
}
impl DesktopBackdropAdapter for Desktop {
    fn set_backdrop(&self, _: u64, _: DesktopBackdrop) -> Result<(), PlatformError> {
        Ok(())
    }
}
impl ProcessTerminator for Desktop {
    fn request_interrupt(&self, pid: u32) -> Result<(), PlatformError> {
        if let Some(signal) = &self.close_signal {
            std::fs::write(signal, [])?;
            return Ok(());
        }
        fastcmd_platform::create_platform_integration().request_interrupt(pid)
    }
    fn terminate_tree(&self, pid: u32) -> Result<(), PlatformError> {
        fastcmd_platform::create_platform_integration().terminate_tree(pid)
    }
}
fn build(dir: &Path, desktop: Arc<Desktop>) -> AppResult<ApplicationContainer> {
    ApplicationContainer::with_platform(
        AppPaths::new(dir),
        &Path::new(env!("CARGO_MANIFEST_DIR")).join("../../resources"),
        desktop,
    )
}
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn composition_restores_playlists_and_groups_and_shutdown_releases_resources(
) -> Result<(), Box<dyn std::error::Error>> {
    let temp = tempdir()?;
    let desktop = Arc::new(Desktop::default());
    let app = build(temp.path(), desktop.clone())?;
    let mut ids = app
        .preset_registry
        .all()
        .into_iter()
        .map(|p| p.tool_id)
        .collect::<Vec<_>>();
    ids.sort();
    assert_eq!(
        ids,
        [
            "preset.android.recording",
            "preset.android.scrcpy",
            "preset.colors",
            "preset.video_preview"
        ]
    );
    for d in app.preset_registry.all() {
        assert!(app
            .tool_registry
            .get(&d.tool_id)
            .is_some_and(|t| t.executor.command == d.command));
    }
    app.launcher.set_visible(true)?;
    // Both styles use the shared edge-drawer geometry; only Card can expand.
    let mut positions = vec![];
    for style in [LauncherStyle::Card, LauncherStyle::Panel] {
        app.launcher.set_strategy(style)?;
        assert_eq!(app.launcher.state().style, style);
        app.launcher.set_expanded(true)?;
        assert_eq!(app.launcher.state().expanded, style == LauncherStyle::Card);
        positions.push(
            app.launcher
                .geometry(
                    WorkArea::new(0, 0, 1280, 720),
                    Size::new(40, 80),
                    Size::new(320, 480),
                    0.5,
                )
                .0,
        );
    }
    assert_eq!(positions.len(), 2);
    assert_eq!(positions[0], positions[1]);
    app.launcher.set_strategy(LauncherStyle::Card)?;
    app.launcher.set_expanded(true)?;
    assert!(app.launcher.state().expanded);
    if let Some(change) = desktop.changed.lock().as_ref() {
        change(ForegroundWindowInfo {
            pid: 1,
            handle: 10,
            title: "external".into(),
        });
    }
    assert!(!app.launcher.state().expanded);
    app.launcher.open_card("window-1")?;
    assert!(app.launcher.state().open_cards.contains("window-1"));
    app.launcher.close_card("window-1")?;
    assert!(!app.launcher.state().open_cards.contains("window-1"));
    let g = app.terminal.create_group("Group".into(), "blue".into())?;
    let g2 = app.terminal.create_group("Two".into(), "teal".into())?;
    app.terminal
        .update_group(&g2, "Other".into(), "red".into(), true)?;
    app.terminal.reorder_group(&g2, 0)?;
    let tab = app.terminal.create_tab(&g, TerminalTabSpec::default())?;
    app.terminal.rename_tab(&tab, "Shell".into())?;
    app.terminal.move_tab(&tab, &g2, 0)?;
    app.terminal.close_group(&g)?;
    #[cfg(windows)]
    let shell = PathBuf::from(std::env::var_os("SystemRoot").ok_or("missing Windows directory")?)
        .join("System32/cmd.exe");
    #[cfg(not(windows))]
    let shell = PathBuf::from("/bin/sh");
    app.config_repo.update(|c| {
        c.powershell.provider = RuntimeSourceKind::Custom;
        c.powershell.custom_executable = Some(shell.to_string_lossy().into_owned());
    })?;
    let mut events = app.events.subscribe();
    app.terminal.restart_tab(&tab)?;
    assert!(app
        .terminal
        .occupation_reason(&ResourceKind::Plugin(PluginKind::Powershell))
        .is_some());
    assert!(matches!(
        app.plugin_service.uninstall(PluginKind::Powershell),
        Err(AppError::Busy(_))
    ));
    app.terminal.resize(&tab, 90, 28)?;
    app.terminal
        .write(&tab, b"echo integration-terminal-ok\r")?;
    tokio::time::timeout(Duration::from_secs(15), async {
        let mut text = String::new();
        loop {
            if let AppEvent::TerminalData {
                tab_id,
                data_base64_or_utf8,
                ..
            } = events.recv().await?
            {
                assert_eq!(tab_id, tab);
                text.push_str(&data_base64_or_utf8);
                if text.contains("integration-terminal-ok") {
                    break;
                }
            }
        }
        Ok::<(), tokio::sync::broadcast::error::RecvError>(())
    })
    .await??;
    let extra = app.terminal.create_tab(&g2, Default::default())?;
    app.terminal.close_tab(&extra)?;
    let a = temp.path().join("a.mp4");
    let b = temp.path().join("b.mkv");
    std::fs::write(&a, [])?;
    std::fs::write(&b, [])?;
    app.video_preview.add(&[a.clone(), b.clone(), a.clone()])?;
    app.video_preview.select(1)?;
    app.video_preview.seek(12.5)?;
    app.video_preview.reorder(1, 0)?;
    app.video_preview.remove(1)?;
    assert_eq!(app.video_preview.playlist().playlist.len(), 1);
    app.video_preview.set_rate(2.0)?;
    app.video_preview.set_volume(0.25)?;
    app.video_preview.set_resolution(Some(480))?;
    tokio::time::timeout(Duration::from_secs(15), app.lifecycle.shutdown_all()).await?;
    app.lifecycle.shutdown_all().await;
    assert!(desktop.unsubscribed.load(Ordering::Acquire));
    assert!(app
        .terminal
        .occupation_reason(&ResourceKind::Plugin(PluginKind::Powershell))
        .is_none());
    assert!(app.terminal.restart_tab(&tab).is_err());
    assert!(app.video_preview.seek(0.0).is_err());
    drop(app);
    let app = build(temp.path(), Arc::default())?;
    assert_eq!(app.launcher.state().style, LauncherStyle::Card);
    assert_eq!(
        app.video_preview.playlist().selected,
        Some(strip_verbatim_prefix(b.canonicalize()?))
    );
    assert_eq!(app.video_preview.playback().position, 12.5);
    let groups = app.terminal.groups();
    assert_eq!(groups.len(), 1);
    assert!(groups[0].collapsed);
    assert_eq!(groups[0].tabs[0].spec.title, "Shell");
    assert_eq!(app.config_repo.load()?.terminal.open_groups[0].color, "red");
    app.lifecycle.shutdown_all().await;
    Ok(())
}

#[test]
fn slow_script() {
    if std::env::var_os("POPTOOLS_TEST_SLOW_SCRIPT").is_none() {
        return;
    }
    println!("worker ready");
    std::thread::sleep(Duration::from_secs(60));
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn running_process_replacement_and_cancellation_wait_for_exit(
) -> Result<(), Box<dyn std::error::Error>> {
    let dir = tempdir()?;
    let app = build(dir.path(), Arc::default())?;
    app.config_repo
        .update(|c| c.execution.custom_script_concurrency = 1)?;
    let binary = std::env::current_exe()?;
    let first = ToolDefinition::from_json_value(
        json!({"id":"custom.one","section":"custom","title":"First","executor":{"kind":"process","command":binary,"args":["--exact","slow_script","--nocapture"],"env":{"POPTOOLS_TEST_SLOW_SCRIPT":"1"}}}),
    )?;
    let mut second = first.clone();
    second.id = "custom.two".into();
    let stored = app.scripts.create(first)?;
    let first_id = stored.id.clone();
    let mut events = app.events.subscribe();
    assert_eq!(
        app.execution
            .start_tool(&first_id, Default::default())
            .await?,
        CapacityDecision::Start
    );
    tokio::time::timeout(Duration::from_secs(10), async {
        loop {
            if let AppEvent::ConsoleDelta(d) = events.recv().await? {
                if d.tool_id == first_id
                    && d.appended.iter().any(|l| l.text.contains("worker ready"))
                {
                    break;
                }
            }
        }
        Ok::<(), tokio::sync::broadcast::error::RecvError>(())
    })
    .await??;
    assert!(
        matches!(app.execution.start(second.clone(),Default::default()).await?,CapacityDecision::Replace{victim_id} if victim_id==first_id)
    );
    assert!(app.execution.cancel_replacement().await);
    for kind in [
        PluginKind::Android,
        PluginKind::Powershell,
        PluginKind::Python,
    ] {
        assert!(matches!(
            app.occupation.try_begin_mutation(kind),
            Err(AppError::Busy(_))
        ));
    }
    let mut invalid = second.clone();
    invalid.executor.command = String::new();
    app.execution.start(invalid, Default::default()).await?;
    assert!(app.execution.confirm_replacement().await.is_err());
    let mut target = app.scripts.create(second.clone())?;
    assert_eq!(
        app.execution
            .start_tool_with_revision(&target.id, Default::default(), Some(target.revision))
            .await?,
        CapacityDecision::Replace {
            victim_id: first_id.clone()
        }
    );
    target.executor.args = vec!["--help".into()];
    let updated = app.scripts.update(target)?;
    assert!(matches!(
        app.execution.confirm_replacement().await,
        Err(AppError::Conflict(_))
    ));
    assert_eq!(
        app.execution.running().as_slice(),
        std::slice::from_ref(&first_id)
    );
    assert_eq!(
        app.execution
            .start_tool(&updated.id, Default::default())
            .await?,
        CapacityDecision::Replace {
            victim_id: first_id.clone()
        }
    );
    app.scripts.delete(&updated.id)?;
    assert!(matches!(
        app.execution.confirm_replacement().await,
        Err(AppError::NotFound(id)) if id == updated.id
    ));
    assert!(!app.execution.cancel_replacement().await);
    assert_eq!(
        app.execution.running().as_slice(),
        std::slice::from_ref(&first_id)
    );
    assert_eq!(
        app.config_repo
            .load()?
            .custom_tools
            .usage_count
            .get(&first_id),
        Some(&1)
    );
    app.execution.start(second, Default::default()).await?;
    assert_eq!(
        app.execution.confirm_replacement().await?,
        CapacityDecision::Start
    );
    assert_eq!(app.execution.running(), ["custom.two"]);
    assert_eq!(
        app.execution
            .start_tool(&first_id, Default::default())
            .await?,
        CapacityDecision::Replace {
            victim_id: "custom.two".into()
        }
    );
    assert_eq!(
        app.execution.confirm_replacement().await?,
        CapacityDecision::Start
    );
    assert_eq!(app.execution.running(), [first_id]);
    app.lifecycle.shutdown_all().await;
    assert!(app.execution.running().is_empty());
    Ok(())
}

#[cfg(windows)]
async fn wait_for_embedded_projection(
    app: &ApplicationContainer,
    title: &str,
    serial: &str,
    display_id: i32,
) -> Result<(), tokio::time::error::Elapsed> {
    let display = format!("--display-id={display_id}");
    let arguments = [
        "--serial",
        serial,
        &display,
        "--window-title",
        title,
        "--window-borderless",
        "--no-audio",
        "--window-x=-32000",
        "--window-y=-32000",
    ];
    tokio::time::timeout(Duration::from_secs(5), async {
        loop {
            if app
                .console
                .snapshot("preset.android.scrcpy")
                .iter()
                .any(|line| {
                    arguments.iter().all(|arg| line.text.contains(arg))
                        && !line.text.contains("--no-window-aspect-ratio-lock")
                        && !line.text.contains("--window-width=1")
                        && !line.text.contains("--window-height=1")
                })
            {
                break;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
    })
    .await
}

#[cfg(windows)]
#[tokio::test]
async fn embedded_projection_switches_display_and_ignores_a_stale_windows_session(
) -> Result<(), Box<dyn std::error::Error>> {
    let root = tempdir()?;
    let app = build(&root.path().join("data"), Arc::new(Desktop::default()))?;
    let adb = root.path().join("adb.cmd");
    let scrcpy = root.path().join("scrcpy.cmd");
    std::fs::write(&adb, "@echo off\r\n")?;
    std::fs::write(
        &scrcpy,
        "@echo off\r\nif \"%~1\"==\"--version\" exit /b 0\r\necho %*\r\nping -n 8 127.0.0.1 >nul\r\n",
    )?;
    std::fs::write(root.path().join("scrcpy-server"), [])?;
    app.config_repo.update(|c| {
        c.android.runtime.provider = RuntimeSourceKind::Custom;
        c.android.runtime.custom_executable = Some(adb.to_string_lossy().into_owned());
        c.android.custom_scrcpy = Some(scrcpy.to_string_lossy().into_owned());
        c.android.selected_device = "usb123".into();
    })?;

    let id = "preset.android.scrcpy";
    assert!(app.execution.scrcpy_window_session().is_none());
    app.execution.start_tool(id, Default::default()).await?;
    let first = app
        .execution
        .scrcpy_window_session()
        .ok_or("missing session")?;
    assert_ne!(first.pid, 0);
    wait_for_embedded_projection(&app, &first.title, "usb123", 0).await?;
    app.execution
        .project_scrcpy_display("usb123".into(), 0)
        .await?;
    assert!(app
        .execution
        .project_scrcpy_display("usb123".into(), -1)
        .await
        .is_err());
    assert!(app
        .execution
        .project_scrcpy_display("".into(), 0)
        .await
        .is_err());
    assert_eq!(app.execution.scrcpy_window_session().as_ref(), Some(&first));
    app.execution
        .project_scrcpy_display("usb123".into(), 7)
        .await?;
    let next = app
        .execution
        .scrcpy_window_session()
        .ok_or("missing replacement")?;
    assert_ne!(first.title, next.title);
    wait_for_embedded_projection(&app, &next.title, "usb123", 7).await?;
    assert!(
        !app.execution
            .stop_scrcpy_window_session(next.pid, &first.title)
            .await
    );
    assert_eq!(app.execution.scrcpy_window_session().as_ref(), Some(&next));
    app.execution
        .project_scrcpy_display("usb456".into(), 7)
        .await?;
    let other = app
        .execution
        .scrcpy_window_session()
        .ok_or("missing device switch")?;
    assert_ne!(other.title, next.title);
    wait_for_embedded_projection(&app, &other.title, "usb456", 7).await?;
    assert!(
        app.execution
            .stop_scrcpy_window_session(other.pid, &other.title)
            .await
    );
    assert!(app.execution.scrcpy_window_session().is_none());
    app.execution
        .project_scrcpy_display("usb123".into(), i32::MAX)
        .await?;
    let last = app
        .execution
        .scrcpy_window_session()
        .ok_or("missing idle launch")?;
    wait_for_embedded_projection(&app, &last.title, "usb123", i32::MAX).await?;
    app.lifecycle.shutdown_all().await;
    assert!(app.execution.scrcpy_window_session().is_none());
    Ok(())
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn recording_holds_android_until_muxer_finishes_then_exports_both_files(
) -> Result<(), Box<dyn std::error::Error>> {
    let root = tempdir()?;
    let dir = root.path();
    let signal = dir.join("finish");
    let desktop = Arc::new(Desktop {
        close_signal: Some(signal),
        ..Default::default()
    });
    let app = build(&dir.join("data"), desktop)?;
    #[cfg(windows)]
    let (adb, scrcpy, log_script, video_script) = (
        dir.join("adb.cmd"),
        dir.join("scrcpy.cmd"),
        "@echo off\r\necho device log\r\nping -n 20 127.0.0.1 >nul\r\n",
        r#"@echo off
if not "%~4"=="--record" exit /b 1
echo %*>"%~dp0video-args.txt"
if exist "%~dp0finish" exit /b 1
echo header>"%~5"
for /l %%i in (1,1,20) do (
 if exist "%~dp0finish" goto done
 ping -n 2 127.0.0.1 >nul
)
exit /b 1
:done
echo finalized>"%~5"
"#,
    );
    #[cfg(unix)]
    let (adb, scrcpy, log_script, video_script) = (
        dir.join("adb"),
        dir.join("scrcpy"),
        "#!/bin/sh\necho 'device log'\nexec sleep 8\n",
        r#"#!/bin/sh
[ "$4" = '--record' ] || exit 1
dir=$(dirname "$0")
echo "$*" > "$dir/video-args.txt"
[ ! -f "$dir/finish" ] || exit 1
echo header > "$5"
for n in 1 2 3 4 5 6 7 8 9 10; do
 if [ -f "$dir/finish" ]; then echo finalized > "$5"; exit 0; fi
 sleep 1
done
exit 1
"#,
    );
    for (p, script) in [(&adb, log_script), (&scrcpy, video_script)] {
        std::fs::write(p, script)?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(p, std::fs::Permissions::from_mode(0o755))?;
        }
    }
    std::fs::write(dir.join("scrcpy-server"), [])?;
    app.config_repo.update(|c| {
        c.android.runtime.provider = RuntimeSourceKind::Custom;
        c.android.runtime.custom_executable = Some(adb.to_string_lossy().into_owned());
        c.android.custom_scrcpy = Some(scrcpy.to_string_lossy().into_owned());
    })?;
    let mut events = app.events.subscribe();
    let mutation = app.occupation.try_begin_mutation(PluginKind::Android)?;
    assert!(matches!(
        app.recording.start("usb123"),
        Err(AppError::Busy(_))
    ));
    drop(mutation);
    app.recording.start("usb123")?;
    assert!(matches!(
        app.plugin_service.uninstall(PluginKind::Android),
        Err(AppError::Busy(_))
    ));
    // The OS can schedule scrcpy before logcat's first write. Stop only after
    // the capture contains the line whose export this test checks.
    let log = app
        .recording
        .capture_directory()
        .ok_or("capture did not start")?
        .join("logcat.txt");
    tokio::time::timeout(Duration::from_secs(10), async {
        while tokio::fs::metadata(&log).await?.len() == 0 {
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        Ok::<(), std::io::Error>(())
    })
    .await??;
    let staging = tokio::time::timeout(Duration::from_secs(15), app.recording.stop()).await??;
    let args = std::fs::read_to_string(dir.join("video-args.txt"))?;
    for flag in [
        "--no-window",
        "--no-audio-playback",
        "--no-control",
        "--audio-codec=aac",
    ] {
        assert!(args.contains(flag), "missing {flag} in {args}");
    }
    assert!(!args.contains("--window-"), "{args}");
    assert!(app
        .occupation
        .occupation_reason(&ResourceKind::Plugin(PluginKind::Android))
        .is_none());
    let exported = app.recording.export(dir)?;
    assert!(!staging.exists());
    assert_eq!(
        std::fs::read_to_string(exported.join("recording.mp4"))?.trim(),
        "finalized"
    );
    assert_eq!(
        std::fs::read_to_string(exported.join("logcat.txt"))?.trim(),
        "device log"
    );
    let mut stages = vec![];
    while let Ok(AppEvent::RecordingStateChanged {
        recording,
        exporting,
        ..
    }) = events.try_recv()
    {
        stages.push((recording, exporting));
    }
    assert_eq!(
        stages,
        [(true, false), (false, false), (false, true), (false, false)]
    );
    app.lifecycle.shutdown_all().await;
    Ok(())
}

#[tokio::test]
#[ignore = "requires FFmpeg with libx264 and ffprobe on PATH"]
async fn video_service_decodes_scrubs_builds_proxy_and_releases_cache(
) -> Result<(), Box<dyn std::error::Error>> {
    let root = tempdir()?;
    let app = build(root.path(), Arc::default())?;
    let input = root.path().join("source.mp4");
    let generated = tokio::process::Command::new("ffmpeg")
        .args([
            "-nostdin",
            "-v",
            "error",
            "-f",
            "lavfi",
            "-i",
            "color=blue:s=64x48:r=4:d=1",
            "-c:v",
            "libx264",
        ])
        .arg(&input)
        .status()
        .await?;
    assert!(generated.success());
    let video = &app.video_preview;
    video.add(&[input])?;
    assert_eq!(video.probe().await?.fps, 4.0);
    video.step(1)?;
    assert_eq!(video.playback().position, 0.25);
    let proxy = video.build_proxy(24).await?;
    assert!(proxy.is_file());
    let key = video.scrub(0.25).await?;
    let frame = video.frame(&key).ok_or("missing scrub frame")?;
    assert_eq!((frame.width, frame.height), (32, 24));
    let strip = video.filmstrip(&[0.25, 0.5], 12).await?;
    assert_eq!(strip.len(), 2);
    app.lifecycle.shutdown_all().await;
    assert!(!proxy.exists());
    assert!(video.frame(&key).is_none());
    Ok(())
}

#[tokio::test]
async fn native_composition_root_starts_and_shuts_down() -> AppResult<()> {
    let root = tempdir()?;
    let app = ApplicationContainer::new(
        AppPaths::new(root.path()),
        &Path::new(env!("CARGO_MANIFEST_DIR")).join("../../resources"),
    )?;
    assert_eq!(app.preset_registry.all().len(), 4);
    app.lifecycle.shutdown_all().await;
    Ok(())
}
