# FastCmd v2 — Rust and Qt 6 Architecture

> **Version** `2.0.0-alpha.1` · **Stack** Rust (Cargo Workspace, Tokio, Serde, Portable-PTY, Reqwest), C++20, Qt 6 Quick/QML, libvterm
>
> **Target Platform**: Windows 10/11 x64 only

---

## 1. Architectural Vision

FastCmd v2 runs the Qt desktop shell and Rust application services in the same process. QML views use C++ controllers for user actions and state changes. The controllers call Rust services across a C ABI.

1. Cargo keeps application services independent of the desktop shell. The outermost Rust crate, `fastcmd-ffi`, exposes the application handle, commands and events to C++.
2. The Qt entry point constructs the controllers and exposes them to QML. Window management, system tray integration and single-instance activation live in the shell.
3. Services receive an immutable `AppPaths`. Plugin mutation locks and resource occupation checks go through `ResourceOccupationCoordinator` using registered `ResourceGuard` implementations. The `LifecycleManager` coordinates shutdown in four phases.
4. The console ring buffer publishes incremental line deltas. On Windows, the Rust platform layer tracks foreground changes with `SetWinEventHook(EVENT_SYSTEM_FOREGROUND)`.
5. `PresetRegistry` describes the built-in presets. The floating launcher uses `LauncherStrategy` implementations for the default edge drawer, Decade pack and ZIO dock. QML supplies the corresponding views.

---

## 2. Cargo Workspace and Desktop Shell

```text
FastCmd/
├── Cargo.toml                         # Workspace root
├── resources/                         # Read-only bundled icons, fonts, tools JSON, themes JSON, help guide
├── crates/
│   ├── fastcmd-domain/                # Pure Rust domain models, v1->v2 migrations, policies, traits
│   ├── fastcmd-platform/              # Windows OS abstractions: chrome, backdrop, foreground hook, process tree
│   ├── fastcmd-infra/                 # Atomic storage, legacy PopTools migration, repos, archive/plugin/runtime, PTY, ADB/scrcpy, FFmpeg video, updater, themes
│   ├── fastcmd-app/                   # ApplicationContainer, LifecycleManager, OccupationCoordinator, PresetRegistry, Execution & Feature Services
│   └── fastcmd-ffi/                   # C ABI, application handle, JSON command dispatch and event callbacks
└── qt-shell/
    ├── src/                          # Qt entry point, RustBridge, controllers and platform integration
    ├── qml/                          # Qt Quick application, views, dialogs and themes
    └── terminal/                     # Native Qt Quick terminal item and bundled libvterm
```

### Dependency DAG

```text
qt-shell/qml (Qt Quick views)
   │  QObject properties, invokable methods and signals
   ▼
qt-shell/src (C++ controllers and RustBridge)
   │  C ABI
   ▼
fastcmd-ffi (application handle, JSON RPC and event delivery)
   ├──► fastcmd-domain, fastcmd-platform, fastcmd-infra
   ▼
fastcmd-app (Use Cases, Coordinators, Feature Services)
   ├──► fastcmd-infra (Storage, Media, Runtime, PTY, Android, Updater)
   │       ├──► fastcmd-platform (Windows OS Adapters)
   │       └──► fastcmd-domain
   ├──► fastcmd-platform ──► fastcmd-domain
   └──► fastcmd-domain (Pure Models, Policies, Repository/Port Traits)
```

---

## 3. Core Subsystem Contracts

### 3.1 `fastcmd-domain`
- **`AppPaths`**: Immutable workspace layout (`data_dir`, `config_file`, `custom_tools_dir`, `override_tools_dir`, `scripts_dir`, `outputs_dir`, `backups_dir`, `logs_dir`, `runtime_dir`, `python_dir`, `plugins_dir`, `updates_dir`, `themes_dir`, `video_cache_dir`, `video_session_file`) + pure `ensure()`.
- **Models**:
  - `ToolDefinition`, `ExecutorKind` (`internal`, `process`, `python`, `powershell`, `bash`, `batch`, `url`), `ParameterDefinition` (11 kinds), `AndroidDeviceMode`, legacy v1 ID/section migration.
  - `AppConfigSchema` (v2): strongly-typed sections (`appearance`, `terminal`, `floating_launcher`, `execution`, `python`, `powershell`, `bash`, `android`, `update`, `custom_tools`) + transparent v1 `config.json` migration with per-field recovery for corrupt values.
  - `TerminalTabSpec`, `TerminalGroupSpec`, `PluginKind`, `PluginPackage`, `PluginInstallRecord`, `RuntimeSourceKind`.
