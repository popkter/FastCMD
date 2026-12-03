"""Persistence and theme discovery contracts used by the workbench."""

from typing import Protocol, runtime_checkable

from poptools.domain.models.config import AppConfigSchema
from poptools.domain.models.tool import ToolDefinition


@runtime_checkable
class ToolRepository(Protocol):
    """User-owned tools and overrides for built-in definitions."""

    def list_tools(self) -> list[ToolDefinition]: ...

    def save_tool(self, tool: ToolDefinition) -> None: ...

    def remove_override(self, tool_id: str) -> bool: ...

    def delete_tool(self, tool_id: str) -> bool: ...


@runtime_checkable
class ConfigRepository(Protocol):
    def load_config(self) -> AppConfigSchema: ...

    def save_config(self, value: AppConfigSchema) -> None: ...


@runtime_checkable
class ThemeCatalogPort(Protocol):
    def refresh(self) -> bool: ...

    def theme_items(self) -> list[dict[str, str]]: ...

    def contains(self, theme_id: str) -> bool: ...

    def config_json(self, theme_id: str) -> str: ...

    def resolve(self, theme_id: str) -> str: ...
