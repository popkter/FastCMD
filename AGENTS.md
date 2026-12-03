# PopToolProjectV2 (Rust + Tauri v2) Engineering & Architecture Rules

You are building **PopToolProjectV2** (`pops-workbench-v2`), a clean-sheet Rust + Tauri v2 rewrite of Pop's Workbench.
Read `docs/ARCHITECTURE.md` before writing any code.
The legacy Python/Qt reference codebase at `c:\Users\Guangyou.Yu\Documents\Code\PopToolProject` is **STRICTLY READ-ONLY** — consult it for domain semantics, edge cases, and legacy v1 config/tool migration compatibility, never modify it.

## Mandatory Architectural Constraints (Enforced by Cargo DAG + Architecture Fitness Tests)

1. **Strict Cargo Workspace Layering**:
   - `crates/poptools-domain`: Pure Rust domain crate (`serde`, `serde_json`, `regex`, `thiserror`, `uuid`, `chrono` only). **ZERO** async runtime (`tokio`), **ZERO** `tauri`, **ZERO** Win32/OS syscalls, **ZERO** global mutable state (`static mut` / global `OnceLock` path singletons).
   - `crates/poptools-platform`: OS platform abstraction (`windows` / `macos`). Depends ONLY on `poptools-domain`. Encapsulates Win32 `SetWinEventHook`, DWM backdrop/titlebar, process tree termination, and card window placement.
   - `crates/poptools-infra`: Technical adapters (atomic JSON storage, config/tool repositories, archive installer with zip-slip & SHA-256/512 verification, plugin service with cross-process locks, runtime environment, Python Doctor, portable PTY, ADB/scrcpy, FFmpeg video media/scrub/proxy, safe TLS Jira/Feishu clients, updater, theme catalog). Depends ONLY on `poptools-domain` + `poptools-platform`.
   - `crates/poptools-app`: Application use cases, coordinators (`ApplicationContainer`, `LifecycleManager`, `ResourceOccupationCoordinator`, `PresetRegistry`, `WorkspaceBackupService`, `ConsoleRingBuffer`, `ExecutionCoordinator`), and feature services (`scripts`, `terminal`, `video_preview`, `recording`, `jira_feishu`, `floating_launcher` with `LauncherStrategy`). Depends on `domain` + `platform` + `infra`. **ZERO** `tauri` imports.
   - `src-tauri`: Thin Tauri v2 desktop shell (`main.rs` <= 80 LOC, thin `#[tauri::command]` adapters delegating immediately to `poptools-app`, tray implementing `TrayCommandPort`, multi-window manager).
   - `frontend`: Modular React 19 + TypeScript + Vite UI. No monolithic components (> 450 LOC), typed IPC layer (`src/api/`), virtualized incremental `ConsolePanel`, lazy-loaded `PresetWorkspace` via `PresetRegistry`, strategy-based `FloatingLauncher`.

2. **Safety & Cleanliness Rules**:
   - **Zero** `std::process::exit()` inside library crates (`crates/*`).
   - **Zero** global mutable path singletons (`AppPaths` is immutable and injected explicitly).
   - **Safe TLS by default**: Jira/Feishu HTTP clients MUST enforce certificate verification by default; legacy/self-signed TLS is strictly opt-in per profile (`allow_legacy_tls: bool = false`).
   - **Bounded memory & O(Δ) console**: Console output uses a bounded ring buffer emitting incremental line deltas (`ConsoleDelta`) rather than re-sending 200KB strings.
   - **No monkey-patching / implicit callbacks**: Cross-cutting plugin mutation locks and resource occupation checks use explicit `ResourceGuard` trait objects registered in `ResourceOccupationCoordinator`.

3. **Quality Gate (Required on Every Step)**:
   - `cargo fmt --all -- --check`
   - `cargo clippy --workspace --all-targets -- -D warnings`
   - `cargo test --workspace`
   - (For frontend steps) `npm run typecheck`, `npm run test`, `npm run build`
   - Do NOT run `git commit` — leave changes uncommitted so the architect can review the diff.