- **Policies**:
  - `parameter_templates`: `${label}`, `${label:default}`, `${label:A=1|B=2}`, `${label@file}`, `${label@dir}`, `${label@secret}`, `Var`/`pVal` aliases, synchronize, validate, render, update default.
  - `adb_detection`: Non-executing static analyzer across PowerShell, Bash, Batch, and Python (using injected script reader callback).
  - `concurrency`: `ConcurrencyPolicy` (1–5 ordinary limit + reserved `scrcpy` slot + FIFO eviction victim selection).
- **Ports (Traits)**: `ToolRepository`, `ConfigRepository`, `ThemeCatalogPort`, `ResourceGuard`, `TrayCommandPort`.

### 3.2 `fastcmd-platform` & `fastcmd-infra`
- **Platform**: `PlatformIntegration` trait unifying `WindowChromeAdapter`, `DesktopBackdropAdapter`, `ForegroundMonitor` (`SetWinEventHook` on Windows), `ProcessTerminator` (process tree kill), `WindowPlacement` (edge drawer / decade pack / ZIO dock / card flight geometry).
- **Storage**: `AtomicJsonFile` (temp write + sync + atomic rename + timestamped corrupt backup), `legacy_migration` (first-run non-destructive copy from legacy `PopTools` data directory), `JsonConfigRepository` (file stat mtime/size cache), `JsonToolRepository` (corrupt file quarantine), `ToolRegistry`, `custom_tool_transfer` (`fastcmd.custom-script` v1 + legacy `poptools.custom-script` import compatibility).
- **Runtime & Plugins**: `ArchiveInstaller` (SHA-256/512 + zip-slip safe extraction), `PluginService` (cross-process lockfile + seed/migrate/recover/install/uninstall), `RuntimeEnvironment` (managed vs custom probe validation), `PythonEnvironment`, `PythonDoctor`, `BackgroundProcess`.
- **Terminal**: `PortablePtySession` (`portable-pty` wrapping Windows ConPTY) + `ManagedPowerShell`.
- **Android**: `AdbDeviceService` & `ScrcpyController` accepting explicit `RuntimeEnvironment`.
- **Media (Video Preview)**: `VideoEngine` wrapping `ffprobe`/`ffmpeg` for metadata probing, progressive scrub proxy generation, filmstrip thumbnails, frame extraction cache with byte budget. FFmpeg is a managed plugin: Bundled supplies a complete offline seed, while Clean and Portable install it on demand. An injected `MediaRuntimeResolver` resolves a complete executable pair from the active plugin installation. Rust probing, media RPCs, and Qt decoders share these absolute paths through `get_media_runtime`. Missing components fail the video operation with installation guidance without blocking application startup. Plugin installation, seed activation and removal use the same verified archives, transactional storage, cross-process mutation locks and resource guards as other managed plugins.
- **Desktop & Updating**: `ThemeCatalog` (builtin + user JSON themes, `material3` fallback), `ScreenColorPicker`, `AppUpdater` (GitHub Release API, SHA-256, `PendingUpdateStore`), structured `tracing` file logging.

### 3.3 `fastcmd-app`
- **`ApplicationContainer`**: Single composition root owning all long-lived services (`Arc<...>`).
- **`LifecycleManager`**: Deterministic 4-phase shutdown (`Ui` -> `Workloads` -> `Workers` -> `Infrastructure`).
- **`ResourceOccupationCoordinator`**: Central registry of `Arc<dyn ResourceGuard>` + per-plugin mutation lock.
- **`PresetRegistry`**: Declarative metadata registry for presets (`preset.video_preview`, `preset.android.recording`, `preset.android.scrcpy`, `preset.colors`).
- **`ConsoleRingBuffer`**: Bounded per-tool & global line ring buffer (e.g., 10,000 lines max) emitting O(Δ) `ConsoleDelta` events.
- **Feature Services**: `ScriptCatalogService`, `ExecutionCoordinator`, `TerminalSessionManager` (with OSC 7 CWD stream parser), `VideoPreviewService` (`PlaybackEngine` + `ScrubCoordinator` + `FilmstripService` + `PlaylistStore`), `AndroidRecordingService`, `FloatingLauncherService` (`LauncherStrategy` implementations), `WorkspaceBackupService`.

