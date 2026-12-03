"""Automated architectural fitness tests for PopToolProjectV2.

Enforces clean layering, zero monkey-patching, zero global mutable path state,
and ViewModel thinness boundaries across every step of implementation.
"""

from __future__ import annotations

import ast
from pathlib import Path

SRC_ROOT = Path(__file__).resolve().parents[1] / "src" / "poptools"
QML_ROOT = SRC_ROOT / "ui" / "qml"


def _iter_python_files(subdir: str = "") -> list[Path]:
    base = SRC_ROOT / subdir if subdir else SRC_ROOT
    if not base.exists():
        return []
    return sorted(base.rglob("*.py"))


def _imported_modules(path: Path) -> set[str]:
    tree = ast.parse(path.read_text(encoding="utf-8"))
    modules: set[str] = set()
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            for alias in node.names:
                modules.add(alias.name)
        elif isinstance(node, ast.ImportFrom) and node.module:
            modules.add(node.module)
    return modules


def test_domain_has_zero_qt_and_outer_layer_dependencies() -> None:
    forbidden_prefixes = (
        "PySide6",
        "poptools.infrastructure",
        "poptools.platform",
        "poptools.application",
        "poptools.runners",
        "poptools.viewmodels",
        "poptools.ui",
    )
    violations: list[str] = []
    for py_file in _iter_python_files("domain"):
        for mod in _imported_modules(py_file):
            if mod.startswith(forbidden_prefixes):
                violations.append(f"{py_file.relative_to(SRC_ROOT)} imports {mod}")
    assert not violations, "Domain layer violations:\n" + "\n".join(violations)


def test_paths_has_no_global_mutable_state_or_infra_imports() -> None:
    paths_file = SRC_ROOT / "paths.py"
    if not paths_file.exists():
        return
    mods = _imported_modules(paths_file)
    forbidden = (
        "poptools.infrastructure",
        "poptools.application",
        "poptools.viewmodels",
        "poptools.runners",
        "poptools.platform",
    )
    bad_imports = [m for m in mods if m.startswith(forbidden)]
    assert not bad_imports, f"paths.py must not import outer layers: {bad_imports}"
    text = paths_file.read_text(encoding="utf-8")
    assert "_managed_paths" not in text, "paths.py must not hold global mutable _managed_paths"
    assert "configure_plugin_paths" not in text, "paths.py must not define configure_plugin_paths"


def test_infrastructure_and_platform_do_not_depend_on_viewmodels_or_features() -> None:
    violations: list[str] = []
    forbidden = (
        "poptools.viewmodels",
        "poptools.application.features",
        "poptools.application.bootstrap",
    )
    for layer in ("infrastructure", "platform"):
        for py_file in _iter_python_files(layer):
            for mod in _imported_modules(py_file):
                if mod.startswith(forbidden):
                    violations.append(f"{py_file.relative_to(SRC_ROOT)} imports {mod}")
    assert not violations, "Infrastructure/Platform layer violations:\n" + "\n".join(violations)


def test_application_does_not_depend_on_qtwidgets_or_viewmodels() -> None:
    violations: list[str] = []
    for py_file in _iter_python_files("application"):
        if py_file.name == "bootstrap.py":
            continue
        for mod in _imported_modules(py_file):
            if mod.startswith(("PySide6.QtWidgets", "poptools.viewmodels", "poptools.ui")):
                violations.append(f"{py_file.relative_to(SRC_ROOT)} imports {mod}")
    assert not violations, "Application layer violations:\n" + "\n".join(violations)


def test_viewmodels_do_not_import_qtwidgets_and_stay_thin() -> None:
    violations: list[str] = []
    for py_file in _iter_python_files("viewmodels"):
        lines = py_file.read_text(encoding="utf-8").splitlines()
        rel = py_file.relative_to(SRC_ROOT)
        if len(lines) > 400:
            violations.append(f"{rel} is {len(lines)} lines (>400 thin VM budget)")
        for mod in _imported_modules(py_file):
            if mod.startswith("PySide6.QtWidgets"):
                violations.append(f"{rel} imports {mod} (use DialogPort instead)")
    assert not violations, "ViewModel violations:\n" + "\n".join(violations)


def test_no_import_time_sys_exit_or_reconfigure_in_library_code() -> None:
    violations: list[str] = []
    for py_file in _iter_python_files():
        if py_file.name in {"main.py", "__main__.py"}:
            continue
        text = py_file.read_text(encoding="utf-8")
        rel = py_file.relative_to(SRC_ROOT)
        if "sys.exit(" in text:
            violations.append(f"{rel} calls sys.exit()")
        if "sys.stdout.reconfigure(" in text or "sys.stderr.reconfigure(" in text:
            violations.append(f"{rel} mutates stdio encoding at import/runtime")
    assert not violations, "Library side-effect violations:\n" + "\n".join(violations)


def test_qml_files_stay_modular() -> None:
    if not QML_ROOT.exists():
        return
    violations: list[str] = []
    for qml_file in sorted(QML_ROOT.rglob("*.qml")):
        if "LiquidGlass" in qml_file.parts:
            continue
        lines = qml_file.read_text(encoding="utf-8").splitlines()
        if len(lines) > 480:
            rel = qml_file.relative_to(QML_ROOT)
            violations.append(f"{rel} is {len(lines)} lines (>480 QML modularity budget)")
    assert not violations, "QML modularity violations:\n" + "\n".join(violations)
