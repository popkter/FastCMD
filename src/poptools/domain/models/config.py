"""Persisted application preferences and the migration from the v1 JSON layout."""

from __future__ import annotations

from typing import Annotated, Literal, TypeVar

from pydantic import (
    BaseModel,
    Field,
    OnErrorOmit,
    StrictBool,
    StrictFloat,
    StrictInt,
    StringConstraints,
    ValidationError,
    field_validator,
    model_validator,
)

from poptools.domain.models.plugin import RuntimeSourceKind
from poptools.domain.models.terminal import TerminalGroupSpec, TerminalTabSpec

Timestamp = Annotated[StrictFloat, Field(ge=0, allow_inf_nan=False)]
Count = Annotated[StrictInt, Field(ge=0)]
_Model = TypeVar("_Model", bound=BaseModel)


class FloatingPositionConfig(BaseModel):
    screen: str = ""
    vertical_ratio: Annotated[StrictFloat, Field(ge=0, le=1, allow_inf_nan=False)] = 0.5


class PendingUpdateRecord(BaseModel):
    version: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1)]
    file_name: str
    size: Annotated[StrictInt, Field(gt=0)]
    sha256: Annotated[str, StringConstraints(strip_whitespace=True, pattern=r"^[0-9a-fA-F]{64}$")]

    @field_validator("file_name")
    @classmethod
    def validate_file_name(cls, value: str) -> str:
        if (
            not value.strip()
            or value in (".", "..")
            or any(char in value for char in ("/", "\\", ":", "\x00"))
        ):
            raise ValueError("expected an update file name without a path")
        return value

    @field_validator("sha256")
    @classmethod
    def lowercase_checksum(cls, value: str) -> str:
        return value.lower()


class AppearanceConfig(BaseModel):
    theme: Literal["system", "light", "dark"] = "system"
    theme_style: Annotated[str, Field(pattern=r"^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$")] = "material3"
    language: str = "zh-CN"
    last_section: str = "custom"
    console_expanded: StrictBool = True
    user_guide_seen: StrictBool = False


class TerminalConfig(BaseModel):
    enabled: StrictBool = False
    history_list_view_enabled: StrictBool = False
    tab_layout: Literal["horizontal", "vertical"] = "horizontal"
    sidebar_width: Annotated[StrictInt, Field(ge=140, le=360)] = 200
    open_groups: list[TerminalGroupSpec] = Field(default_factory=list)


class FloatingLauncherConfig(BaseModel):
    enabled: StrictBool = True
    style: Literal["default", "decade", "zio"] = "default"
    position: FloatingPositionConfig = Field(default_factory=FloatingPositionConfig)
    dock_screen: str = ""


class ExecutionConfig(BaseModel):
    max_parallel: Annotated[StrictInt, Field(ge=2, le=64)] = 3
    custom_script_concurrency: Annotated[StrictInt, Field(ge=1, le=5)] = 2
    default_timeout_seconds: Count = 300
    confirm_untrusted_commands: StrictBool = True


class RuntimeSourceConfig(BaseModel):
    provider: RuntimeSourceKind = RuntimeSourceKind.MANAGED
    custom_executable: str | None = None
    custom_scrcpy: str | None = None
    custom_version: str = ""


class AndroidConfig(RuntimeSourceConfig):
    selected_device: str = ""
    adb_source: str = "bundled"
    tool_devices: dict[str, OnErrorOmit[Annotated[str, Field(min_length=1)]]] = Field(
        default_factory=dict
    )


class UpdateConfig(BaseModel):
    skipped_update_version: Annotated[str, StringConstraints(strip_whitespace=True)] = ""
    prerelease_updates_enabled: StrictBool = False
    last_update_check_at: Timestamp = 0.0
    last_auto_update_check_at: Timestamp = 0.0
    update_check_frequency: Literal["daily", "weekly", "never", "startup"] = "weekly"
    pending_update: PendingUpdateRecord | None = None


class CustomToolMetadataConfig(BaseModel):
    sort_mode: Literal["added_time", "name", "usage", "custom"] = "added_time"
    order: list[OnErrorOmit[str]] = Field(default_factory=list)
    added_at: dict[str, OnErrorOmit[Timestamp]] = Field(default_factory=dict)
    usage_count: dict[str, OnErrorOmit[Count]] = Field(default_factory=dict)
    recent_tools: list[OnErrorOmit[str]] = Field(default_factory=list)

    @field_validator("order")
    @classmethod
    def unique_order(cls, value: list[str]) -> list[str]:
        return list(dict.fromkeys(value))

    @field_validator("recent_tools")
    @classmethod
    def limit_history(cls, value: list[str]) -> list[str]:
        return value[:10]


def _mapping(value: object) -> dict[str, object]:
    if not isinstance(value, dict):
        return {}
    return {key: item for key, item in value.items() if isinstance(key, str)}


