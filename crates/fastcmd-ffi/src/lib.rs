mod rpc;

use fastcmd_app::{
    events::RecoverableEvents, AppError, AppEvent, AppResult, ApplicationContainer, ConsoleDelta,
    ConsoleRingBuffer,
};
use fastcmd_domain::AppPaths;
use std::{
    collections::HashMap,
    ffi::{c_char, c_void, CStr, CString},
    panic::{catch_unwind, AssertUnwindSafe},
    path::PathBuf,
    ptr,
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc,
    },
    time::Duration,
};
use tokio::{runtime::Runtime, sync::broadcast::error::RecvError, task::JoinHandle, time::Instant};

pub struct FastCmdHandle {
    runtime: Runtime,
    container: Arc<ApplicationContainer>,
    resources_dir: PathBuf,
    event_bridge: Option<JoinHandle<()>>,
    stream_callbacks: Arc<StreamCallbackRegistry>,
}

/// One operation's flag, shared with the blocking service even during handoff.
#[derive(Default)]
pub struct FastCmdCancellation(Arc<AtomicBool>);

pub type FastCmdEventCallback = extern "C" fn(user_data: *mut c_void, event_json: *const c_char);

pub type FastCmdConsoleDeltaCallback = extern "C" fn(
    user_data: *mut c_void,
    tool_id: *const c_char,
    tool_id_len: usize,
    reset: i32,
    trimmed_count: usize,
    lines: *const FastCmdConsoleLine,
    line_count: usize,
);

pub type FastCmdTerminalDataCallback = extern "C" fn(
    user_data: *mut c_void,
    tab_id: *const c_char,
    tab_id_len: usize,
    data: *const u8,
    data_len: usize,
);

pub type FastCmdTerminalSessionCallback = extern "C" fn(
    user_data: *mut c_void,
    tab_id: *const c_char,
    tab_id_len: usize,
    generation: u64,
    data: *const u8,
    data_len: usize,
);

#[derive(Clone, Copy)]
enum TerminalCallback {
    Legacy(FastCmdTerminalDataCallback),
    Session(FastCmdTerminalSessionCallback),
}

#[repr(C)]
pub struct FastCmdConsoleLine {
    pub seq: u64,
    pub text: *const c_char,
    pub text_len: usize,
    pub stream: *const c_char,
    pub stream_len: usize,
}

#[repr(C)]
pub struct FastCmdFilmstripFrame {
    pub time: f64,
    pub bytes: *mut u8,
    pub len: usize,
}

#[derive(Clone, Copy)]
struct StreamCallbacks {
    console: Option<FastCmdConsoleDeltaCallback>,
    terminal: Option<TerminalCallback>,
    user_data: *mut c_void,
}

impl Default for StreamCallbacks {
    fn default() -> Self {
        Self {
            console: None,
            terminal: None,
            user_data: ptr::null_mut(),
        }
    }
}

// The opaque context is owned by the caller and must support worker-thread delivery.
unsafe impl Send for StreamCallbacks {}

struct StreamCallbackState {
    callbacks: StreamCallbacks,
    in_flight: usize,
    active_thread: Option<std::thread::ThreadId>,
}

struct StreamCallbackRegistry {
    state: parking_lot::Mutex<StreamCallbackState>,
    idle: parking_lot::Condvar,
}

impl StreamCallbackRegistry {
    fn new() -> Self {
        Self {
            state: parking_lot::Mutex::new(StreamCallbackState {
                callbacks: StreamCallbacks::default(),
                in_flight: 0,
                active_thread: None,
            }),
            idle: parking_lot::Condvar::new(),
        }
    }
}

/// Panic-safe in-flight marker for a stream callback invocation. Dropping the
/// guard releases the waiter that may be draining callbacks during
/// `fastcmd_set_stream_callbacks`.
struct InFlightGuard<'a> {
    registry: &'a StreamCallbackRegistry,
}

impl<'a> InFlightGuard<'a> {
    fn new(registry: &'a StreamCallbackRegistry, state: &mut StreamCallbackState) -> Self {
        state.in_flight += 1;
        state.active_thread = Some(std::thread::current().id());
        Self { registry }
    }
}

impl Drop for InFlightGuard<'_> {
    fn drop(&mut self) {
        let mut state = self.registry.state.lock();
        state.in_flight = state.in_flight.saturating_sub(1);
        if state.in_flight == 0 {
            state.active_thread = None;
        }
        self.registry.idle.notify_all();
    }
}

struct Callback {
    function: FastCmdEventCallback,
    user_data: *mut c_void,
}

// The opaque context is owned by the caller and must support worker-thread delivery.
unsafe impl Send for Callback {}

