mod rpc;

use fastcmd_app::{AppError, AppResult, ApplicationContainer};
use fastcmd_domain::AppPaths;
use std::{
    ffi::{c_char, c_void, CStr, CString},
    panic::{catch_unwind, AssertUnwindSafe},
    path::PathBuf,
    ptr,
    sync::Arc,
};
use tokio::{runtime::Runtime, sync::broadcast::error::RecvError, task::JoinHandle};

pub struct FastCmdHandle {
    runtime: Runtime,
    container: Arc<ApplicationContainer>,
    resources_dir: PathBuf,
    event_bridge: Option<JoinHandle<()>>,
}

pub type FastCmdEventCallback = extern "C" fn(user_data: *mut c_void, event_json: *const c_char);

struct Callback {
    function: FastCmdEventCallback,
    user_data: *mut c_void,
}

// The opaque context is owned by the caller and must support worker-thread delivery.
unsafe impl Send for Callback {}

impl Callback {
    fn deliver(&self, event: &fastcmd_app::AppEvent) {
        if let Ok(json) = serde_json::to_string(event) {
            if let Ok(json) = CString::new(json) {
                (self.function)(self.user_data, json.as_ptr());
            }
        }
    }
}

unsafe fn read_string<'a>(ptr: *const c_char, name: &str) -> AppResult<&'a str> {
    if ptr.is_null() {
        return Err(AppError::Invalid(format!("{name} is null")));
    }
    unsafe { CStr::from_ptr(ptr) }
        .to_str()
        .map_err(|error| AppError::Invalid(format!("{name}: {error}")))
}

fn owned_string(value: String) -> *mut c_char {
    CString::new(value.replace('\0', "\\0"))
        .map(CString::into_raw)
        .unwrap_or(ptr::null_mut())
}

fn create_handle(
    resources_dir: PathBuf,
    paths: AppPaths,
    callback: Option<Callback>,
) -> AppResult<FastCmdHandle> {
    let runtime = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()?;
    let container = {
        let _entered = runtime.enter();
        Arc::new(ApplicationContainer::new(paths, &resources_dir)?)
    };
    let event_bridge = callback.map(|callback| {
        let mut events = container.events.subscribe();
        runtime.spawn(async move {
            loop {
                match events.recv().await {
                    Ok(event) => callback.deliver(&event),
                    Err(RecvError::Lagged(count)) => {
                        tracing::warn!(count, "FFI event receiver lagged");
                    }
                    Err(RecvError::Closed) => break,
                }
            }
        })
    });
    Ok(FastCmdHandle {
        runtime,
        container,
        resources_dir,
        event_bridge,
    })
}

/// Initialize the application and optionally start worker-thread event delivery.
///
/// # Safety
/// Non-null string and output pointers must be valid for the call. The callback
/// and its context must remain valid until destruction completes. Calls must
/// originate outside a Tokio runtime, and destruction must not overlap any call.
#[no_mangle]
pub unsafe extern "C" fn fastcmd_create(
    resources_dir: *const c_char,
    data_dir: *const c_char,
    event_cb: Option<FastCmdEventCallback>,
    user_data: *mut c_void,
    error_out: *mut *mut c_char,
) -> *mut FastCmdHandle {
    let result = catch_unwind(AssertUnwindSafe(|| -> AppResult<_> {
        let resources = unsafe { read_string(resources_dir, "resources_dir")? };
        if resources.is_empty() {
            return Err(AppError::Invalid("resources_dir is empty".into()));
        }
        let data = if data_dir.is_null() {
            ""
        } else {
            unsafe { read_string(data_dir, "data_dir")? }
        };
        let paths = if data.is_empty() {
            fastcmd_infra::storage::workspace_paths::resolve_app_paths_from_environment()?
        } else {
            AppPaths::new(data)
        };
        let callback = event_cb.map(|function| Callback {
            function,
            user_data,
        });
        create_handle(resources.into(), paths, callback)
    }));
    let message = match result {
        Ok(Ok(handle)) => {
            if !error_out.is_null() {
                unsafe { *error_out = ptr::null_mut() };
            }
            return Box::into_raw(Box::new(handle));
        }
        Ok(Err(error)) => error.to_string(),
        Err(_) => "panic while creating application".into(),
    };
    if !error_out.is_null() {
        unsafe { *error_out = owned_string(message) };
    }
    ptr::null_mut()
}

