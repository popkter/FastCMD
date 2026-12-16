use std::{error::Error, ffi::OsString, fs, path::Path, process::Command, sync::Arc};

use fastcmd_domain::{AppConfigSchema, AppPaths, RuntimeSourceKind};
use fastcmd_infra::{
    android::{
        parse_adb_devices, parse_android_displays, scrcpy_service::prepare_embedded_window,
        AdbDeviceService, ScrcpyLaunchOptions,
    },
    runtime::runtime_environment::RuntimeEnvironment,
};
use fastcmd_platform::create_platform_integration;

#[test]
fn devices_keep_connection_state_and_optional_long_fields() {
    let devices = parse_adb_devices(
        "* daemon not running; starting now at tcp:5037\r\n\
         * daemon started successfully\r\n\
         List of devices attached\r\n\
         A13       device usb:1-2 product:panther model:Pixel_7 device:panther transport_id:17\r\n\
         192.0.2.2:5555 offline transport_id:3\r\n\
         B99       unauthorized usb:1-3 transport_id:4\r\n\
         ignored\r\n",
    );
    assert_eq!(devices.len(), 3);
    let device = &devices[0];
    assert_eq!(device.serial, "A13");
    assert_eq!(device.state, "device");
    assert_eq!(device.model.as_deref(), Some("Pixel_7"));
    assert_eq!(device.product.as_deref(), Some("panther"));
    assert_eq!(device.device.as_deref(), Some("panther"));
    assert_eq!(device.transport_id, Some(17));
    assert_eq!(devices[1].serial, "192.0.2.2:5555");
    assert_eq!(devices[1].state, "offline");
    assert_eq!(devices[1].model, None);
    assert_eq!(devices[2].state, "unauthorized");
}

#[test]
fn logical_displays_have_unique_ids_names_and_real_dimensions() {
    let displays = parse_android_displays(
        r#"
Display Devices: size=2
  DisplayDeviceInfo{"Built-in Screen": uniqueId="local:4619827551948147200", 1080 x 2400, modeId 1}
Logical Displays: size=2
  Display 9:
    mDisplayId=9
    mBaseDisplayInfo=DisplayInfo{"Passenger", displayId 9, displayGroupId 1, FLAG_SECURE, real 1920 x 720, app 1850 x 720}
  Display 0:
    mDisplayId=0
    mBaseDisplayInfo=DisplayInfo{displayId 0, displayGroupId 0, "Built-in Screen", uniqueId "local:4619827551948147200", app 1080 x 2100, real 1080 x 2400, mode 1}
    mOverrideDisplayInfo=DisplayInfo{"Built-in Screen", real 2400 x 1080, app 2250 x 1080}
"#,
    );
    assert_eq!(displays.len(), 2);
    assert_eq!(displays[0].id, 0);
    assert_eq!(displays[0].name.as_deref(), Some("Built-in Screen"));
    assert_eq!(displays[0].resolution, Some((2400, 1080)));
    assert_eq!(displays[1].id, 9);
    assert_eq!(displays[1].name.as_deref(), Some("Passenger"));
    assert_eq!(displays[1].resolution, Some((1920, 720)));
    assert!(parse_android_displays(
        "DisplayDeviceInfo{\"Panel\": uniqueId=\"local:125\", 640 x 480}"
    )
    .is_empty());
}

#[test]
fn scrcpy_display_list_keeps_unique_logical_ids_and_optional_details() {
    let displays = parse_android_displays(
        "[server] INFO: List of displays:\n  --display-id=10  (1920x720)\n  --display-id 2 (Cluster, 800x480)\n[server] INFO: --display-id=0\n  --display-id=10 (1920x720)",
    );
    assert_eq!(
        displays.iter().map(|d| d.id).collect::<Vec<_>>(),
        [0, 2, 10]
    );
    assert_eq!(displays[0].resolution, None);
    assert_eq!(displays[1].name.as_deref(), Some("Cluster"));
    assert_eq!(displays[1].resolution, Some((800, 480)));
    assert_eq!(displays[2].resolution, Some((1920, 720)));
}

#[test]
fn scrcpy_arguments_keep_native_paths_titles_and_audio_options_separate() {
    let options = ScrcpyLaunchOptions {
        serial: "192.0.2.2:5555".into(),
        display_id: 9,
        window_title: Some("Rear & left".into()),
        record_path: Some("recordings/Trip 1.mkv".into()),
        audio_source: Some("mic".into()),
        no_control: true,
        no_audio_playback: true,
    };
    let expected = [
        "--serial",
        "192.0.2.2:5555",
        "--display-id=9",
        "--window-title",
        "Rear & left",
        "--record",
        "recordings/Trip 1.mkv",
        "--audio-source",
        "mic",
        "--no-control",
        "--no-audio-playback",
    ];
    assert_eq!(options.arguments(), expected.map(OsString::from));
    let defaults = ScrcpyLaunchOptions {
        serial: "usb123".into(),
        ..Default::default()
    };
    assert_eq!(
        defaults.arguments(),
        ["--serial", "usb123", "--display-id=0"].map(OsString::from)
    );
}