impl Callback {
    fn deliver(&self, event: &AppEvent) {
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

const CONSOLE_BATCH_WINDOW: Duration = Duration::from_millis(16);
const TERMINAL_BATCH_WINDOW: Duration = Duration::from_millis(4);
const TERMINAL_IDLE_PASSTHROUGH: Duration = Duration::from_millis(8);
const MAX_TERMINAL_BATCH_BYTES: usize = 64 * 1024;
const MAX_CONSOLE_BATCH_LINES: usize = 512;

fn merge_console_delta(entry: &mut ConsoleDelta, delta: ConsoleDelta, capacity: usize) {
    if delta.trimmed_count == 0 {
        entry.appended.extend(delta.appended);
        return;
    }
    // ConsoleRingBuffer invariant: whenever `trimmed_count > 0`, the ring after `delta`
    // has exact length `capacity`. Because `entry.appended` sits immediately before
    // `delta.appended` at the tail of the ring, only lines beyond `capacity` overflow
    // out of `entry.appended`; all other trims came from the client's pre-batch head.
    let overflow = (entry.appended.len() + delta.appended.len()).saturating_sub(capacity);
    let evict_from_pending = overflow.min(entry.appended.len()).min(delta.trimmed_count);
    entry.appended.drain(..evict_from_pending);
    entry.trimmed_count += delta.trimmed_count - evict_from_pending;
    entry.appended.extend(delta.appended);
}

/// All counted slices borrowed by C callbacks use NULL for an empty slice.
fn callback_ptr<T>(slice: &[T]) -> *const T {
    if slice.is_empty() {
        ptr::null()
    } else {
        slice.as_ptr()
    }
}

fn deliver_console_delta(
    delta: ConsoleDelta,
    registry: &Arc<StreamCallbackRegistry>,
    fallback: Option<&Callback>,
) {
    let in_flight = {
        let mut state = registry.state.lock();
        if let Some(console_cb) = state.callbacks.console {
            let callbacks = state.callbacks;
            let guard = InFlightGuard::new(registry, &mut state);
            Some((console_cb, callbacks, guard))
        } else {
            None
        }
    };
    if let Some((console_cb, callbacks, guard)) = in_flight {
        let lines: Vec<FastCmdConsoleLine> = delta
            .appended
            .iter()
            .map(|line| FastCmdConsoleLine {
                seq: line.seq,
                text: callback_ptr(line.text.as_bytes()).cast(),
                text_len: line.text.len(),
                stream: callback_ptr(line.stream.as_bytes()).cast(),
                stream_len: line.stream.len(),
            })
            .collect();
        let tool_id = delta.tool_id.as_bytes();
        console_cb(
            callbacks.user_data,
            callback_ptr(tool_id).cast(),
            tool_id.len(),
            if delta.reset { 1 } else { 0 },
            delta.trimmed_count,
            callback_ptr(&lines),
            lines.len(),
        );
        drop(guard);
        return;
    }
    if let Some(callback) = fallback {
        callback.deliver(&AppEvent::ConsoleDelta(delta));
    }
}

fn deliver_terminal_data(
    tab_id: String,
    generation: u64,
    data: String,
    registry: &Arc<StreamCallbackRegistry>,
    fallback: Option<&Callback>,
) {
    let in_flight = {
        let mut state = registry.state.lock();
        if let Some(terminal_cb) = state.callbacks.terminal {
            let callbacks = state.callbacks;
            let guard = InFlightGuard::new(registry, &mut state);
            Some((terminal_cb, callbacks, guard))
        } else {
            None
        }
    };
    if let Some((terminal_cb, callbacks, guard)) = in_flight {
        let id = callback_ptr(tab_id.as_bytes()).cast::<c_char>();
        let bytes = callback_ptr(data.as_bytes());
        match terminal_cb {
            TerminalCallback::Legacy(cb) => {
                cb(callbacks.user_data, id, tab_id.len(), bytes, data.len());
            }
            TerminalCallback::Session(cb) => {
                cb(
                    callbacks.user_data,
                    id,
                    tab_id.len(),
                    generation,
                    bytes,
                    data.len(),
                );
            }
        }
        drop(guard);
    } else if let Some(callback) = fallback {
        callback.deliver(&AppEvent::TerminalData {
            tab_id,
            generation,
            data_base64_or_utf8: data,
        });
    }
}

struct PendingEvents {
    console: HashMap<String, ConsoleDelta>,
    terminal: HashMap<String, (u64, String)>,
    console_deadline: Option<Instant>,
    terminal_deadline: Option<Instant>,
    last_terminal_emit: HashMap<String, Instant>,
}

impl PendingEvents {
    fn new() -> Self {
        Self {
            console: HashMap::new(),
            terminal: HashMap::new(),
            console_deadline: None,
            terminal_deadline: None,
            last_terminal_emit: HashMap::new(),
        }
    }

    fn schedule_console(&mut self) {
        if self.console.is_empty() {
            self.console_deadline = None;
        } else if self.console_deadline.is_none() {
            self.console_deadline = Some(Instant::now() + CONSOLE_BATCH_WINDOW);
        }
    }

    fn schedule_terminal(&mut self) {
        if self.terminal.is_empty() {
            self.terminal_deadline = None;
        } else if self.terminal_deadline.is_none() {
            self.terminal_deadline = Some(Instant::now() + TERMINAL_BATCH_WINDOW);
        }
    }

    fn deadline(&self) -> Option<Instant> {
        match (self.console_deadline, self.terminal_deadline) {
            (Some(console), Some(terminal)) => Some(console.min(terminal)),
            (console, terminal) => console.or(terminal),
        }
    }

    fn flush_console(
        &mut self,
        tool_id: &str,
        registry: &Arc<StreamCallbackRegistry>,
        fallback: Option<&Callback>,
    ) {
        if let Some(delta) = self.console.remove(tool_id) {
            deliver_console_delta(delta, registry, fallback);
        }
    }

    fn flush_terminal(
        &mut self,
        tab_id: &str,
        registry: &Arc<StreamCallbackRegistry>,
        fallback: Option<&Callback>,
    ) {
        if let Some((generation, data)) = self.terminal.remove(tab_id) {
            deliver_terminal_data(tab_id.to_owned(), generation, data, registry, fallback);
            self.last_terminal_emit
                .insert(tab_id.to_owned(), Instant::now());
        }
    }

    fn flush_console_all(
        &mut self,
        registry: &Arc<StreamCallbackRegistry>,
        fallback: Option<&Callback>,
    ) {
        self.console_deadline = None;
        let console = std::mem::take(&mut self.console);
        for (_, delta) in console {
            deliver_console_delta(delta, registry, fallback);
        }
    }

    fn flush_terminal_all(
        &mut self,
        registry: &Arc<StreamCallbackRegistry>,
        fallback: Option<&Callback>,
    ) {
        self.terminal_deadline = None;
        let now = Instant::now();
        let terminal = std::mem::take(&mut self.terminal);
        for (tab_id, (generation, data)) in terminal {
            deliver_terminal_data(tab_id.clone(), generation, data, registry, fallback);
            self.last_terminal_emit.insert(tab_id, now);
        }
    }

    fn flush_all(&mut self, registry: &Arc<StreamCallbackRegistry>, fallback: Option<&Callback>) {
        self.flush_terminal_all(registry, fallback);
        self.flush_console_all(registry, fallback);
    }
}

fn record_console_tail(observed: &mut HashMap<String, u64>, delta: &ConsoleDelta) {
    if let Some(line) = delta.appended.last() {
        if let Some(tail) = observed.get_mut(&delta.tool_id) {
            *tail = line.seq;
        } else {
            observed.insert(delta.tool_id.clone(), line.seq);
        }
    } else if delta.reset {
        observed.remove(&delta.tool_id);
    }
}

async fn run_event_bridge(
    mut events: RecoverableEvents,
    callback: Option<Callback>,
    stream_callbacks: Arc<StreamCallbackRegistry>,
    console: Arc<ConsoleRingBuffer>,
) {
    let console_capacity = console.capacity();
    let mut pending = PendingEvents::new();
    let mut observed = HashMap::new();
    let mut observed_through = 0;
    let mut recovered_through = 0;
    loop {
        let deadline = pending.deadline();
        tokio::select! {
            result = events.recv() => {
                match result {
                    Ok(AppEvent::ConsoleDelta(delta)) => {
                        if delta.revision <= recovered_through {
                            continue;
                        }
                        observed_through = delta.revision;
                        record_console_tail(&mut observed, &delta);
                        if delta.reset {
                            pending.console.remove(&delta.tool_id);
                            deliver_console_delta(delta, &stream_callbacks, callback.as_ref());
                        } else {
                            let key = delta.tool_id.clone();
                            let needs_flush = pending.console.get(&key).is_some_and(|entry| {
                                !entry.appended.is_empty()
                                    && entry.appended.len() + delta.appended.len()
                                        > MAX_CONSOLE_BATCH_LINES
                            });
                            if needs_flush {
                                pending.flush_console(&key, &stream_callbacks, callback.as_ref());
                            }
                            let full = {
                                let entry = pending.console.entry(key.clone()).or_insert_with(|| {
                                    ConsoleDelta {
                                        tool_id: key.clone(),
                                        revision: delta.revision,
                                        reset: false,
                                        trimmed_count: 0,
                                        appended: Vec::new(),
                                    }
                                });
                                merge_console_delta(entry, delta, console_capacity);
                                entry.appended.len() >= MAX_CONSOLE_BATCH_LINES
                            };
                            if full {
                                pending.flush_console(&key, &stream_callbacks, callback.as_ref());
                            }
                        }
                        pending.schedule_console();
                    }
                    Ok(AppEvent::TerminalData { tab_id, generation, data_base64_or_utf8 }) => {
                        if pending.terminal.get(&tab_id).is_some_and(|(previous, _)| *previous != generation) {
                            pending.flush_terminal(&tab_id, &stream_callbacks, callback.as_ref());
                        }
                        let idle = !pending.terminal.contains_key(&tab_id)
                            && pending
                                .last_terminal_emit
                                .get(&tab_id)
                                .map_or(true, |last| last.elapsed() >= TERMINAL_IDLE_PASSTHROUGH);
                        if idle {
                            let now = Instant::now();
                            deliver_terminal_data(
                                tab_id.clone(),
                                generation,
                                data_base64_or_utf8,
                                &stream_callbacks,
                                callback.as_ref(),
                            );
                            pending.last_terminal_emit.insert(tab_id, now);
                        } else {
                            let full = {
                                let (_, entry) = pending.terminal.entry(tab_id.clone()).or_insert_with(|| (generation, String::new()));
                                entry.push_str(&data_base64_or_utf8);
                                entry.len() >= MAX_TERMINAL_BATCH_BYTES
                            };
                            if full {
                                pending.flush_terminal(&tab_id, &stream_callbacks, callback.as_ref());
                            }
                        }
                        pending.schedule_terminal();
                    }
                    Ok(event) => {
                        pending.flush_all(&stream_callbacks, callback.as_ref());
                        if matches!(event, AppEvent::TerminalTabsChanged) {
                            pending.last_terminal_emit.clear();
                        }
                        if let Some(callback) = &callback {
                            callback.deliver(&event);
                        }
                    }
                    Err(RecvError::Lagged(count)) => {
                        tracing::warn!(count, "FFI event receiver lagged");
                        pending.flush_all(&stream_callbacks, callback.as_ref());
                        pending.last_terminal_emit.clear();
                        // The backlog also contains state events and terminal bytes.
                        // Keep it and skip only deltas covered by this checkpoint.
                        let (revision, changes) = console.recover(&observed, observed_through);
                        observed_through = revision;
                        recovered_through = revision;
                        for reset in changes {
                            record_console_tail(&mut observed, &reset);
                            deliver_console_delta(reset, &stream_callbacks, callback.as_ref());
                        }
                    }
                    Err(RecvError::Closed) => {
                        pending.flush_all(&stream_callbacks, callback.as_ref());
                        break;
                    }
                }
            }
            _ = async {
                match deadline {
                    Some(at) => tokio::time::sleep_until(at).await,
                    None => std::future::pending::<()>().await,
                }
            } => {
                let now = Instant::now();
                if pending.terminal_deadline.is_some_and(|at| at <= now) {
                    pending.flush_terminal_all(&stream_callbacks, callback.as_ref());
                }
                if pending.console_deadline.is_some_and(|at| at <= now) {
                    pending.flush_console_all(&stream_callbacks, callback.as_ref());
                }
            }
        }
    }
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
    let stream_callbacks = Arc::new(StreamCallbackRegistry::new());
    let events = container.events.subscribe_recoverable();
    let bridge_callbacks = stream_callbacks.clone();
    let event_bridge = Some(runtime.spawn(run_event_bridge(
        events,
        callback,
        bridge_callbacks,
        container.console.clone(),
    )));
    Ok(FastCmdHandle {
        runtime,
        container,
        resources_dir,
        event_bridge,
        stream_callbacks,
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

/// Allocate a fresh, initially clear token for one operation.
#[no_mangle]
pub extern "C" fn fastcmd_cancellation_create() -> *mut FastCmdCancellation {
    Box::into_raw(Box::default())
}

/// Signal cancellation without waiting for the operation to start.
///
/// # Safety
/// A non-null token must remain live until this call returns.
#[no_mangle]
pub unsafe extern "C" fn fastcmd_cancellation_cancel(token: *const FastCmdCancellation) {
    if let Some(token) = unsafe { token.as_ref() } {
        token.0.store(true, Ordering::Release);
    }
}

/// Check whether a queued operation can skip dispatch.
///
/// # Safety
/// A non-null token must remain live until this call returns.
#[no_mangle]
pub unsafe extern "C" fn fastcmd_cancellation_is_cancelled(
    token: *const FastCmdCancellation,
) -> i32 {
    i32::from(unsafe { token.as_ref() }.is_some_and(|token| token.0.load(Ordering::Acquire)))
}

/// Release a cancellation token.
///
/// # Safety
/// A non-null token must come from fastcmd_cancellation_create, be freed once
/// and have no concurrent or subsequent calls using it.
#[no_mangle]
pub unsafe extern "C" fn fastcmd_cancellation_free(token: *mut FastCmdCancellation) {
    if !token.is_null() {
        drop(unsafe { Box::from_raw(token) });
    }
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
    unsafe { fastcmd_invoke_cancellable(handle, method, args_json, ptr::null()) }
}

/// Invoke a JSON RPC with an optional caller-owned cancellation token.
///
/// # Safety
/// The safety requirements of fastcmd_invoke apply. A non-null token must
/// remain live for the duration of the call and may be cancelled concurrently.
#[no_mangle]
pub unsafe extern "C" fn fastcmd_invoke_cancellable(
    handle: *mut FastCmdHandle,
    method: *const c_char,
    args_json: *const c_char,
    token: *const FastCmdCancellation,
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
            let cancel = unsafe { token.as_ref() }.map(|token| token.0.clone());
            handle
                .runtime
                .block_on(rpc::dispatch(handle, method, args, cancel))
        })();
        owned_string(rpc::response_string(result))
    })) {
        Ok(response) => response,
        Err(_) => owned_string(
            r#"{"error":{"code":"unknown","message":"panic during RPC invocation"}}"#.into(),
        ),
    }
}

