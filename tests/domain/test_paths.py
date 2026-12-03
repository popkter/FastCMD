from dataclasses import FrozenInstanceError
from pathlib import Path
from types import SimpleNamespace

import pytest

from poptools import paths
from poptools.paths import AppPaths


def test_workspace_paths_and_ensure(tmp_path):
    root = tmp_path / "nested" / "workbench"
    workspace = AppPaths(root)
    directory_names = {
        "data_dir": ".",
        "tools_dir": "tools",
        "custom_tools_dir": "tools/custom",
        "override_tools_dir": "tools/overrides",
        "scripts_dir": "scripts",
        "outputs_dir": "outputs",
        "backups_dir": "backups",
        "logs_dir": "logs",
        "jira_feishu_dir": "jira_feishu",
        "runtime_dir": "runtime",
        "python_dir": "python",
        "python_runtime_dir": "python/runtime",
        "python_venv_dir": "python/venv",
        "plugins_dir": "plugins",
        "updates_dir": "updates",
        "themes_dir": "themes",
        "video_cache_dir": "video-preview-cache",
    }
    for name, relative in directory_names.items():
        assert getattr(workspace, name) == root / relative
    assert workspace.config_file == root / "config.json"
    assert workspace.video_session_file == root / "video-preview.json"
    assert not root.exists()

    workspace.ensure()
    assert all((root / relative).is_dir() for relative in directory_names.values())
    assert not workspace.config_file.exists()
    assert not workspace.video_session_file.exists()

    workspace.config_file.write_text('{"custom": true}', encoding="utf-8")
    script = workspace.scripts_dir / "my_script.py"
    script.write_text("print(1)", encoding="utf-8")
    workspace.ensure()
    assert workspace.config_file.read_text(encoding="utf-8") == '{"custom": true}'
    assert script.read_text(encoding="utf-8") == "print(1)"


def test_workspace_value_is_immutable_and_each_root_is_independent(tmp_path):
    left, right = AppPaths(tmp_path / "one"), AppPaths(tmp_path / "two")
    assert left != right
    assert left == AppPaths(left.data_dir)
    with pytest.raises(FrozenInstanceError):
        left.data_dir = right.data_dir
    left.ensure()
    assert not right.data_dir.exists()


def test_ensure_preserves_file_that_blocks_a_required_directory(tmp_path):
    workspace = AppPaths(tmp_path)
    workspace.logs_dir.write_text("user content", encoding="utf-8")
    with pytest.raises(FileExistsError):
        workspace.ensure()
    assert workspace.logs_dir.read_text(encoding="utf-8") == "user content"


def test_data_directory_override_is_read_on_each_call(tmp_path, monkeypatch):
    for override in (tmp_path / "first", tmp_path / "another workspace"):
        monkeypatch.setenv("POPTOOLS_DATA_DIR", str(override))
        assert AppPaths.from_environment().data_dir == override
        assert not override.exists()


@pytest.mark.parametrize("override", [None, ""])
def test_empty_or_unset_override_uses_platform_user_data_root(tmp_path, monkeypatch, override):
    def platform_user_data(name, *, appauthor):
        assert (name, appauthor) == ("PopTools", False)
        return tmp_path / "system default"

    monkeypatch.setattr(paths, "user_data_path", platform_user_data)
    if override is None:
        monkeypatch.delenv("POPTOOLS_DATA_DIR", raising=False)
    else:
        monkeypatch.setenv("POPTOOLS_DATA_DIR", override)
    assert AppPaths.from_environment() == AppPaths(tmp_path / "system default")


@pytest.mark.parametrize(
    ("system", "machine", "expected"),
    [
        ("win32", "AMD64", "windows-x64"),
        ("win32", "ARM64", "windows-arm64"),
        ("win32", "aarch64", "windows-arm64"),
        ("darwin", "x86_64", "macos-x64"),
        ("darwin", "arm64", "macos-arm64"),
        ("darwin", "AARCH64", "macos-arm64"),
    ],
)
def test_supported_platform_keys(monkeypatch, system, machine, expected):
    monkeypatch.setattr(paths, "sys", SimpleNamespace(platform=system))
    monkeypatch.setattr(paths.platform, "machine", lambda: machine)
    assert paths.platform_key() == expected


def test_unsupported_platform_identifies_the_os_and_machine(monkeypatch):
    monkeypatch.setattr(paths, "sys", SimpleNamespace(platform="linux"))
    monkeypatch.setattr(paths.platform, "machine", lambda: "x86_64")
    with pytest.raises(RuntimeError, match="linux/x86_64"):
        paths.platform_key()


def test_tool_source_resolution_prefers_resources_and_preserves_absolute_paths(
    tmp_path, monkeypatch
):
    package = tmp_path / "poptools"
    monkeypatch.setattr(paths, "package_root", lambda: package)
    script = Path("tools") / "hello.ps1"
    packaged = package / "resources" / script
    fallback = package / script
    assert paths.resource_path("tools", "hello.ps1") == packaged
    assert paths.resolve_tool_source(str(script)) == fallback
    for file in (packaged, fallback):
        file.parent.mkdir(parents=True)
        file.touch()
    assert paths.resolve_tool_source(str(script)) == packaged
    external = tmp_path / "user scripts" / "other.ps1"
    assert paths.resolve_tool_source(str(external)) == external


@pytest.mark.parametrize("system", ["win32", "darwin"])
def test_development_package_and_runtime_paths(monkeypatch, system):
    monkeypatch.setattr(paths, "sys", SimpleNamespace(platform=system))
    package = Path(paths.__file__).resolve().parent
    assert paths.package_root() == package
    assert paths.installed_runtime_path("python", "bin") == package / "runtime" / "python" / "bin"


@pytest.mark.parametrize("system", ["win32", "darwin"])
def test_frozen_bundle_has_separate_resource_and_runtime_locations(tmp_path, monkeypatch, system):
    extracted = tmp_path / "_MEI123"
    install = tmp_path / "installed"
    executable = install / "Workbench.exe"
    monkeypatch.setattr(
        paths,
        "sys",
        SimpleNamespace(
            platform=system,
            frozen=True,
            executable=str(executable),
            _MEIPASS=str(extracted),
        ),
    )
    package = extracted / "poptools"
    assert paths.package_root() == package
    assert paths.resource_path("tools", "icon.png") == package / "resources" / "tools" / "icon.png"
    runtime_root = install if system == "win32" else package
    assert paths.installed_runtime_path("scrcpy") == runtime_root / "runtime" / "scrcpy"


def test_frozen_bundle_missing_extraction_root_falls_back_to_module(monkeypatch):
    monkeypatch.setattr(paths, "sys", SimpleNamespace(platform="darwin", frozen=True))
    assert paths.package_root() == Path(paths.__file__).resolve().parent
