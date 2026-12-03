from copy import deepcopy

import pytest
from pydantic import ValidationError

from poptools.domain.models.config import (
    AppConfigSchema,
    AppearanceConfig,
    ExecutionConfig,
    PendingUpdateRecord,
)
from poptools.domain.models.plugin import RuntimeSourceKind
from poptools.domain.models.terminal import TerminalGroupSpec, TerminalTabSpec


def pending_record() -> dict[str, object]:
    return {
        "version": " v2.1 ",
        "file_name": "Workbench Setup.exe",
        "size": 185,
        "sha256": "AB" * 32,
    }


def test_defaults_are_independent_and_round_trip_as_version_two() -> None:
    config = AppConfigSchema()
    assert config.schema_version == 2
    assert config.appearance.theme == "system"
    assert config.terminal.sidebar_width == 200
    assert config.floating_launcher.enabled
    assert config.execution.custom_script_concurrency == 2
    assert config.python.provider is config.powershell.provider is RuntimeSourceKind.MANAGED
    assert config.bash.provider is RuntimeSourceKind.AUTO
    assert config.android.adb_source == "bundled"
    assert config.update.pending_update is None
    assert AppConfigSchema.model_validate_json(config.model_dump_json()) == config
    config.custom_tools.order.append("local")
    assert AppConfigSchema().custom_tools.order == []


@pytest.mark.parametrize("versioned", [True, False])
def test_migrate_all_legacy_sections_and_leave_input_untouched(versioned: bool) -> None:
    old: dict[str, object] = {
        "app": {
            "language": "en-US",
            "last_section": "presets",
            "console_expanded": False,
            "user_guide_seen": True,
            "theme": "light",
            "theme_style": "my-Theme_3",
            "floating_launcher_enabled": False,
            "floating_launcher_style": "zio",
            "floating_launcher_position": {"screen": "DISPLAY1", "vertical_ratio": 0.8},
            "floating_dock_screen": "DISPLAY2",
            "terminal_enabled": True,
            "terminal_history_list_view_enabled": True,
            "terminal_tab_layout": "vertical",
            "terminal_sidebar_width": 180,
            "open_terminal_groups": [
                {
                    "title": "Build",
                    "color": "teal",
                    "tabs": [{"title": None, "directory": "D:/repo", "active": True}],
                }
            ],
            "skipped_update_version": " v2.0-rc1 ",
            "pending_update": pending_record(),
            "update_check_frequency": "never",
            "prerelease_updates_enabled": True,
            "last_update_check_at": 123,
            "last_auto_update_check_at": 111,
            "window_width": 400,
            "window_height": 300,
            "window_centered": True,
            "middle_panel_color": "gray",
        },
        "execution": {
            "max_parallel": 5,
            "custom_script_concurrency": 3,
            "default_timeout_seconds": 90,
            "confirm_untrusted_commands": False,
        },
        "python": {"provider": "custom", "custom_executable": "/python", "custom_version": "3.11"},
        "powershell": {"provider": "custom", "custom_executable": "/pwsh"},
        "bash": {"provider": "custom", "custom_executable": "/bash"},
        "android": {
            "selected_device": "USB",
            "preferred_device": "old",
            "tool_devices": {"one": "WiFi"},
            "adb_source": "local",
            "provider": "custom",
            "custom_executable": "/adb",
            "custom_scrcpy": "/scrcpy",
            "custom_version": "4.0",
        },
        "custom_tools": {
            "sort_mode": "usage",
            "order": ["second", "first"],
            "added_at": {"second": 2.5},
            "usage_count": {"first": 3},
            "recent_tools": ["first"],
        },
    }
    if versioned:
        old["schema_version"] = 1
    original = deepcopy(old)
    config = AppConfigSchema.model_validate(old)

    assert old == original
    assert config.appearance == AppearanceConfig(
        language="en-US",
        last_section="presets",
        console_expanded=False,
        user_guide_seen=True,
        theme="light",
        theme_style="my-Theme_3",
    )
    assert config.floating_launcher.model_dump() == {
        "enabled": False,
        "style": "zio",
        "dock_screen": "DISPLAY2",
        "position": {"screen": "DISPLAY1", "vertical_ratio": 0.8},
    }
    assert config.terminal.enabled and config.terminal.history_list_view_enabled
    assert config.terminal.tab_layout == "vertical" and config.terminal.sidebar_width == 180
    assert config.terminal.open_groups == [
        TerminalGroupSpec(
            title="Build", color="teal", tabs=[TerminalTabSpec(directory="D:/repo", active=True)]
        )
    ]
    assert config.update.skipped_update_version == "v2.0-rc1"
    assert config.update.prerelease_updates_enabled
    assert config.update.update_check_frequency == "never"
    assert config.update.last_update_check_at == 123
    assert config.update.last_auto_update_check_at == 111
    assert config.update.pending_update == PendingUpdateRecord.model_validate(pending_record())
    assert config.execution == ExecutionConfig(
        max_parallel=5,
        custom_script_concurrency=3,
        default_timeout_seconds=90,
        confirm_untrusted_commands=False,
    )
    assert config.python.custom_executable == "/python" and config.python.custom_version == "3.11"
    assert config.powershell.custom_executable == "/pwsh"
    assert config.bash.custom_executable == "/bash"
    assert config.android.model_dump(mode="json") == {
        "selected_device": "USB",
        "tool_devices": {"one": "WiFi"},
        "adb_source": "local",
        "provider": "custom",
        "custom_executable": "/adb",
        "custom_scrcpy": "/scrcpy",
        "custom_version": "4.0",
    }
    assert config.custom_tools.model_dump() == old["custom_tools"]
    persisted = config.model_dump_json()
    for key in ("window_width", "window_height", "window_centered", "middle_panel_color"):
        assert key not in persisted
    assert AppConfigSchema.model_validate_json(persisted) == config


