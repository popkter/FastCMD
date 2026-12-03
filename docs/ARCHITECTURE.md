# Pop’s Workbench v2 — Rust + Tauri v2 Architecture Blueprint

> **Version**: `2.0.0-alpha.1` · **Stack**: Rust (Cargo Workspace, Tokio, Serde, Portable-PTY, Reqwest) + Tauri v2 + React 19 / TypeScript / Vite / xterm.js  
> **Target Platforms**: Windows 10/11 x64, macOS 12+ arm64/x64

---

## 1. Architectural Vision

Pop’s Workbench v2 replaces the monolithic Python/PySide6/QML v1 architecture with a **compile-time-enforced Clean Modular Monolith** built on a Rust Cargo Workspace and Tauri v2:

1. **Compile-Time Layer Isolation**: Cargo crate dependencies physically prevent `domain` from importing I/O/UI, `infra`/`platform` from depending on `app`/`tauri`, and `app` from coupling to Tauri window/WebView details.
2. **Elimination of God Controllers**: Every heavy v1 ViewModel (`VideoPreviewController` 1460 LOC, `DeveloperConsoleController` 1052 LOC, `AppController` 919 LOC, `FloatingLauncherController` 742 LOC) is decomposed into focused Rust application services + thin Tauri command adapters + modular React feature slices.
3. **Zero Global State & Zero Monkey-Patching**: Immutable `AppPaths` is constructed once and passed explicitly; plugin mutation locks and resource occupation checks go through `ResourceOccupationCoordinator` via explicit `ResourceGuard` trait registration; application teardown follows deterministic 4-phase `LifecycleManager`.
4. **High-Throughput O(Δ) Console & Event-Driven OS Hooks**: Bounded ring-buffer console emits incremental line deltas to a virtualized React console; Windows foreground tracking uses event-driven `SetWinEventHook(EVENT_SYSTEM_FOREGROUND)` rather than 250ms polling.
5. **Open/Closed Extensibility**: Preset tools register declaratively in `PresetRegistry` and lazy-load in the frontend; Floating Launcher morphologies (`default` edge drawer, `decade` mechanical pack, `zio` bottom dock) implement the `LauncherStrategy` trait and load dedicated frontend views.

---

## 2. Cargo Workspace & Frontend Layering

```text
PopToolProjectV2/
├── Cargo.toml                         # Workspace root
├── resources/                         # Read-only bundled icons, fonts, tools JSON, themes JSON, help guide
├── crates/
│   ├── poptools-domain/               # Pure Rust domain models, v1->v2 migrations, policies, traits
│   ├── poptools-platform/             # OS abstractions (Windows / macOS): chrome, backdrop, foreground hook, process tree
│   ├── poptools-infra/                # Atomic storage, repos, archive/plugin/runtime, PTY, ADB/scrcpy, FFmpeg video, Jira/Feishu, updater, themes
│   └── poptools-app/                  # ApplicationContainer, LifecycleManager, OccupationCoordinator, PresetRegistry, Execution & Feature Services
├── src-tauri/                         # Thin Tauri v2 desktop shell, tray, multi-window manager, typed IPC commands/events
└── frontend/                          # React 19 + TypeScript + Vite + xterm.js modular UI
```

### Dependency DAG

```text
frontend (React/TS)
   │  typed Tauri invoke / events
   ▼
src-tauri (Thin Tauri v2 Shell)
   ▼
poptools-app (Use Cases, Coordinators, Feature Services)
   ├──► poptools-infra (Storage, Media, Runtime, PTY, Android, Integrations, Updater)
   │       ├──► poptools-platform (Windows / macOS OS Adapters)
   │       └──► poptools-domain
   ├──► poptools-platform ──► poptools-domain
   └──► poptools-domain (Pure Models, Policies, Repository/Port Traits)
```

---

## 3. Core Subsystem Contracts

### 3.1 `poptools-domain`
- **`AppPaths`**: Immutable workspace layout (`data_dir`, `config_file`, `custom_tools_dir`, `override_tools_dir`, `scripts_dir`, `outputs_dir`, `backups_dir`, `logs_dir`, `jira_feishu_dir`, `runtime_dir`, `python_dir`, `plugins_dir`, `updates_dir`, `themes_dir`, `video_cache_dir`, `video_session_file`) + pure `ensure()`.
- **Models**:
  - `ToolDefinition`, `ExecutorKind` (`internal`, `process`, `python`, `powershell`, `bash`, `batch`, `url`), `ParameterDefinition` (11 kinds), `AndroidDeviceMode`, legacy v1 ID/section migration.
  - `AppConfigSchema` (v2): strongly-typed sections (`appearance`, `terminal`, `floating_launcher`, `execution`, `python`, `powershell`, `bash`, `android`, `update`, `custom_tools`) + transparent v1 `config.json` migration with per-field recovery for corrupt values.
  - `TerminalTabSpec`, `TerminalGroupSpec`, `PluginKind`, `PluginPackage`, `PluginInstallRecord`, `RuntimeSourceKind`.
