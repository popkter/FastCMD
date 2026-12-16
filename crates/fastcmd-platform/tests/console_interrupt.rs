#![cfg(windows)]

use fastcmd_platform::{create_platform_integration, prepare_interruptible_command};
use std::{
    env,
    io::{BufRead, BufReader},
    os::windows::process::CommandExt,
    process::{Command, Stdio},
    sync::atomic::{AtomicBool, Ordering},
    time::Duration,
};
use windows_sys::Win32::System::{
    Console::{GetConsoleProcessList, SetConsoleCtrlHandler, CTRL_BREAK_EVENT},
    Threading::{CREATE_NO_WINDOW, DETACHED_PROCESS},
};

const ROLE: &str = "FASTCMD_TEST_CONSOLE_ROLE";

fn fixture(role: &str) -> std::io::Result<Command> {
    let mut command = Command::new(env::current_exe()?);
    command
        .args(["--exact", "interrupt_windowless_child", "--nocapture"])
        .env(ROLE, role);
    Ok(command)
}

#[test]
fn interrupt_windowless_child() -> Result<(), Box<dyn std::error::Error>> {
    match env::var(ROLE).as_deref() {
        Ok("recorder") => {
            static INTERRUPTED: AtomicBool = AtomicBool::new(false);
            unsafe extern "system" fn handle(event: u32) -> i32 {
                if event != CTRL_BREAK_EVENT {
                    return 0;
                }
                INTERRUPTED.store(true, Ordering::Release);
                1
            }
            // SAFETY: the callback and its flag live for the entire child process.
            assert_ne!(unsafe { SetConsoleCtrlHandler(Some(handle), 1) }, 0);
            println!("recorder ready");
            for _ in 0..500 {
                if INTERRUPTED.load(Ordering::Acquire) {
                    return Ok(());
                }
                std::thread::sleep(Duration::from_millis(10));
            }
            return Err("missing Ctrl+Break".into());
        }
        Ok("host") => {
            let attached = || {
                let mut pid = 0;
                // SAFETY: the buffer holds a single PID.
                unsafe { GetConsoleProcessList(&mut pid, 1) != 0 }
            };
            let before = attached();
            let mut recorder = fixture("recorder")?;
            prepare_interruptible_command(&mut recorder);
            let mut child = recorder.stdout(Stdio::piped()).spawn()?;
            let stdout = child.stdout.take().ok_or("missing recorder pipe")?;
            let mut lines = BufReader::new(stdout).lines();
            assert!(lines.any(|line| line.as_deref().is_ok_and(|s| s.contains("recorder ready"))));
            create_platform_integration().request_interrupt(child.id())?;
            assert!(child.wait()?.success());
            assert_eq!(attached(), before);
        }
        _ => {
            // Isolate both Qt's console-less host and a console-attached host
            // from the test runner, including its own Ctrl+C handler.
            for flags in [DETACHED_PROCESS, CREATE_NO_WINDOW] {
                let host = fixture("host")?.creation_flags(flags).output()?;
                assert!(host.status.success(), "{host:?}");
            }
        }
    }
    Ok(())
}