def _restore(defaults: _Model, value: object) -> _Model:
    """Recover individual corrupt legacy preferences without resetting their siblings."""
    fields = _mapping(value)
    model = type(defaults)
    baseline = defaults.model_dump()
    try:
        return model.model_validate(baseline | fields)
    except ValidationError as exc:
        for error in exc.errors():
            field = error["loc"][0]
            if isinstance(field, str):
                fields.pop(field, None)
        return model.model_validate(baseline | fields)


def _terminal_groups(value: object) -> list[TerminalGroupSpec]:
    groups = []
    for raw in value if isinstance(value, list) else []:
        if not isinstance(raw, dict) or not isinstance(raw.get("tabs"), list):
            continue
        tabs = [_restore(TerminalTabSpec(), tab) for tab in raw["tabs"] if isinstance(tab, dict)]
        if tabs:
            groups.append(_restore(TerminalGroupSpec(), {**raw, "tabs": tabs}))
    return groups


def _legacy_execution(value: object) -> ExecutionConfig:
    fields = _mapping(value)
    total = fields.get("max_parallel")
    total = total if type(total) is int else 3
    ordinary = fields.get("custom_script_concurrency")
    ordinary = ordinary if type(ordinary) is int else total - 1
    fields["max_parallel"] = min(64, max(2, total))
    fields["custom_script_concurrency"] = min(5, max(1, ordinary))
    return _restore(ExecutionConfig(), fields)


def _is_legacy_config(value: dict[str, object]) -> bool:
    if "schema_version" in value:
        version = value["schema_version"]
        return type(version) is int and version == 1
    if "app" in value:
        return True
    if any(key in value for key in ("appearance", "terminal", "floating_launcher", "update")):
        return False
    # A partial v1 file can consist solely of the old execution or Android preferences.
    execution = _mapping(value.get("execution"))
    return (
        "max_parallel" in execution and "custom_script_concurrency" not in execution
    ) or "preferred_device" in _mapping(value.get("android"))


class AppConfigSchema(BaseModel):
    schema_version: Annotated[int, Field(strict=True, ge=2, le=2)] = 2
    appearance: AppearanceConfig = Field(default_factory=AppearanceConfig)
    terminal: TerminalConfig = Field(default_factory=TerminalConfig)
    floating_launcher: FloatingLauncherConfig = Field(default_factory=FloatingLauncherConfig)
    execution: ExecutionConfig = Field(default_factory=ExecutionConfig)
    python: RuntimeSourceConfig = Field(default_factory=RuntimeSourceConfig)
    powershell: RuntimeSourceConfig = Field(default_factory=RuntimeSourceConfig)
    bash: RuntimeSourceConfig = Field(
        default_factory=lambda: RuntimeSourceConfig(provider=RuntimeSourceKind.AUTO)
    )
    android: AndroidConfig = Field(default_factory=AndroidConfig)
    update: UpdateConfig = Field(default_factory=UpdateConfig)
    custom_tools: CustomToolMetadataConfig = Field(default_factory=CustomToolMetadataConfig)

    @model_validator(mode="before")
    @classmethod
    def migrate_v1(cls, value: object) -> object:
        if not isinstance(value, dict) or not _is_legacy_config(value):
            return value

        app = _mapping(value.get("app"))
        floating = {
            key.removeprefix("floating_launcher_"): item
            for key, item in app.items()
            if key.startswith("floating_launcher_")
        }
        floating["dock_screen"] = app.get("floating_dock_screen", "")
        if app.get("theme") in ("decade", "zio"):
            floating.setdefault("style", app["theme"])
            app["theme"] = "dark"
        if app.get("theme_style") in ("decade", "zio"):
            app["theme_style"] = "material3"
        position = _mapping(floating.get("position"))
        ratio = position.get("vertical_ratio")
        if isinstance(ratio, (int, float)) and 1 < ratio < float("inf"):
            position["vertical_ratio"] = 1.0
        floating["position"] = _restore(FloatingPositionConfig(), position)

        terminal = {
            key.removeprefix("terminal_"): item
            for key, item in app.items()
            if key.startswith("terminal_")
        }
        width = terminal.get("sidebar_width")
        if type(width) is int:
            terminal["sidebar_width"] = min(360, max(140, width))
        terminal["open_groups"] = _terminal_groups(app.get("open_terminal_groups"))

        app.setdefault("last_auto_update_check_at", app.get("last_update_check_at", 0.0))
        android = _mapping(value.get("android"))
        android.setdefault("selected_device", android.get("preferred_device", ""))
        return {
            "schema_version": 2,
            "appearance": _restore(AppearanceConfig(), app),
            "terminal": _restore(TerminalConfig(), terminal),
            "floating_launcher": _restore(FloatingLauncherConfig(), floating),
            "execution": _legacy_execution(value.get("execution")),
            "android": _restore(AndroidConfig(), android),
            "python": _restore(RuntimeSourceConfig(), value.get("python")),
            "powershell": _restore(RuntimeSourceConfig(), value.get("powershell")),
            "bash": _restore(
                RuntimeSourceConfig(provider=RuntimeSourceKind.AUTO), value.get("bash")
            ),
            "update": _restore(UpdateConfig(), app),
            "custom_tools": _restore(CustomToolMetadataConfig(), value.get("custom_tools")),
        }
