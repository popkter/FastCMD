import json
from copy import deepcopy

import pytest
from pydantic import ValidationError

from poptools.domain.models.tool import (
    AndroidDeviceMode,
    ExecutorDefinition,
    ExecutorKind,
    ParameterDefinition,
    ParameterKind,
    ToolDefinition,
    ToolOrigin,
    ToolSection,
)


def tool_data(**overrides):
    return {
        "id": "custom.run_01-test",
        "title": "Run",
        "section": "custom",
        "executor": {"kind": "process", "command": "echo"},
        **overrides,
    }


@pytest.mark.parametrize(
    ("old_id", "section", "origin", "new_id", "new_section"),
    [
        ("online.colors", "online", "builtin", "preset.colors", ToolSection.PRESET),
        ("local.android.scrcpy", "local", None, "preset.android.scrcpy", ToolSection.PRESET),
        ("local.tool", "local", "builtin", "local.tool", ToolSection.PRESET),
        ("local.tool", "local", "override", "local.tool", ToolSection.CUSTOM),
        ("my.tool", "local", "custom", "my.tool", ToolSection.CUSTOM),
        ("online.colors", "preset", "override", "preset.colors", ToolSection.PRESET),
        ("custom.mine", "online", "custom", "custom.mine", ToolSection.PRESET),
    ],
)
def test_legacy_ids_and_sections_migrate_without_altering_input(
    old_id, section, origin, new_id, new_section
):
    data = tool_data(id=old_id, section=section)
    if origin is not None:
        data["origin"] = origin
    original = deepcopy(data)
    tool = ToolDefinition.model_validate(data)
    assert (tool.id, tool.section, tool.origin) == (
        new_id,
        new_section,
        ToolOrigin(origin or "builtin"),
    )
    assert data == original
    assert ToolDefinition.model_validate(tool.to_qml()) == tool


def test_qml_projection_preserves_nested_settings_and_uses_json_values():
    data = tool_data(
        schema_version=1,
        revision=3,
        origin="custom",
        description="描述",
        tags=["tag"],
        editable=False,
        enabled=False,
        executor={
            "kind": "python",
            "command": "script.py",
            "args": ["${mode}"],
            "env": {"MY_ARG": "test"},
            "cwd": "./work",
            "timeout_seconds": None,
            "encoding": "gbk",
            "requirements": ["example"],
            "android_device_mode": "use",
        },
        parameters=[
            {
                "id": "mode",
                "label": "模式",
                "kind": "radio",
                "required": True,
                "default": "2",
                "placeholder": "Select",
                "options": ["1", {"label": "Two", "value": "2"}],
            }
        ],
        presentation={
            "icon": "star",
            "order": 1,
            "confirm_before_run": True,
            "output_mode": "console",
        },
    )
    tool = ToolDefinition.model_validate(data)
    assert tool.executor.kind is ExecutorKind.PYTHON
    assert tool.executor.android_device_mode is AndroidDeviceMode.USE
    assert tool.parameters[0].kind is ParameterKind.RADIO
    qml = tool.to_qml()
    assert qml == data
    assert type(qml["executor"]["kind"]) is str
    assert ToolDefinition.model_validate_json(json.dumps(qml)) == tool


def test_defaults_and_collections_are_local_to_each_tool():
    first = ToolDefinition.model_validate(tool_data())
    second = ToolDefinition.model_validate(tool_data())
    first.tags.append("one")
    first.executor.env["test"] = "1"
    assert second.tags == [] and second.executor.env == {}
    assert second.executor.timeout_seconds == 300
    assert second.executor.android_device_mode is AndroidDeviceMode.AUTO
    assert second.origin is ToolOrigin.BUILTIN
    assert second.revision == 1
    assert second.presentation.icon == "terminal"
    assert second.editable and second.enabled


@pytest.mark.parametrize("tool_id", ["", "_a", "é", "..", "a/b", "a\nb", "a" * 201, [], 7])
def test_invalid_tool_ids_raise_model_validation_errors(tool_id):
    with pytest.raises(ValidationError):
        ToolDefinition.model_validate(tool_data(id=tool_id))


def test_tool_id_length_boundary():
    assert ToolDefinition.model_validate(tool_data(id="a" * 200)).id == "a" * 200


@pytest.mark.parametrize("kind", list(ExecutorKind))
def test_executor_kinds_allow_unlimited_timeout(kind):
    executor = ExecutorDefinition(kind=kind, command="", timeout_seconds=None)
    assert executor.kind is kind


@pytest.mark.parametrize(
    "updates",
    [
        {"section": "other"},
        {"revision": 0},
        {"unknown": True},
        {"executor": {"kind": "powershell", "command": "", "extra": 7}},
        {"executor": {"kind": "process", "command": "", "timeout_seconds": 0}},
        {"executor": {"kind": "process", "command": "", "timeout_seconds": 86401}},
        {"parameters": [{"id": "p", "label": "P", "unknown": True}]},
        {"parameters": [{"id": "p", "label": "P", "options": [{"label": "Only"}]}]},
        {"presentation": {"unknown": True}},
    ],
)
def test_invalid_tool_data_is_rejected(updates):
    with pytest.raises(ValidationError):
        ToolDefinition.model_validate(tool_data(**updates))


@pytest.mark.parametrize("parameter_id", ["", "_", "has space", "abc-def", "a.b", "a:b"])
def test_parameter_id_validation(parameter_id):
    with pytest.raises(ValidationError):
        ParameterDefinition(id=parameter_id, label="Test")


def test_parameter_id_allows_unicode_identifiers_and_underscores():
    assert ParameterDefinition(id="设备_2", label="Device").id == "设备_2"