@pytest.mark.parametrize("theme", ["decade", "zio"])
def test_legacy_theme_and_auto_check_schedule_migrations(theme: str) -> None:
    app = {"theme": theme, "theme_style": theme, "last_update_check_at": 12.5}
    config = AppConfigSchema.model_validate({"app": app, "android": {"preferred_device": "abc"}})
    assert config.appearance.theme == "dark"
    assert config.appearance.theme_style == "material3"
    assert config.floating_launcher.style == theme
    assert config.android.selected_device == "abc"
    assert config.update.last_auto_update_check_at == 12.5
    app["floating_launcher_style"] = "default"
    assert AppConfigSchema.model_validate({"app": app}).floating_launcher.style == "default"


@pytest.mark.parametrize(
    ("legacy", "total", "ordinary"),
    [
        (3, 3, 2),
        (54, 54, 5),
        (0, 2, 1),
        (120, 64, 5),
        (False, 3, 2),
        ("3", 3, 2),
    ],
)
def test_quota_uses_the_legacy_total_minus_the_reserved_slot(
    legacy: object, total: int, ordinary: int
) -> None:
    execution = AppConfigSchema.model_validate({"execution": {"max_parallel": legacy}}).execution
    assert execution.max_parallel == total
    assert execution.custom_script_concurrency == ordinary


