# PopToolProjectV2 (Rust + Qt 6) Engineering & Architecture Rules

You are building **PopToolProjectV2** (`pops-workbench-v2`) with a Rust backend and a Qt 6 desktop interface.
Read `docs/ARCHITECTURE.md` before writing any code.
The legacy Python/Qt reference codebase at `c:\Users\Guangyou.Yu\Documents\Code\PopToolProject` is **STRICTLY READ-ONLY** — consult it for domain semantics, edge cases, and legacy v1 config/tool migration compatibility, never modify it.

## Mandatory Architectural Constraints (Enforced by Cargo DAG + Architecture Fitness Tests)

1. **Strict Cargo Workspace Layering**:
   - `crates/poptools-domain`: Pure Rust domain crate (`serde`, `serde_json`, `regex`, `thiserror`, `uuid`, `chrono` only). **ZERO** async runtime (`tokio`), **ZERO** UI dependencies, **ZERO** Win32/OS syscalls, **ZERO** global mutable state (`static mut` / global `OnceLock` path singletons).
   - `crates/poptools-platform`: OS platform abstraction (`windows` / `macos`). Depends ONLY on `poptools-domain`. Encapsulates Win32 `SetWinEventHook`, DWM backdrop/titlebar, process tree termination, and card window placement.
   - `crates/poptools-infra`: Technical adapters (atomic JSON storage, config/tool repositories, archive installer with zip-slip & SHA-256/512 verification, plugin service with cross-process locks, runtime environment, Python Doctor, portable PTY, ADB/scrcpy, FFmpeg video media/scrub/proxy, updater, theme catalog). Depends ONLY on `poptools-domain` + `poptools-platform`.
   - `crates/poptools-app`: Application use cases, coordinators (`ApplicationContainer`, `LifecycleManager`, `ResourceOccupationCoordinator`, `PresetRegistry`, `WorkspaceBackupService`, `ConsoleRingBuffer`, `ExecutionCoordinator`), and feature services (`scripts`, `terminal`, `video_preview`, `recording`, `floating_launcher` with `LauncherStrategy`). Depends on `domain` + `platform` + `infra`. Keep Qt types outside this crate.
   - `crates/poptools-ffi` exposes the Rust backend through the C ABI in `include/poptools_ffi.h`. Keep command arguments, results and event payloads consistent with the desktop controllers.
   - `qt-shell` owns the Qt 6 desktop UI. QML views bind to C++ controllers, which call Rust through `RustBridge`. Keep window, tray and rendering code in the shell.

2. **Safety & Cleanliness Rules**:
   - **Zero** `std::process::exit()` inside library crates (`crates/*`).
   - **Zero** global mutable path singletons (`AppPaths` is immutable and injected explicitly).
   - **Safe TLS by default**: All HTTP clients (updater, plugin downloads) MUST enforce standard TLS certificate verification (`rustls-tls`) by default.
   - **Bounded memory & O(Δ) console**: Console output uses a bounded ring buffer emitting incremental line deltas (`ConsoleDelta`) rather than re-sending 200KB strings.
   - **No monkey-patching / implicit callbacks**: Cross-cutting plugin mutation locks and resource occupation checks use explicit `ResourceGuard` trait objects registered in `ResourceOccupationCoordinator`.

3. **Quality Gate (Required on Every Step)**:
   - `cargo fmt --all -- --check`
   - `cargo clippy --workspace --all-targets -- -D warnings`
   - `cargo test --workspace`
   - For desktop or FFI changes, build `cargo build --release --locked -p poptools-ffi` and then `cmake --build qt-shell/build --target poptools_workbench`. See `docs/ARCHITECTURE.md` to configure a new build directory.
   - Do NOT run `git commit` — leave changes uncommitted so the architect can review the diff.