/// Register optional fast-path stream callbacks for console and terminal events.
/// Passing NULL clears the corresponding callback and falls back to JSON `event_cb`.
/// Waits until any currently executing stream callback returns before returning,
/// so the previous `user_data` may be released once this returns. Calling this
/// reentrantly from the active callback thread updates the stored callbacks
/// without self-deadlocking.
///
/// # Safety
/// The handle must be live. The callbacks and their context must remain valid
/// until cleared or until destruction completes. Calls must not overlap destroy.
#[no_mangle]
pub unsafe extern "C" fn fastcmd_set_stream_callbacks(
    handle: *mut FastCmdHandle,
    console_cb: Option<FastCmdConsoleDeltaCallback>,
    terminal_cb: Option<FastCmdTerminalDataCallback>,
    user_data: *mut c_void,
) {
    unsafe {
        set_stream_callbacks(
            handle,
            console_cb,
            terminal_cb.map(TerminalCallback::Legacy),
            user_data,
        );
    }
}

/// Register a generation-aware terminal callback, replacing any legacy callback.
///
/// # Safety
/// The lifetime, concurrency and drain rules of fastcmd_set_stream_callbacks apply.
#[no_mangle]
pub unsafe extern "C" fn fastcmd_set_session_callbacks(
    handle: *mut FastCmdHandle,
    console_cb: Option<FastCmdConsoleDeltaCallback>,
    terminal_cb: Option<FastCmdTerminalSessionCallback>,
    user_data: *mut c_void,
) {
    unsafe {
        set_stream_callbacks(
            handle,
            console_cb,
            terminal_cb.map(TerminalCallback::Session),
            user_data,
        );
    }
}

