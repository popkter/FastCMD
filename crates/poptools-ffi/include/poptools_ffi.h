#pragma once

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct PopToolsHandle PopToolsHandle;

/// Event callback invoked from Rust worker threads with a UTF-8 JSON object:
///   {"type": "<snake_case_event>", "payload": ...}
/// The pointer is valid only for the duration of the callback; copy immediately.
typedef void (*PopToolsEventCallback)(void *user_data, const char *event_json);

/// Create and initialize the Rust ApplicationContainer + Tokio runtime.
/// `resources_dir` must be a UTF-8 path to the `resources/` directory.
/// `data_dir` may be NULL or empty to use `AppPaths::from_environment()`.
/// On failure, returns NULL and writes a heap-allocated UTF-8 error message to `*error_out`
/// (caller frees with `poptools_free_string`).
PopToolsHandle *poptools_create(
    const char *resources_dir,
    const char *data_dir,
    PopToolsEventCallback event_cb,
    void *user_data,
    char **error_out);

/// Execute a JSON RPC method synchronously (async Rust services are awaited on the
/// internal multi-threaded Tokio runtime; call from background threads for long operations).
/// Returns a heap-allocated UTF-8 JSON string:
///   {"ok": <json_value>}  or  {"error": {"code": "<str>", "message": "<str>"}}
/// Caller MUST free the returned string with `poptools_free_string`.
char *poptools_invoke(
    PopToolsHandle *handle,
    const char *method,
    const char *args_json);

/// Binary fast-path for VideoFrameCache lookup (PNG bytes) to avoid base64 overhead.
/// Returns 1 if found (allocating `*out_bytes` of `*out_len`, freed via `poptools_free_bytes`),
/// or 0 if not found.
int32_t poptools_video_get_frame(
    PopToolsHandle *handle,
    const char *frame_id,
    uint8_t **out_bytes,
    size_t *out_len,
    uint32_t *out_width,
    uint32_t *out_height);

/// Ordered 4-phase lifecycle shutdown + runtime teardown and handle free.
void poptools_destroy(PopToolsHandle *handle);

/// Free any string returned by `poptools_create` (`error_out`) or `poptools_invoke`.
void poptools_free_string(char *ptr);

/// Free any byte buffer returned by `poptools_video_get_frame`.
void poptools_free_bytes(uint8_t *ptr, size_t len);

#ifdef __cplusplus
}
#endif