def test_corrupt_legacy_preferences_recover_independently() -> None:
    config = AppConfigSchema.model_validate(
        {
            "schema_version": 1,
            "extra": {"some": "value"},
            "app": {
                "theme": "dark",
                "theme_style": "../../x",
                "floating_launcher_enabled": "no",
                "floating_launcher_position": {"screen": 4, "vertical_ratio": 2.5},
                "terminal_tab_layout": [],
                "terminal_sidebar_width": 1,
                "language": "de-DE",
                "last_update_check_at": float("nan"),
                "pending_update": {"file_name": "../escaped"},
                "update_check_frequency": "daily",
                "extra": "ignored",
                "open_terminal_groups": [
                    False,
                    {"tabs": []},
                    {
                        "color": "unrecognized",
                        "tabs": [
                            False,
                            {"active": True, "directory": "/ok", "title": 4},
                            {"active": 1, "title": "keep", "directory": "bad\x00dir"},
                        ],
                    },
                ],
            },
            "python": [],
            "bash": {"provider": "unknown"},
            "execution": {"max_parallel": 5, "custom_script_concurrency": True},
            "android": {"tool_devices": {"a": False, "b": "device", "c": ""}},
            "custom_tools": {
                "order": [1, "x", "y", "x"],
                "added_at": {"ok": 4.5, "bad": False},
                "usage_count": {"a": True, "b": 0, "c": -1},
                "recent_tools": [3, *list("abcdefghijk")],
            },
        }
    )
    assert config.appearance.theme == "dark" and config.appearance.language == "de-DE"
    assert config.appearance.theme_style == "material3"
    assert config.floating_launcher.enabled
    assert config.floating_launcher.position.vertical_ratio == 1
    assert config.floating_launcher.position.screen == ""
    assert config.terminal.tab_layout == "horizontal" and config.terminal.sidebar_width == 140
    assert config.terminal.open_groups == [
        TerminalGroupSpec(
            tabs=[TerminalTabSpec(active=True, directory="/ok"), TerminalTabSpec(title="keep")]
        )
    ]
    assert config.update.last_auto_update_check_at == 0 and config.update.pending_update is None
    assert config.update.update_check_frequency == "daily"
    assert config.python.provider is RuntimeSourceKind.MANAGED
    assert config.bash.provider is RuntimeSourceKind.AUTO
    assert config.execution.custom_script_concurrency == 4
    assert config.android.tool_devices == {"b": "device"}
    assert config.custom_tools.order == ["x", "y"] and config.custom_tools.added_at == {"ok": 4.5}
    assert config.custom_tools.usage_count == {"b": 0}
    assert config.custom_tools.recent_tools == list("abcdefghij")
    assert "extra" not in config.model_dump_json()


@pytest.mark.parametrize(
    ("key", "value"),
    [
        ("version", " "),
        ("version", 2),
        ("file_name", ""),
        ("file_name", "."),
        ("file_name", ".."),
        ("file_name", "../Setup.exe"),
        ("file_name", r"..\Setup.exe"),
        ("file_name", "C:setup.exe"),
        ("file_name", "\x00bad"),
        ("size", 0),
        ("size", -4),
        ("size", True),
        ("size", "4"),
        ("sha256", "z" * 64),
        ("sha256", "0" * 63),
    ],
)
def test_pending_update_rejects_invalid_records(key: str, value: object) -> None:
    raw = pending_record() | {key: value}
    with pytest.raises(ValidationError):
        PendingUpdateRecord.model_validate(raw)
    with pytest.raises(ValidationError):
        AppConfigSchema.model_validate({"schema_version": 2, "update": {"pending_update": raw}})


def test_pending_update_normalizes_version_and_checksum() -> None:
    raw = pending_record() | {"sha256": " " + "AB" * 32 + " "}
    record = PendingUpdateRecord.model_validate(raw)
    assert record.version == "v2.1"
    assert record.sha256 == "ab" * 32


@pytest.mark.parametrize(
    "raw",
    [
        [],
        {"schema_version": 3},
        {"schema_version": True},
        {"schema_version": None},
        {"schema_version": 2, "execution": {"max_parallel": True}},
        {"schema_version": 2, "update": {"last_update_check_at": float("inf")}},
        {"schema_version": 2, "floating_launcher": {"position": {"vertical_ratio": -1}}},
    ],
)
def test_malformed_or_unknown_v2_schema_raises_validation_error(raw: object) -> None:
    with pytest.raises(ValidationError):
        AppConfigSchema.model_validate(raw)


def test_unknown_v2_fields_are_ignored() -> None:
    config = AppConfigSchema.model_validate(
        {
            "schema_version": 2,
            "appearance": {"theme": "dark", "unknown": []},
            "other": "stale",
        }
    )
    assert config.appearance.theme == "dark"
    assert "unknown" not in config.model_dump_json()
    assert "other" not in config.model_dump()


def test_unversioned_v2_constructor_preserves_typed_sections() -> None:
    config = AppConfigSchema.model_validate(
        {
            "appearance": {"theme": "light"},
            "execution": {"max_parallel": 2},
        }
    )
    assert config.appearance.theme == "light"
    assert config.execution.max_parallel == 2


def test_explicit_version_wins_and_unversioned_app_identifies_v1() -> None:
    mixed = {"app": {"terminal_enabled": True}, "terminal": {"enabled": False}}
    assert AppConfigSchema.model_validate(mixed).terminal.enabled
    assert not AppConfigSchema.model_validate({"schema_version": 2, **mixed}).terminal.enabled