unsafe fn set_stream_callbacks(
    handle: *mut FastCmdHandle,
    console_cb: Option<FastCmdConsoleDeltaCallback>,
    terminal_cb: Option<TerminalCallback>,
    user_data: *mut c_void,
) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        let Some(handle) = (unsafe { handle.as_ref() }) else {
            return;
        };
        let registry = &handle.stream_callbacks;
        let mut state = registry.state.lock();
        state.callbacks.console = console_cb;
        state.callbacks.terminal = terminal_cb;
        state.callbacks.user_data = user_data;
        let current = std::thread::current().id();
        while state.in_flight > 0 && state.active_thread != Some(current) {
            registry.idle.wait(&mut state);
        }
    }));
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

/// Binary fast-path for filmstrip thumbnail generation (PNG bytes, no base64/JSON).
///
/// # Safety
/// A non-null handle must be live. Non-null output pointers must be writable.
/// A non-null `times` must be valid for `count` elements when `count > 0`.
/// Free returned frames with `fastcmd_free_filmstrip` and errors with `fastcmd_free_string`.
#[no_mangle]
pub unsafe extern "C" fn fastcmd_video_request_filmstrip(
    handle: *mut FastCmdHandle,
    times: *const f64,
    count: usize,
    height: u32,
    out_frames: *mut *mut FastCmdFilmstripFrame,
    out_count: *mut usize,
    error_out: *mut *mut c_char,
) -> i32 {
    let result = catch_unwind(AssertUnwindSafe(|| -> AppResult<()> {
        if !out_frames.is_null() {
            unsafe { *out_frames = ptr::null_mut() };
        }
        if !out_count.is_null() {
            unsafe { *out_count = 0 };
        }
        if !error_out.is_null() {
            unsafe { *error_out = ptr::null_mut() };
        }
        if out_frames.is_null() {
            return Err(AppError::Invalid("out_frames is null".into()));
        }
        if out_count.is_null() {
            return Err(AppError::Invalid("out_count is null".into()));
        }
        let Some(handle) = (unsafe { handle.as_ref() }) else {
            return Err(AppError::Invalid("handle is null".into()));
        };
        if count == 0 {
            return Ok(());
        }
        if times.is_null() {
            return Err(AppError::Invalid("times is null".into()));
        }
        let times = unsafe { std::slice::from_raw_parts(times, count) }.to_vec();
        let frames = handle
            .runtime
            .block_on(handle.container.video_preview.filmstrip(&times, height))?;
        if frames.is_empty() {
            return Ok(());
        }
        let mut output = Vec::with_capacity(frames.len());
        for (time, png) in frames {
            let len = png.len();
            let bytes = if len == 0 {
                ptr::null_mut()
            } else {
                Box::into_raw(png.into_boxed_slice()).cast::<u8>()
            };
            output.push(FastCmdFilmstripFrame { time, bytes, len });
        }
        let count = output.len();
        let frames = Box::into_raw(output.into_boxed_slice()).cast::<FastCmdFilmstripFrame>();
        unsafe {
            *out_frames = frames;
            *out_count = count;
        }
        Ok(())
    }));
    match result {
        Ok(Ok(())) => 1,
        Ok(Err(error)) => {
            if !error_out.is_null() {
                unsafe { *error_out = owned_string(error.to_string()) };
            }
            0
        }
        Err(_) => {
            if !error_out.is_null() {
                unsafe { *error_out = owned_string("panic while generating filmstrip".into()) };
            }
            0
        }
    }
}

