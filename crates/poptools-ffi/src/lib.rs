use std::ffi::{c_char, c_void};

pub struct PopToolsHandle;

pub type PopToolsEventCallback = extern "C" fn(user_data: *mut c_void, event_json: *const c_char);

#[no_mangle]
pub extern "C" fn poptools_create(
    _resources_dir: *const c_char,
    _data_dir: *const c_char,
    _event_cb: Option<PopToolsEventCallback>,
    _user_data: *mut c_void,
    _error_out: *mut *mut c_char,
) -> *mut PopToolsHandle {
    std::ptr::null_mut()
}

#[no_mangle]
pub extern "C" fn poptools_invoke(
    _handle: *mut PopToolsHandle,
    _method: *const c_char,
    _args_json: *const c_char,
) -> *mut c_char {
    std::ptr::null_mut()
}

#[no_mangle]
pub extern "C" fn poptools_video_get_frame(
    _handle: *mut PopToolsHandle,
    _frame_id: *const c_char,
    _out_bytes: *mut *mut u8,
    _out_len: *mut usize,
    _out_width: *mut u32,
    _out_height: *mut u32,
) -> i32 {
    0
}

#[no_mangle]
pub extern "C" fn poptools_destroy(_handle: *mut PopToolsHandle) {}

#[no_mangle]
pub extern "C" fn poptools_free_string(_ptr: *mut c_char) {}

#[no_mangle]
pub extern "C" fn poptools_free_bytes(_ptr: *mut u8, _len: usize) {}