- **Policies**:
  - `parameter_templates`: `${label}`, `${label:default}`, `${label:A=1|B=2}`, `${label@file}`, `${label@dir}`, `${label@secret}`, `Var`/`pVal` aliases, synchronize, validate, render, update default.
  - `adb_detection`: Non-executing static analyzer across PowerShell, Bash, Batch, and Python (using injected script reader callback).
  - `concurrency`: `ConcurrencyPolicy` (1–5 ordinary limit + reserved `scrcpy` slot + FIFO eviction victim selection).
- **Ports (Traits)**: `ToolRepository`, `ConfigRepository`, `ThemeCatalogPort`, `ResourceGuard`, `TrayCommandPort`.

### 3.2 `poptools-platform` & `poptools-infra`
- **Platform**: `PlatformIntegration` trait unifying `WindowChromeAdapter`, `DesktopBackdropAdapter`, `ForegroundMonitor` (`SetWinEventHook` on Windows), `ProcessTerminator` (process tree kill), `WindowPlacement` (edge drawer / decade pack / ZIO dock / card flight geometry).
- **Storage**: `AtomicJsonFile` (temp write + sync + atomic rename + timestamped corrupt backup), `JsonConfigRepository` (file stat mtime/size cache), `JsonToolRepository` (corrupt file quarantine), `ToolRegistry`, `custom_tool_transfer` (`poptools.custom-script` v1).
- **Runtime & Plugins**: `ArchiveInstaller` (SHA-256/512 + zip-slip safe extraction), `PluginService` (cross-process lockfile + seed/migrate/recover/install/uninstall), `RuntimeEnvironment` (managed vs custom probe validation), `PythonEnvironment`, `PythonDoctor`, `BackgroundProcess`.
- **Terminal**: `PortablePtySession` (`portable-pty` wrapping Windows ConPTY / macOS PTY) + `ManagedPowerShell`.
- **Android**: `AdbDeviceService` & `ScrcpyController` accepting explicit `RuntimeEnvironment`.
- **Media (Video Preview)**: `VideoEngine` wrapping `ffprobe`/`ffmpeg` (and optional native decode) for metadata probing, progressive scrub proxy generation, filmstrip thumbnails, frame extraction cache with byte budget.
- **Integrations**: Stateless `JiraClient` (TLS verified by default, explicit `allow_legacy_tls` per profile), `FeishuClient`, `JiraFeishuFormatter`, `JiraFeishuProfileStore`.
- **Desktop & Updating**: `ThemeCatalog` (builtin + user JSON themes, `material3` fallback), `ScreenColorPicker`, `AppUpdater` (GitHub Release API, SHA-256, `PendingUpdateStore`), structured `tracing` file logging.

### 3.3 `poptools-app`
- **`ApplicationContainer`**: Single composition root owning all long-lived services (`Arc<...>`).
- **`LifecycleManager`**: Deterministic 4-phase shutdown (`Ui` -> `Workloads` -> `Workers` -> `Infrastructure`).
- **`ResourceOccupationCoordinator`**: Central registry of `Arc<dyn ResourceGuard>` + per-plugin mutation lock.
- **`PresetRegistry`**: Declarative metadata registry for presets (`preset.video_preview`, `preset.android.recording`, `preset.android.scrcpy`, `preset.colors`, `preset.jira_feishu`).
- **`ConsoleRingBuffer`**: Bounded per-tool & global line ring buffer (e.g., 10,000 lines max) emitting O(Δ) `ConsoleDelta` events.
- **Feature Services**: `ScriptCatalogService`, `ExecutionCoordinator`, `TerminalSessionManager` (with OSC 7 CWD stream parser), `VideoPreviewService` (`PlaybackEngine` + `ScrubCoordinator` + `FilmstripService` + `PlaylistStore`), `AndroidRecordingService`, `JiraFeishuSyncService`, `FloatingLauncherService` (`LauncherStrategy` implementations), `WorkspaceBackupService`.

### 3.4 `src-tauri` & `frontend`
- **`src-tauri`**: Thin Tauri v2 shell exposing typed commands & events (`console://delta`, `terminal://data`, `execution://state`, `launcher://state`, `updater://state`, `video://frame`), system tray via `TrayCommandPort`, single-instance activation (`tauri-plugin-single-instance`), multi-window management (Main, Floating Launcher, Independent Script Cards).
- **`frontend`**: React 19 + TypeScript + Vite app featuring:
  - Dynamic JSON Theme Engine (`material3`, `winxp`, `mario`, `glass`) + LiquidGlass backdrop effects
  - Virtualized `ConsolePanel` consuming incremental `ConsoleDelta`
  - `xterm.js` multi-tab grouped Terminal with split `TerminalTabBar`
  - Custom Scripts Workbench + Parameter Form + Independent Tool Card view
  - Lazy-loaded `PresetWorkspace` (`React.lazy`) driven by `PresetRegistry`
  - Strategy-switched `FloatingLauncherHost` (`EdgeDrawerView`, `DecadePackView`, `ZioDockView`)
  - Settings, Runtime/Plugin Manager, Python Doctor, Update Dialog, Interactive User Guide