/// Signal video cancellation before the host waits for outstanding FFI calls.
/// This is idempotent. The host must still drain calls and destroy the handle.
///
/// # Safety
/// A non-null handle must remain live until this call returns. Other video
/// invocations may be in flight, but fastcmd_destroy must not run concurrently.
#[no_mangle]
pub unsafe extern "C" fn fastcmd_video_request_shutdown(handle: *const FastCmdHandle) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if let Some(handle) = unsafe { handle.as_ref() } {
            handle.container.video_preview.request_shutdown();
        }
    }));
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

/// Release a filmstrip array returned by `fastcmd_video_request_filmstrip`.
///
/// # Safety
/// A non-null pointer must be an allocation from the filmstrip fast-path with
/// its original count, and must be freed exactly once.
#[no_mangle]
pub unsafe extern "C" fn fastcmd_free_filmstrip(frames: *mut FastCmdFilmstripFrame, count: usize) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        if frames.is_null() {
            return;
        }
        let frames = unsafe { Box::from_raw(ptr::slice_from_raw_parts_mut(frames, count)) };
        for frame in frames.iter() {
            if !frame.bytes.is_null() && frame.len > 0 {
                drop(unsafe {
                    Box::from_raw(ptr::slice_from_raw_parts_mut(frame.bytes, frame.len))
                });
            }
        }
    }));
}