#[test]
fn embedded_scrcpy_sdl2_preserves_initial_viewport() -> Result<(), Box<dyn Error>> {
    let directory = tempfile::tempdir()?;
    let executable = directory.path().join("scrcpy.exe");
    let mut cmd = Command::new(&executable);
    prepare_embedded_window(&mut cmd, &executable);
    assert!(cmd.get_envs().any(|(name, value)| {
        name == "SDL_WINDOW_NO_ACTIVATION_WHEN_SHOWN" && value == Some("1".as_ref())
    }));
    assert_eq!(
        cmd.get_args().collect::<Vec<_>>(),
        [
            "--no-audio",
            "--window-borderless",
            "--window-x=-32000",
            "--window-y=-32000"
        ]
    );
    Ok(())
}

#[test]
fn embedded_scrcpy_sdl3_disables_aspect_lock_and_starts_tiny() -> Result<(), Box<dyn Error>> {
    for library in ["SDL3.dll", "libSDL3.0.dylib"] {
        let directory = tempfile::tempdir()?;
        fs::write(directory.path().join(library), b"")?;
        let executable = directory.path().join("scrcpy.exe");
        let mut cmd = Command::new(&executable);
        prepare_embedded_window(&mut cmd, &executable);
        for hint in [
            "SDL_WINDOW_ACTIVATE_WHEN_SHOWN",
            "SDL_WINDOW_ACTIVATE_WHEN_RAISED",
        ] {
            assert!(cmd
                .get_envs()
                .any(|(name, value)| name == hint && value == Some("0".as_ref())));
        }
        assert_eq!(
            cmd.get_args().collect::<Vec<_>>(),
            [
                "--no-audio",
                "--window-borderless",
                "--window-x=-32000",
                "--window-y=-32000",
                "--no-window-aspect-ratio-lock",
                "--window-width=1",
                "--window-height=1"
            ]
        );
    }
    Ok(())
}

fn adb_fixture(dir: &Path) -> std::io::Result<std::path::PathBuf> {
    #[cfg(windows)]
    let (name, script) = (
        "fake-adb.cmd",
        r#"@echo off
if "%~1 %~2"=="devices -l" (
 echo List of devices attached
 echo usb123 device model:Fake_Phone transport_id:7
 exit /b 0
)
if "%~1 %~2 %~3 %~4 %~5"=="-s usb123 shell dumpsys display" (
 echo DisplayInfo{"Virtual LCD", displayId 5, real 640 x 480, mode 1}
 exit /b 0
)
echo device unavailable 1>&2
exit /b 1
"#,
    );
    #[cfg(unix)]
    let (name, script) = (
        "fake-adb",
        r#"#!/bin/sh
case "$*" in
    'devices -l') printf '%s\n' 'List of devices attached' 'usb123 device model:Fake_Phone transport_id:7' ;;
    '-s usb123 shell dumpsys display') echo 'DisplayInfo{"Virtual LCD", displayId 5, real 640 x 480, mode 1}' ;;
    *) echo 'device unavailable' >&2; exit 1 ;;
esac
"#,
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
async fn adb_service_uses_configured_executable_and_selected_serial() -> Result<(), Box<dyn Error>>
{
    let directory = tempfile::tempdir()?;
    let executable = adb_fixture(directory.path())?;
    let mut config = AppConfigSchema::default();
    config.android.runtime.provider = RuntimeSourceKind::Custom;
    config.android.runtime.custom_executable = Some(executable.to_string_lossy().into_owned());
    let runtime = RuntimeEnvironment::new(
        AppPaths::new(directory.path().join("workspace")),
        create_platform_integration().process_terminator(),
    );
    let service = AdbDeviceService::new(Arc::new(runtime));
    assert_eq!(
        service.list_devices(&config).await?[0].model.as_deref(),
        Some("Fake_Phone")
    );
    assert_eq!(
        service.list_displays(&config, "usb123").await?[0].resolution,
        Some((640, 480))
    );
    let result = service.list_displays(&config, "other").await;
    assert!(matches!(result, Err(error) if error.to_string().contains("device unavailable")));
    Ok(())
}