### 3.4 `fastcmd-ffi` and `qt-shell`

The FFI handle owns the Tokio runtime, `ApplicationContainer` and event subscription. `RustBridge` sends UTF-8 JSON requests through `fastcmd_invoke` and queues incoming application events onto the Qt thread. Video frame bytes use a separate FFI function. The public header defines ownership of returned strings and buffers. [C ABI](../crates/fastcmd-ffi/include/fastcmd_ffi.h) · [RPC contract](../qt-shell/RPC_CONTRACT.md)

`qt-shell/src/main.cpp` registers the native terminal item, installs the video image provider and exposes controllers to the QML engine before loading `qt-shell/qml/Main.qml`. QML implements the terminal, custom scripts, presets, settings, floating launcher and tool cards. [C++ controller interfaces](../qt-shell/CPP_INTERFACES.md)

## 4. Building the Windows desktop shell

Use an x64 Visual Studio developer shell with CMake 3.21+, Ninja and a compatible Qt 6 MSVC SDK. In the repository root, set `QTDIR` to the SDK prefix containing `lib/cmake/Qt6`, then run the following commands. An existing configured build directory can reuse its cached SDK path.

```powershell
cargo build --release --locked -p fastcmd-ffi
cmake -S qt-shell -B qt-shell/build -G Ninja -DCMAKE_BUILD_TYPE=Release "-DCMAKE_PREFIX_PATH=$env:QTDIR"
cmake --build qt-shell/build --target fastcmd
```

The Ninja target produces `qt-shell/build/fastcmd.exe`. The Windows distribution places `fastcmd_ffi.dll` from `target/release` alongside the executable and includes the Qt runtime libraries, plugins and QML modules. The shell locates the application's `qt-shell/qml/Main.qml` and `resources/` relative to the executable or its ancestors. [Build targets](../qt-shell/CMakeLists.txt) · [Startup](../qt-shell/src/main.cpp)

`packaging/build.ps1 -Edition All` builds a shared application stage without FFmpeg executables or archives. Clean and Portable use that stage and install plugins on demand. Bundled additionally includes all four managed plugin seeds: Python, PowerShell, Android and FFmpeg. `resources/vendor/ffmpeg-runtime.json` pins the official archive and component hashes. The complete upstream FFmpeg tree, including `bin/ffmpeg.exe`, `bin/ffprobe.exe` and `LICENSE`, is staged under `build/plugin-seeds/ffmpeg`; its sibling `ffmpeg-package.json` uses the standard `PluginPackage` fields plus `replace_managed`. Inno installs these as `plugins/ffmpeg/seed/runtime` and `plugins/ffmpeg/seed/package.json` in the user data directory. Startup consumes the seed through `PluginService`, preserving normal installation and removal semantics.

Development tests prepare a separate flattened media fixture under `build/media-runtime`. Packaging explicitly excludes stale `resources/ffmpeg` content and media archives from the shared application stage. Installer upgrades remove the former application-private `resources/ffmpeg` and `runtime/ffmpeg` directories and replace unconsumed Bundled seeds; active managed runtimes are preserved.

`packaging/test-media.ps1` runs the deployed desktop controllers with an isolated PATH and fresh user data. Clean and Portable exercise the missing-plugin error and a real installation from the separate verified test ZIP. Bundled uses the extracted installer seeds and verifies startup activation without downloading. Both paths cover managed executable resolution, metadata, decoded frames, playback, frame stepping, filmstrips, scrub proxies, PCM audio and plugin removal. `packaging/test-artifacts.ps1` verifies final artifact checksums, rejects media in the shared app payload, and requires all four complete seeds only in Bundled. Neither test requires a system FFmpeg installation or a physical audio device.

To verify all three final archives, run `packaging/test-artifacts.ps1 -Unpacker <compatible-innounp.exe> -TestExecutable qt-shell/build/controller_parity_test.exe`. It verifies the SHA-256 sidecars, extracts application files without running the installers, checks each edition, and runs the same isolated media checks. Per-artifact results and logs remain under `build/artifact-media-verification/`.
