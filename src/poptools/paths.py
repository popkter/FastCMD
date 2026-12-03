"""Locations for installed resources and a user's workspace."""

from __future__ import annotations

import os
import platform
import sys
from dataclasses import dataclass
from pathlib import Path

from platformdirs import user_data_path


def platform_key() -> str:
    machine = platform.machine().lower()
    architecture = "arm64" if machine in {"arm64", "aarch64"} else "x64"
    if sys.platform == "win32":
        return f"windows-{architecture}"
    if sys.platform == "darwin":
        return f"macos-{architecture}"
    raise RuntimeError(f"不支持的平台：{sys.platform}/{machine}")


def package_root() -> Path:
    if getattr(sys, "frozen", False) and hasattr(sys, "_MEIPASS"):
        return Path(sys._MEIPASS) / "poptools"
    return Path(__file__).resolve().parent


def resource_path(*parts: str) -> Path:
    return package_root().joinpath("resources", *parts)


def resolve_tool_source(source: str) -> Path:
    path = Path(source)
    if path.is_absolute():
        return path
    candidate = resource_path(source)
    return candidate if candidate.exists() else package_root() / source


def installed_runtime_path(*parts: str) -> Path:
    if getattr(sys, "frozen", False) and sys.platform == "win32":
        return Path(sys.executable).resolve().parent.joinpath("runtime", *parts)
    return package_root().joinpath("runtime", *parts)


@dataclass(frozen=True)
class AppPaths:
    data_dir: Path

    @classmethod
    def from_environment(cls) -> AppPaths:
        override = os.environ.get("POPTOOLS_DATA_DIR")
        return cls(Path(override) if override else user_data_path("PopTools", appauthor=False))

    @property
    def config_file(self) -> Path:
        return self.data_dir / "config.json"

    @property
    def tools_dir(self) -> Path:
        return self.data_dir / "tools"

    @property
    def custom_tools_dir(self) -> Path:
        return self.tools_dir / "custom"

    @property
    def override_tools_dir(self) -> Path:
        return self.tools_dir / "overrides"

    @property
    def scripts_dir(self) -> Path:
        return self.data_dir / "scripts"

    @property
    def outputs_dir(self) -> Path:
        return self.data_dir / "outputs"

    @property
    def backups_dir(self) -> Path:
        return self.data_dir / "backups"

    @property
    def logs_dir(self) -> Path:
        return self.data_dir / "logs"

    @property
    def jira_feishu_dir(self) -> Path:
        return self.data_dir / "jira_feishu"

    @property
    def runtime_dir(self) -> Path:
        return self.data_dir / "runtime"

    @property
    def python_dir(self) -> Path:
        return self.data_dir / "python"

    @property
    def python_runtime_dir(self) -> Path:
        return self.python_dir / "runtime"

    @property
    def python_venv_dir(self) -> Path:
        return self.python_dir / "venv"

    @property
    def plugins_dir(self) -> Path:
        return self.data_dir / "plugins"

    @property
    def updates_dir(self) -> Path:
        return self.data_dir / "updates"

    @property
    def themes_dir(self) -> Path:
        return self.data_dir / "themes"

    @property
    def video_cache_dir(self) -> Path:
        return self.data_dir / "video-preview-cache"

    @property
    def video_session_file(self) -> Path:
        return self.data_dir / "video-preview.json"

    def ensure(self) -> None:
        """Create workspace directories. Existing files and settings are preserved."""
        for directory in (
            self.custom_tools_dir,
            self.override_tools_dir,
            self.scripts_dir,
            self.outputs_dir,
            self.backups_dir,
            self.logs_dir,
            self.jira_feishu_dir,
            self.runtime_dir,
            self.python_runtime_dir,
            self.python_venv_dir,
            self.plugins_dir,
            self.updates_dir,
            self.themes_dir,
            self.video_cache_dir,
        ):
            directory.mkdir(parents=True, exist_ok=True)