#[cfg(test)]
mod tests {
    use super::*;
    use fastcmd_app::{ConsoleLine, ConsoleRingBuffer};

    fn test_deltas(deltas: Vec<ConsoleDelta>) -> Vec<ConsoleDelta> {
        deltas
            .into_iter()
            .filter(|delta| delta.tool_id == "test")
            .collect()
    }

    fn replay(mut client: Vec<ConsoleLine>, delta: &ConsoleDelta) -> Vec<ConsoleLine> {
        if delta.reset {
            client.clear();
        }
        let trim = delta.trimmed_count.min(client.len());
        client.drain(..trim);
        client.extend(delta.appended.iter().cloned());
        client
    }

    fn coalesce(deltas: impl IntoIterator<Item = ConsoleDelta>, capacity: usize) -> ConsoleDelta {
        let mut entry = ConsoleDelta {
            tool_id: "test".into(),
            revision: 0,
            reset: false,
            trimmed_count: 0,
            appended: Vec::new(),
        };
        for delta in deltas {
            merge_console_delta(&mut entry, delta, capacity);
        }
        entry
    }

    fn texts(lines: &[ConsoleLine]) -> Vec<&str> {
        lines.iter().map(|line| line.text.as_str()).collect()
    }

    #[tokio::test]
    async fn lag_replays_only_changed_rings_and_preserves_other_events() {
        use tokio::sync::mpsc::{unbounded_channel, UnboundedSender};

        extern "C" fn receive(ctx: *mut c_void, json: *const c_char) {
            // The sender outlives both futures below. The JSON is borrowed for this call.
            let sender = unsafe { &*ctx.cast::<UnboundedSender<AppEvent>>() };
            if let Ok(event) = serde_json::from_slice(unsafe { CStr::from_ptr(json) }.to_bytes()) {
                let _ = sender.send(event);
            }
        }

        let events = fastcmd_app::EventSender::channel(8).0;
        let rx = events.subscribe_recoverable();
        let ring = Arc::new(ConsoleRingBuffer::with_events(5, events.clone()));
        let (tx, mut output) = unbounded_channel::<AppEvent>();
        let bridge = run_event_bridge(
            rx,
            Some(Callback {
                function: receive,
                user_data: ptr::from_ref(&tx).cast_mut().cast(),
            }),
            Arc::new(StreamCallbackRegistry::new()),
            ring.clone(),
        );
        let scenario = async {
            let mut views = HashMap::<String, Vec<ConsoleLine>>::new();
            for id in ["stable", "cleared", "active"] {
                ring.append_chunk(id, "stdout", "initial\n");
            }
            assert!(events.send(AppEvent::LauncherStateChanged).is_ok());
            for stage in 0..4 {
                let mut changes = Vec::new();
                let mut states = Vec::new();
                while let Some(event) = output.recv().await {
                    match event {
                        AppEvent::ConsoleDelta(d) => {
                            let view = views.entry(d.tool_id.clone()).or_default();
                            *view = replay(std::mem::take(view), &d);
                            changes.push((d.tool_id, d.reset));
                        }
                        AppEvent::LauncherStateChanged => break,
                        AppEvent::ExecutionStateChanged { running, .. } => {
                            states.push(("tool", running))
                        }
                        AppEvent::PluginStateChanged { busy, .. } => states.push(("plugin", busy)),
                        _ => {}
                    }
                }
                for id in ["stable", "cleared", "active", ""] {
                    assert_eq!(views[id], ring.snapshot(id));
                }
                changes.sort();
                if stage == 0 {
                    assert!(states.is_empty());
                    // No await until the channel has wrapped. The clear for
                    // "cleared" is lost, the second clear is still queued.
                    ring.clear("cleared");
                    // A tool may have only desktop-local diagnostics. Neither
                    // its empty ring nor the observed tails can reveal a clear.
                    ring.clear("local-only");
                    ring.clear("local-only");
                    ring.clear("refilled");
                    ring.append_chunk("refilled", "stdout", "new\n");
                    assert!(events
                        .send(AppEvent::ExecutionStateChanged {
                            tool_id: "active".into(),
                            running: false,
                            exit_code: Some(0),
                            status: "completed".into(),
                        })
                        .is_ok());
                    let plugin_state = |busy| AppEvent::PluginStateChanged {
                        plugin: fastcmd_domain::PluginKind::Powershell,
                        busy,
                        status: if busy { "discovering" } else { "complete" }.into(),
                    };
                    assert!(events.send(plugin_state(false)).is_ok());
                    for _ in 0..8 {
                        ring.append_chunk("active", "stderr", "before\n");
                    }
                    ring.clear("active");
                    ring.append_chunk("active", "stdout", "a\nb\n");
                    // A successor in the retained queue must follow the
                    // recovered completion exactly once.
                    assert!(events.send(plugin_state(true)).is_ok());
                } else if stage == 1 {
                    assert_eq!(
                        states,
                        [("tool", false), ("plugin", false), ("plugin", true)]
                    );
                    assert_eq!(
                        changes,
                        [
                            ("", true),
                            ("active", true),
                            ("cleared", true),
                            ("local-only", true),
                            ("refilled", true),
                        ]
                        .map(|(id, reset)| (id.to_owned(), reset))
                    );
                    assert!(views["local-only"].is_empty());
                    assert_eq!(views["refilled"], ring.snapshot("refilled"));
                    // A second gap must not replay a previously observed clear.
                    for _ in 0..8 {
                        ring.append_chunk("active", "stdout", "after\n");
                    }
                } else if stage == 2 {
                    assert!(states.is_empty());
                    assert_eq!(changes, [(String::new(), true), ("active".into(), true)]);
                    ring.append_chunk("active", "stdout", "incremental\n");
                } else {
                    assert!(states.is_empty());
                    assert_eq!(changes, [(String::new(), false), ("active".into(), false)]);
                    break;
                }
                assert!(events.send(AppEvent::LauncherStateChanged).is_ok());
            }
        };
        tokio::select! {
            _ = bridge => panic!("bridge exited before the last event"),
            () = scenario => {},
            _ = tokio::time::sleep(Duration::from_secs(3)) => panic!("lost completion event"),
        }
    }

