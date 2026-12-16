use crate::traits::validate_process;
use crate::{
    DesktopBackdrop, DesktopBackdropAdapter, ForegroundMonitor, ForegroundWindowInfo,
    PlatformError, ProcessTerminator, WindowChromeAdapter,
};
use std::io;
use std::os::windows::io::{AsRawHandle, FromRawHandle, OwnedHandle};
use std::os::windows::process::CommandExt;
use std::process::Command;
use std::ptr::{null, null_mut};
use std::sync::{mpsc, Arc};
use std::thread::{self, JoinHandle};
use windows_sys::Win32::Foundation::{
    ERROR_NO_MORE_FILES, HWND, INVALID_HANDLE_VALUE, WAIT_OBJECT_0,
};
use windows_sys::Win32::Graphics::Dwm::{
    DwmSetWindowAttribute, DWMSBT_AUTO, DWMSBT_MAINWINDOW, DWMSBT_NONE, DWMSBT_TABBEDWINDOW,
    DWMSBT_TRANSIENTWINDOW, DWMWA_SYSTEMBACKDROP_TYPE, DWMWA_USE_IMMERSIVE_DARK_MODE,
};
use windows_sys::Win32::System::Console::{
    AttachConsole, FreeConsole, GenerateConsoleCtrlEvent, GetConsoleProcessList, CTRL_BREAK_EVENT,
};
use windows_sys::Win32::System::Diagnostics::ToolHelp::{
    CreateToolhelp32Snapshot, Process32FirstW, Process32NextW, PROCESSENTRY32W, TH32CS_SNAPPROCESS,
};
use windows_sys::Win32::System::Threading::{
    CreateEventW, GetCurrentThreadId, SetEvent, CREATE_NEW_PROCESS_GROUP, CREATE_NO_WINDOW,
    INFINITE,
};
use windows_sys::Win32::UI::Accessibility::{SetWinEventHook, UnhookWinEvent, HWINEVENTHOOK};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    DispatchMessageW, GetForegroundWindow, GetWindowThreadProcessId, InternalGetWindowText,
    MsgWaitForMultipleObjectsEx, PeekMessageW, PostThreadMessageW, EVENT_SYSTEM_FOREGROUND, MSG,
    MWMO_INPUTAVAILABLE, PM_NOREMOVE, PM_REMOVE, QS_ALLINPUT, WINEVENT_OUTOFCONTEXT, WM_APP,
    WM_QUIT,
};

pub(crate) struct WindowsDesktop;

fn has_console() -> bool {
    let mut pid = 0;
    // SAFETY: the buffer holds one PID. A larger required size also means attached.
    unsafe { GetConsoleProcessList(&mut pid, 1) != 0 }
}

/// Start a dedicated group for targeted Ctrl+Break. Console hosts can share
/// their existing console. The Qt GUI needs a private, windowless one.
pub fn prepare_interruptible_command(command: &mut Command) {
    let console = if has_console() { 0 } else { CREATE_NO_WINDOW };
    command.creation_flags(CREATE_NEW_PROCESS_GROUP | console);
}

impl ProcessTerminator for WindowsDesktop {
    fn request_close(&self, pid: u32) -> Result<(), PlatformError> {
        use windows_sys::Win32::UI::WindowsAndMessaging::{EnumWindows, PostMessageW, WM_CLOSE};
        validate_process(pid)?;
        unsafe extern "system" fn close_window(hwnd: HWND, target: isize) -> i32 {
            let mut owner = 0;
            // SAFETY: EnumWindows supplies a window handle and owner is writable.
            unsafe {
                GetWindowThreadProcessId(hwnd, &mut owner);
                if owner == target as u32 {
                    PostMessageW(hwnd, WM_CLOSE, 0, 0);
                }
            }
            1
        }
        // SAFETY: the callback uses only the integer PID passed as context.
        if unsafe { EnumWindows(Some(close_window), pid as isize) } == 0 {
            return Err(io::Error::last_os_error().into());
        }
        Ok(())
    }
    fn request_interrupt(&self, pid: u32) -> Result<(), PlatformError> {
        validate_process(pid)?;
        // Ctrl+Break requires a shared console. Never detach a host's own console
        // or broadcast to group zero, which would interrupt unrelated processes.
        let attach = !has_console();
        // SAFETY: pid is the live child/group leader, and we release only our
        // temporary attachment, including when signal delivery fails.
        unsafe {
            if attach && AttachConsole(pid) == 0 {
                return Err(io::Error::last_os_error().into());
            }
            let sent = GenerateConsoleCtrlEvent(CTRL_BREAK_EVENT, pid);
            let error = (sent == 0).then(io::Error::last_os_error);
            if attach {
                FreeConsole();
            }
            error.map_or(Ok(()), |e| Err(e.into()))
        }
    }