/// Invoke a JSON RPC synchronously and return an owned JSON string.
///
/// # Safety
/// The handle must be live and the strings valid until the call returns. The
/// caller must not destroy the handle concurrently or invoke from its callback.
#[no_mangle]
pub unsafe extern "C" fn fastcmd_invoke(
    handle: *mut FastCmdHandle,
    method: *const c_char,
    args_json: *const c_char,
) -> *mut c_char {
    match catch_unwind(AssertUnwindSafe(|| {
        let result = (|| -> AppResult<_> {
            let handle = unsafe { handle.as_ref() }
                .ok_or_else(|| AppError::Invalid("handle is null".into()))?;
            let method = unsafe { read_string(method, "method")? };
            let args = if args_json.is_null() {
                serde_json::json!({})
            } else {
                serde_json::from_str(unsafe { read_string(args_json, "args_json")? })?
            };
            handle.runtime.block_on(rpc::dispatch(handle, method, args))
        })();
        owned_string(rpc::response(result).to_string())
    })) {
        Ok(response) => response,
        Err(_) => owned_string(
            r#"{"error":{"code":"unknown","message":"panic during RPC invocation"}}"#.into(),
        ),
    }
}

/// Copy a cached video frame into an independently owned byte allocation.
///
/// # Safety
/// The handle must be live, the frame ID valid, and all output pointers valid
/// and writable. The returned bytes must be freed with the original length.
#[no_mangle]
pub unsafe extern "C" fn fastcmd_video_get_frame(
    handle: *mut FastCmdHandle,
    frame_id: *const c_char,
    out_bytes: *mut *mut u8,
    out_len: *mut usize,
    out_width: *mut u32,
    out_height: *mut u32,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if out_bytes.is_null() || out_len.is_null() || out_width.is_null() || out_height.is_null() {
            return 0;
        }
        unsafe {
            *out_bytes = ptr::null_mut();
            *out_len = 0;
            *out_width = 0;
            *out_height = 0;
        }
        let Some(handle) = (unsafe { handle.as_ref() }) else {
            return 0;
        };
        let Ok(frame_id) = (unsafe { read_string(frame_id, "frame_id") }) else {
            return 0;
        };
        let Some(frame) = handle.container.video_preview.frame(frame_id) else {
            return 0;
        };
        let bytes = frame.bytes.clone().into_boxed_slice();
        unsafe {
            *out_len = bytes.len();
            *out_width = frame.width;
            *out_height = frame.height;
            *out_bytes = Box::into_raw(bytes).cast::<u8>();
        }
        1
    }))
    .unwrap_or(0)
}

/// Shut down workloads, stop event delivery, and release the application.
///
/// # Safety
/// A non-null handle must come from create and be destroyed exactly once, on
/// a foreign thread after all invocations have returned (outside callbacks).
#[no_mangle]
pub unsafe extern "C" fn fastcmd_destroy(handle: *mut FastCmdHandle) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if handle.is_null() {
            return;
        }
        let mut handle = unsafe { Box::from_raw(handle) };
        handle.runtime.block_on(async {
            handle.container.lifecycle.shutdown_all().await;
            if let Some(task) = handle.event_bridge.take() {
                task.abort();
                let _ = task.await;
            }
        });
    }));
}

/// Release an owned C string returned by this library.
///
/// # Safety
/// A non-null pointer must be an unmodified string from this library and must
/// be freed exactly once.
#[no_mangle]
pub unsafe extern "C" fn fastcmd_free_string(ptr: *mut c_char) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if !ptr.is_null() {
            drop(unsafe { CString::from_raw(ptr) });
        }
    }));
}

/// Release an owned video frame allocation.
///
/// # Safety
/// A non-null pointer must be an allocation from the frame fast-path, with its
/// original length, and must be freed exactly once.
#[no_mangle]
pub unsafe extern "C" fn fastcmd_free_bytes(ptr: *mut u8, len: usize) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if !ptr.is_null() {
            drop(unsafe { Box::from_raw(ptr::slice_from_raw_parts_mut(ptr, len)) });
        }
    }));
}
