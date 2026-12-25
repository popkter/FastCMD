#pragma once

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct FastCmdHandle FastCmdHandle;
typedef struct FastCmdCancellation FastCmdCancellation;

/// Event callback invoked from Rust worker threads with a UTF-8 JSON object:
///   {"type": "<snake_case_event>", "payload": ...}
/// The pointer is valid only for the duration of the callback; copy immediately.
typedef void (*FastCmdEventCallback)(void *user_data, const char *event_json);

/// Console and terminal callbacks borrow all slices for the duration of the call.
/// Every zero-length slice has a NULL pointer, including empty text and IDs.
/// Read UTF-8 fields by their byte lengths. They may lack a trailing NUL.
typedef struct FastCmdConsoleLine {
    uint64_t seq;
    const char *text;
    size_t text_len;
    const char *stream;
    size_t stream_len;
} FastCmdConsoleLine;

/// Fast-path console delta callback (UTF-8 byte slices, no JSON).
typedef void (*FastCmdConsoleDeltaCallback)(
    void *user_data,
    const char *tool_id,
    size_t tool_id_len,
    int32_t reset,
    size_t trimmed_count,
    const FastCmdConsoleLine *lines,
    size_t line_count);

/// Fast-path terminal output callback (raw UTF-8 byte slice, no JSON).
typedef void (*FastCmdTerminalDataCallback)(
    void *user_data,
    const char *tab_id,
    size_t tab_id_len,
    const uint8_t *data,
    size_t data_len);

/// Generation changes on every restart of the same tab (see terminal_list_tabs).
typedef void (*FastCmdTerminalSessionCallback)(
    void *user_data,
    const char *tab_id,
    size_t tab_id_len,
    uint64_t generation,
    const uint8_t *data,
    size_t data_len);

/// Create and initialize the Rust ApplicationContainer + Tokio runtime.
/// `resources_dir` must be a UTF-8 path to the `resources/` directory.
/// `data_dir` may be NULL or empty to resolve the workspace from the process
/// environment (`FASTCMD_DATA_DIR` / `POPTOOLS_DATA_DIR` override, otherwise the
/// per-user local data directory), as implemented by `fastcmd-infra`'s
/// `resolve_app_paths_from_environment()`.
/// On failure, returns NULL and writes a heap-allocated UTF-8 error message to `*error_out`
/// (caller frees with `fastcmd_free_string`).
FastCmdHandle *fastcmd_create(
    const char *resources_dir,
    const char *data_dir,
    FastCmdEventCallback event_cb,
    void *user_data,
    char **error_out);

/// Execute a JSON RPC method synchronously (async Rust services are awaited on the
/// internal multi-threaded Tokio runtime; call from background threads for long operations).
/// Returns a heap-allocated UTF-8 JSON string:
///   {"ok": <json_value>}  or  {"error": {"code": "<str>", "message": "<str>"}}
/// Caller MUST free the returned string with `fastcmd_free_string`.
char *fastcmd_invoke(
    FastCmdHandle *handle,
    const char *method,
    const char *args_json);

/// Create one token per operation, before queueing it. Cancellation is sticky
/// and thread-safe, including before fastcmd_invoke_cancellable starts.
FastCmdCancellation *fastcmd_cancellation_create(void);
void fastcmd_cancellation_cancel(const FastCmdCancellation *token);
int32_t fastcmd_cancellation_is_cancelled(const FastCmdCancellation *token);
/// Free once all calls using this token have returned.
void fastcmd_cancellation_free(FastCmdCancellation *token);

/// Same response and ownership as fastcmd_invoke. update_download,
/// install_plugin and python_install_dependencies observe the supplied token.
/// NULL selects the ordinary fastcmd_invoke behavior.
char *fastcmd_invoke_cancellable(
    FastCmdHandle *handle,
    const char *method,
    const char *args_json,
    const FastCmdCancellation *token);

/// Register optional fast-path stream callbacks (coalesced: ~16 ms console
/// window, 4 ms terminal burst window with immediate idle passthrough).
/// Passing NULL clears a callback and falls back to `event_cb` JSON delivery.
/// Applies to handles created with or without `event_cb`.
///
/// Synchronous drain guarantee: `fastcmd_set_stream_callbacks` waits until any
/// currently executing stream callback returns before returning to the caller,
/// so the caller may safely release the previous `user_data` once it returns.
/// Reentrancy restriction: callers MUST NOT call `fastcmd_set_stream_callbacks`
/// from inside a stream callback if they rely on synchronous drain. If called
/// reentrantly on the active callback thread, the stored callbacks are updated
/// without self-deadlocking.
void fastcmd_set_stream_callbacks(
    FastCmdHandle *handle,
    FastCmdConsoleDeltaCallback console_cb,
    FastCmdTerminalDataCallback terminal_cb,
    void *user_data);

/// Replaces the same registration as fastcmd_set_stream_callbacks, including
/// its drain guarantee, with generation-aware terminal delivery.
void fastcmd_set_session_callbacks(
    FastCmdHandle *handle,
    FastCmdConsoleDeltaCallback console_cb,
    FastCmdTerminalSessionCallback terminal_cb,
    void *user_data);

/// Binary fast-path for VideoFrameCache lookup (PNG bytes) to avoid base64 overhead.
/// Returns 1 if found (allocating `*out_bytes` of `*out_len`, freed via `fastcmd_free_bytes`),
/// or 0 if not found.
int32_t fastcmd_video_get_frame(
    FastCmdHandle *handle,
    const char *frame_id,
    uint8_t **out_bytes,
    size_t *out_len,
    uint32_t *out_width,
    uint32_t *out_height);

typedef struct FastCmdFilmstripFrame {
    double time;
    uint8_t *bytes;
    size_t len;
} FastCmdFilmstripFrame;

/// Binary fast-path for filmstrip thumbnail generation (PNG bytes, no base64/JSON).
/// Requires a live handle and non-NULL `out_frames` and `out_count` even if count is 0.
/// Returns 1 on success and writes `*out_frames` and `*out_count` (caller frees with
/// `fastcmd_free_filmstrip`). If count is 0, `times` may be NULL and the output is NULL/0.
/// Returns 0 on failure and optionally writes a heap-allocated UTF-8 error message to
/// `*error_out` (caller frees with `fastcmd_free_string`).
int32_t fastcmd_video_request_filmstrip(
    FastCmdHandle *handle,
    const double *times,
    size_t count,
    uint32_t height,
    FastCmdFilmstripFrame **out_frames,
    size_t *out_count,
    char **error_out);

/// Free a filmstrip array allocated by `fastcmd_video_request_filmstrip`.
void fastcmd_free_filmstrip(FastCmdFilmstripFrame *frames, size_t count);

/// Signal active video jobs to stop and prevent new jobs on this handle.
/// Safe during outstanding invocations. Idempotent, NULL is a no-op. Does
/// not wait for cleanup. Drain calls before fastcmd_destroy as usual.
void fastcmd_video_request_shutdown(const FastCmdHandle *handle);

/// Ordered 4-phase lifecycle shutdown + runtime teardown and handle free.
void fastcmd_destroy(FastCmdHandle *handle);

/// Free any string returned by `fastcmd_create` (`error_out`) or `fastcmd_invoke`.
void fastcmd_free_string(char *ptr);

/// Free any byte buffer returned by `fastcmd_video_get_frame`.
void fastcmd_free_bytes(uint8_t *ptr, size_t len);

#ifdef __cplusplus
}
#endif