    fn terminate_tree(&self, pid: u32) -> Result<(), PlatformError> {
        validate_process(pid)?;
        let Err(error) = taskkill(pid) else {
            return Ok(());
        };
        // If the root exited first, taskkill cannot walk its tree. Windows retains
        // each child's creator PID; the runner still holds the root's process handle.
        let Some(children) = children_of_exited_root(pid)? else {
            return Err(error);
        };
        let mut result = Ok(());
        for child in children {
            if let Err(error) = taskkill(child) {
                result = Err(error);
            }
        }
        result
    }
}

fn taskkill(pid: u32) -> Result<(), PlatformError> {
    let result = Command::new("taskkill.exe")
        .args(["/PID", &pid.to_string(), "/T", "/F"])
        .creation_flags(CREATE_NO_WINDOW)
        .output()?;
    if !result.status.success() {
        return Err(PlatformError::Operation(format!(
            "taskkill for pid {pid} returned {}: {}",
            result.status,
            String::from_utf8_lossy(&result.stderr).trim()
        )));
    }
    Ok(())
}

fn children_of_exited_root(pid: u32) -> Result<Option<Vec<u32>>, PlatformError> {
    // SAFETY: the system process snapshot has no borrowed memory.
    let raw = unsafe { CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0) };
    if raw == INVALID_HANDLE_VALUE {
        return Err(io::Error::last_os_error().into());
    }
    // SAFETY: transfer the newly-created snapshot to a single owner.
    let snapshot = unsafe { OwnedHandle::from_raw_handle(raw) };
    let mut entry = PROCESSENTRY32W {
        dwSize: std::mem::size_of::<PROCESSENTRY32W>() as u32,
        ..Default::default()
    };
    // SAFETY: the initialized entry has the correct size and the snapshot is live.
    if unsafe { Process32FirstW(snapshot.as_raw_handle(), &mut entry) } == 0 {
        return Err(io::Error::last_os_error().into());
    }
    let mut children = Vec::new();
    loop {
        if entry.th32ProcessID == pid {
            return Ok(None);
        }
        if entry.th32ParentProcessID == pid {
            children.push(entry.th32ProcessID);
        }
        if unsafe { Process32NextW(snapshot.as_raw_handle(), &mut entry) } == 0 {
            let error = io::Error::last_os_error();
            if error.raw_os_error() != Some(ERROR_NO_MORE_FILES as i32) {
                return Err(error.into());
            }
            return Ok(Some(children));
        }
    }
}

fn window_info(hwnd: HWND) -> Option<ForegroundWindowInfo> {
    if hwnd.is_null() {
        return None;
    }
    let mut pid = 0;
    // SAFETY: pid is writable; stale HWNDs are rejected by the window manager.
    if unsafe { GetWindowThreadProcessId(hwnd, &mut pid) } == 0 || pid == 0 {
        return None;
    }
    let mut title = vec![0; 32768];
    // SAFETY: the UTF-16 buffer has room for the supplied element count. Read the stored
    // caption without synchronously dispatching WM_GETTEXT to the subscribing UI.
    let length = unsafe { InternalGetWindowText(hwnd, title.as_mut_ptr(), title.len() as i32) };
    Some(ForegroundWindowInfo {
        pid,
        handle: hwnd as usize as u64,
        title: String::from_utf16_lossy(&title[..length.max(0) as usize]),
    })
}

const FOREGROUND_CHANGED: u32 = WM_APP + 1;

unsafe extern "system" fn foreground_event(
    _: HWINEVENTHOOK,
    _: u32,
    hwnd: HWND,
    _: i32,
    _: i32,
    _: u32,
    _: u32,
) {
    // Out-of-context callbacks execute on the thread that installed this hook.
    // Forward the HWND to its private queue; Rust user code runs outside the FFI frame.
    unsafe { PostThreadMessageW(GetCurrentThreadId(), FOREGROUND_CHANGED, hwnd as usize, 0) };
}

struct Hook(HWINEVENTHOOK);

impl Drop for Hook {
    fn drop(&mut self) {
        // SAFETY: only the installing thread owns and drops this hook.
        unsafe { UnhookWinEvent(self.0) };
    }
}

struct Subscription {
    stop: Arc<OwnedHandle>,
    worker: Option<JoinHandle<()>>,
}

impl Drop for Subscription {
    fn drop(&mut self) {
        // SAFETY: the event remains owned until both the worker and subscription release it.
        unsafe { SetEvent(self.stop.as_raw_handle()) };
        if let Some(worker) = self.worker.take() {
            if worker.thread().id() != thread::current().id() {
                let _ = worker.join();
            }
        }
    }
}