    #[test]
    fn merge_console_delta_preserves_tail_when_ring_full() {
        let capacity = 5;
        let ring = ConsoleRingBuffer::new(capacity);
        ring.append_chunk("test", "stdout", "1\n2\n3\n4\n5\n");
        let before = ring.snapshot("test");
        assert_eq!(texts(&before), ["1", "2", "3", "4", "5"]);

        let mut deltas = Vec::new();
        for text in ["A", "B"] {
            deltas.extend(test_deltas(ring.append_chunk(
                "test",
                "stdout",
                &format!("{text}\n"),
            )));
        }
        let merged = coalesce(deltas, capacity);
        let after = replay(before, &merged);
        assert_eq!(texts(&after), ["3", "4", "5", "A", "B"]);
        assert_eq!(after, ring.snapshot("test"));
    }

    #[test]
    fn merge_console_delta_coalesces_overflows_against_pre_batch_head() {
        let capacity = 5;
        let ring = ConsoleRingBuffer::new(capacity);
        ring.append_chunk("test", "stdout", "1\n2\n3\n4\n5\n");
        let before = ring.snapshot("test");

        let mut deltas = Vec::new();
        for text in ["A", "B", "C", "D", "E", "F", "G"] {
            deltas.extend(test_deltas(ring.append_chunk(
                "test",
                "stdout",
                &format!("{text}\n"),
            )));
        }
        let merged = coalesce(deltas, capacity);
        let after = replay(before, &merged);
        assert_eq!(texts(&after), ["C", "D", "E", "F", "G"]);
        assert_eq!(after, ring.snapshot("test"));
    }

