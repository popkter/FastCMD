# PopToolProjectV2 Engineering & Architecture Rules

You are building **PopToolProjectV2** (`pops-workbench-v2`), a clean-sheet v2.0 architectural rewrite of Pop's Workbench.
Read `docs/ARCHITECTURE.md` before writing any code. Reference implementation (read-only! NEVER modify it) lives at `c:\Users\Guangyou.Yu\Documents\Code\PopToolProject`.

## Mandatory Architectural Constraints (Enforced by `tests/test_architecture_rules.py`)

1. **Strict Layering**:
   - `src/poptools/domain/`: Pure Python + Pydantic ONLY. **Zero** imports from `PySide6`, `infrastructure`, `platform`, `application`, `runners`, `viewmodels`, `ui`.
   - `src/poptools/paths.py`: Pure immutable `AppPaths` and resource path helpers ONLY. **Zero** module-level mutable global state (`_managed_paths` is forbidden) and **zero** imports from `infrastructure`, `application`, `viewmodels`, `runners`, `platform`.
   - `src/poptools/application/`: Use cases, feature services, coordinators, ports (`Protocol`). **Zero** imports from `PySide6.QtWidgets`, `viewmodels`, or concrete `ui` modules.
   - `src/poptools/infrastructure/` and `src/poptools/platform/`: Technical adapters & OS integrations. **Zero** imports from `viewmodels` or concrete `application.features` (may import `domain` and `application.ports` / `platform.base`).
   - `src/poptools/viewmodels/`: Thin Qt/QML adapters (target <= 350 lines per file, <= 35 methods per class). **Zero** imports from `PySide6.QtWidgets` (no `QFileDialog` in ViewModels — inject `DialogPort`). **Zero** circular VM-to-VM imports.
   - `src/poptools/main.py`: Thin entry point (<= 150 lines) delegating composition to `application/bootstrap.py` (`ApplicationContainer`) and shutdown to `LifecycleManager`.
2. **Zero Monkey-Patching**: Never attach dynamic attributes/lambdas onto objects in `bootstrap.py`. Use `ResourceOccupationCoordinator` and explicit `Protocol` ports.
3. **Zero Global Side Effects / Safe TLS**: Never run `sys.stdout.reconfigure()`, `urllib3.disable_warnings()`, or `sys.exit()` at import time or inside library modules. TLS verification must default to enabled (`verify=True`), with legacy TLS/skip-verify only as explicit opt-in per profile.
4. **Console Incremental Rendering**: Use `ConsoleLineModel` (`QAbstractListModel` ring buffer) + virtualized `ListView` in `ConsolePanel.qml` instead of binding full 200KB strings to `TextArea.text`.
5. **QML Modularity & Typing**:
   - No monolithic QML files (> 450 lines).
   - Register backend ViewModels via `qmlRegisterSingletonInstance("PopTools.Backend", 1, 0, ...)` (plus minimal compatibility if needed).
   - Lazy-load preset workspaces via `PresetRegistry` + `Loader` instead of eager `StackLayout`.
6. **Code Quality**:
   - Every step must pass `pytest`, `ruff check src tests`, and `mypy src/poptools` (using the Python 3.11 environment at `c:\Users\Guangyou.Yu\Documents\Code\PopToolProject\.venv\Scripts\python.exe` or local `.venv`).