fn monitor(
    stop: Arc<OwnedHandle>,
    ready: mpsc::SyncSender<Result<(), PlatformError>>,
    on_change: Box<dyn Fn(ForegroundWindowInfo) + Send + Sync>,
) {
    let mut msg = MSG::default();
    // SAFETY: PeekMessage creates this thread's queue. The hook callback has the
    // WinEvent ABI and lives for the duration of the process.
    let hook = unsafe {
        PeekMessageW(&mut msg, null_mut(), 0, 0, PM_NOREMOVE);
        SetWinEventHook(
            EVENT_SYSTEM_FOREGROUND,
            EVENT_SYSTEM_FOREGROUND,
            null_mut(),
            Some(foreground_event),
            0,
            0,
            WINEVENT_OUTOFCONTEXT,
        )
    };
    if hook.is_null() {
        let _ = ready.send(Err(io::Error::last_os_error().into()));
        return;
    }
    let _hook = Hook(hook);
    if ready.send(Ok(())).is_err() {
        return;
    }
    let event = stop.as_raw_handle();
    // SAFETY: event and msg remain live throughout the message loop.
    while unsafe {
        MsgWaitForMultipleObjectsEx(1, &event, INFINITE, QS_ALLINPUT, MWMO_INPUTAVAILABLE)
    } == WAIT_OBJECT_0 + 1
    {
        if unsafe { PeekMessageW(&mut msg, null_mut(), 0, 0, PM_REMOVE) } != 0 {
            match msg.message {
                WM_QUIT => break,
                FOREGROUND_CHANGED if msg.hwnd.is_null() => {
                    if let Some(info) = window_info(msg.wParam as HWND) {
                        on_change(info);
                    }
                }
                _ => {
                    unsafe { DispatchMessageW(&msg) };
                }
            }
        }
    }
}

impl ForegroundMonitor for WindowsDesktop {
    fn current_foreground(&self) -> Option<ForegroundWindowInfo> {
        // SAFETY: no arguments; Windows may return a null handle during activation.
        window_info(unsafe { GetForegroundWindow() })
    }

    fn subscribe(
        &self,
        on_change: Box<dyn Fn(ForegroundWindowInfo) + Send + Sync>,
    ) -> Result<Box<dyn Send + Sync>, PlatformError> {
        // SAFETY: unnamed, manually reset, initially non-signaled event.
        let raw = unsafe { CreateEventW(null(), 1, 0, null()) };
        if raw.is_null() {
            return Err(io::Error::last_os_error().into());
        }
        // SAFETY: CreateEvent returned a new owned handle, transferred exactly once.
        let stop = Arc::new(unsafe { OwnedHandle::from_raw_handle(raw) });
        let worker_stop = Arc::clone(&stop);
        let (ready, result) = mpsc::sync_channel(1);
        let worker = thread::Builder::new()
            .name("foreground-monitor".into())
            .spawn(move || monitor(worker_stop, ready, on_change))?;
        let subscription = Subscription {
            stop,
            worker: Some(worker),
        };
        result
            .recv()
            .map_err(|error| PlatformError::Operation(error.to_string()))??;
        Ok(Box::new(subscription))
    }
}

fn set_attribute(handle: u64, attribute: i32, value: i32) -> Result<(), PlatformError> {
    let hwnd = usize::try_from(handle)
        .ok()
        .filter(|handle| *handle != 0)
        .ok_or_else(|| PlatformError::Operation(format!("invalid window handle {handle}")))?
        as HWND;
    // SAFETY: DWM validates the HWND. Both attributes take a 32-bit value by address.
    let result = unsafe {
        DwmSetWindowAttribute(
            hwnd,
            attribute as u32,
            (&value as *const i32).cast(),
            std::mem::size_of_val(&value) as u32,
        )
    };
    if result < 0 {
        return Err(PlatformError::Operation(format!(
            "DWM attribute {attribute} returned HRESULT {result:#010x}"
        )));
    }
    Ok(())
}

impl WindowChromeAdapter for WindowsDesktop {
    fn set_dark_titlebar(&self, handle: u64, dark: bool) -> Result<(), PlatformError> {
        set_attribute(handle, DWMWA_USE_IMMERSIVE_DARK_MODE, i32::from(dark))
    }
}

impl DesktopBackdropAdapter for WindowsDesktop {
    fn set_backdrop(&self, handle: u64, backdrop: DesktopBackdrop) -> Result<(), PlatformError> {
        let value = match backdrop {
            DesktopBackdrop::Auto => DWMSBT_AUTO,
            DesktopBackdrop::None => DWMSBT_NONE,
            DesktopBackdrop::Mica => DWMSBT_MAINWINDOW,
            DesktopBackdrop::Acrylic => DWMSBT_TRANSIENTWINDOW,
            DesktopBackdrop::Tabbed => DWMSBT_TABBEDWINDOW,
        };
        set_attribute(handle, DWMWA_SYSTEMBACKDROP_TYPE, value)
    }
}