    #[test]
    fn merge_console_delta_handles_partial_and_overflow() {
        let capacity = 5;
        let ring = ConsoleRingBuffer::new(capacity);
        let client = ring.snapshot("test");
        assert!(client.is_empty());

        let mut first_batch = Vec::new();
        for text in ["a", "b"] {
            first_batch.extend(test_deltas(ring.append_chunk(
                "test",
                "stdout",
                &format!("{text}\n"),
            )));
        }
        let first = replay(client, &coalesce(first_batch, capacity));
        assert_eq!(texts(&first), ["a", "b"]);

        let mut second_batch = Vec::new();
        for text in ["c", "d", "e", "f", "g"] {
            second_batch.extend(test_deltas(ring.append_chunk(
                "test",
                "stdout",
                &format!("{text}\n"),
            )));
        }
        let mut merged_second = coalesce(second_batch, capacity);
        let after = replay(first, &merged_second);
        assert_eq!(texts(&after), ["c", "d", "e", "f", "g"]);
        assert_eq!(after, ring.snapshot("test"));

        // A single delta whose `appended` is the whole capacity represents a
        // burst larger than the ring.
        let full = ConsoleRingBuffer::new(capacity);
        full.append_chunk("test", "stdout", "1\n2\n3\n4\n5\n");
        let before_burst = full.snapshot("test");
        let burst =
            test_deltas(full.append_chunk("test", "stdout", "X0\nX1\nX2\nX3\nX4\nX5\nX6\nX7\n"));
        assert_eq!(burst.len(), 1);
        assert_eq!(burst[0].appended.len(), capacity);
        merged_second = coalesce(burst, capacity);
        let after_burst = replay(before_burst, &merged_second);
        assert_eq!(texts(&after_burst), ["X3", "X4", "X5", "X6", "X7"]);
        assert_eq!(after_burst, full.snapshot("test"));

        // The same burst against an empty ring drops the head with trimmed_count == 0.
        let empty = ConsoleRingBuffer::new(capacity);
        let burst =
            test_deltas(empty.append_chunk("test", "stdout", "X0\nX1\nX2\nX3\nX4\nX5\nX6\nX7\n"));
        assert_eq!(burst.len(), 1);
        assert_eq!(burst[0].trimmed_count, 0);
        assert_eq!(burst[0].appended.len(), capacity);
        let after_empty = replay(Vec::new(), &coalesce(burst, capacity));
        assert_eq!(texts(&after_empty), ["X3", "X4", "X5", "X6", "X7"]);
        assert_eq!(after_empty, empty.snapshot("test"));
    }

    #[test]
    fn merge_console_delta_matches_snapshot_after_large_overflow() {
        let capacity = 10_000;
        let ring = ConsoleRingBuffer::new(capacity);
        let mut initial = String::new();
        for index in 0..capacity {
            initial.push_str(&format!("line-{index}\n"));
        }
        ring.append_chunk("test", "stdout", &initial);
        let before = ring.snapshot("test");
        assert_eq!(before.len(), capacity);
        assert_eq!(before[0].text, "line-0");
        assert_eq!(before[capacity - 1].text, "line-9999");

        let mut deltas = Vec::new();
        for index in capacity..capacity + 128 {
            deltas.extend(test_deltas(ring.append_chunk(
                "test",
                "stdout",
                &format!("line-{index}\n"),
            )));
        }
        let merged = coalesce(deltas, capacity);
        let after = replay(before, &merged);
        let snapshot = ring.snapshot("test");
        assert_eq!(after.len(), capacity);
        assert_eq!(after, snapshot);
        assert_eq!(after[0].text, "line-128");
        assert_eq!(after[capacity - 1].text, "line-10127");
        assert_eq!(
            after.iter().map(|line| line.seq).collect::<Vec<_>>(),
            snapshot.iter().map(|line| line.seq).collect::<Vec<_>>()
        );
    }

    #[test]
    fn stream_callbacks_use_null_for_empty_slices() {
        use std::cell::Cell;

        // Delivery is synchronous. Record results in the test's Cell so an
        // assertion failure never unwinds across an extern "C" boundary.
        extern "C" fn console(
            ctx: *mut c_void,
            id: *const c_char,
            id_len: usize,
            reset: i32,
            _: usize,
            lines: *const FastCmdConsoleLine,
            count: usize,
        ) {
            let valid = match (reset, count) {
                (1, 0) => lines.is_null(),
                (0, 1) => unsafe { lines.as_ref() }.is_some_and(|line| {
                    line.text.is_null()
                        && line.text_len == 0
                        && line.stream.is_null()
                        && line.stream_len == 0
                }),
                _ => false,
            };
            unsafe { &*ctx.cast::<Cell<bool>>() }.set(id.is_null() && id_len == 0 && valid);
        }
        extern "C" fn terminal(
            ctx: *mut c_void,
            id: *const c_char,
            id_len: usize,
            data: *const u8,
            len: usize,
        ) {
            unsafe { &*ctx.cast::<Cell<bool>>() }
                .set(id.is_null() && id_len == 0 && data.is_null() && len == 0);
        }
        extern "C" fn session(
            ctx: *mut c_void,
            id: *const c_char,
            id_len: usize,
            _: u64,
            data: *const u8,
            len: usize,
        ) {
            terminal(ctx, id, id_len, data, len);
        }

        let passed = Cell::new(false);
        let registry = Arc::new(StreamCallbackRegistry::new());
        registry.state.lock().callbacks = StreamCallbacks {
            console: Some(console),
            terminal: None,
            user_data: ptr::from_ref(&passed).cast_mut().cast(),
        };
        let ring = ConsoleRingBuffer::new(1);
        for delta in ring
            .append_chunk("", "", "\n")
            .into_iter()
            .chain([ring.clear("")])
        {
            deliver_console_delta(delta, &registry, None);
            assert!(passed.replace(false));
        }
        for cb in [
            TerminalCallback::Legacy(terminal),
            TerminalCallback::Session(session),
        ] {
            registry.state.lock().callbacks.terminal = Some(cb);
            deliver_terminal_data(String::new(), 1, String::new(), &registry, None);
            assert!(passed.replace(false));
        }
    }
}
