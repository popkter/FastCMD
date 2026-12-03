import pytest

from poptools.domain.models.tool import ParameterDefinition, ParameterKind, ParameterOption
from poptools.domain.policies.parameter_templates import (
    extract_parameter_ids,
    render_template,
    strip_parameter_defaults,
    synchronize_parameters,
    update_parameter_default,
    validate_parameter_value,
)


@pytest.mark.parametrize(
    ("definition", "kind", "default"),
    [
        ("名称", "text", ""),
        ("名称:默认", "text", "默认"),
        ("name=one:two", "text", "one:two"),
        ("name@text:first=1|second=2", "text", "first=1|second=2"),
        ("lines@multiline:one\ntwo", "multiline", "one\ntwo"),
        ("count@integer:-003", "integer", "-003"),
        ("scale@number:+.5e2", "number", "+.5e2"),
        ("enabled@boolean", "boolean", False),
        ("enabled@boolean:TRUE", "boolean", True),
        ("env:开发=dev|生产=prod", "choice", "dev"),
        ("开发=dev|生产=prod", "choice", "dev"),
        ("env@choice:开发=dev", "choice", "dev"),
        ("env@radio:开发=dev|生产=prod", "radio", "dev"),
        ("path@file:C:\\work\\test.txt", "file", "C:\\work\\test.txt"),
        ("path@dir:./output", "directory", "./output"),
        ("token@secret", "secret", ""),
    ],
)
def test_current_and_legacy_template_grammar(definition, kind, default):
    template = "${" + definition + "}"
    (parameter,) = synchronize_parameters([template])
    assert parameter.kind is ParameterKind(kind)
    assert parameter.default == default
    assert parameter.required
    assert extract_parameter_ids([template]) == [parameter.id]
    expected = str(default).lower() if isinstance(default, bool) else default
    assert render_template(template, {}) == expected


@pytest.mark.parametrize("declaration", ["Var env:", "vAr env = ", "pVal env=", "\tPVAL env : "])
def test_alias_declarations_support_crlf_and_repeated_references(declaration):
    template = declaration + "${环境@radio: 本地 = dev | 生产 = prod }\r\necho ${env} ${env}"
    (parameter,) = synchronize_parameters([template])
    assert (parameter.id, parameter.label, parameter.kind) == ("env", "环境", ParameterKind.RADIO)
    assert parameter.options == [
        ParameterOption(label="本地", value="dev"),
        ParameterOption(label="生产", value="prod"),
    ]
    assert render_template(template, {}) == "echo dev dev"
    assert render_template(template, {"env": "prod"}) == "echo prod prod"


def test_synchronization_accepts_one_shot_iterables_and_resolves_late_definitions():
    first = "echo ${one} ${two} ${one}"
    second = "var two = ${开关@boolean:false}\n${one@integer:03} ${three}"
    assert extract_parameter_ids(iter([first, second])) == ["one", "two", "three"]
    parameters = synchronize_parameters(iter([first, second]))
    assert [(p.id, p.default) for p in parameters] == [("two", False), ("one", "03"), ("three", "")]


def test_only_standalone_declaration_lines_are_removed():
    template = "echo var x = ${text:kept}\nVar unused = ${label:removed}"
    assert render_template(template, {}) == "echo var x = kept\n"


def test_resynchronizing_preserves_metadata_and_replaces_stale_controls():
    old = ParameterDefinition(
        id="param",
        kind=ParameterKind.CHOICE,
        label="Saved",
        placeholder="hint",
        options=["old"],
        default="old",
        required=False,
    )
    removed = ParameterDefinition(id="unused", label="Unused")
    (parameter,) = synchronize_parameters(["${param:new}"], [removed, old])
    assert parameter.kind is ParameterKind.TEXT
    assert (parameter.default, parameter.options) == ("new", [])
    assert (parameter.required, parameter.label, parameter.placeholder) == (False, "Saved", "hint")
    assert old.default == "old" and old.options == ["old"]
    (declared,) = synchronize_parameters(["Var param=${新名称@file}\n${param}"], [old])
    assert declared.kind is ParameterKind.FILE and declared.label == "新名称"


def test_untyped_legacy_reference_retains_android_device_kind():
    old = ParameterDefinition(id="device", label="设备", kind=ParameterKind.ANDROID_DEVICE)
    (parameter,) = synchronize_parameters(["${device}"], [old])
    assert parameter.kind is ParameterKind.ANDROID_DEVICE
    (reset,) = synchronize_parameters(["${device@text}"], [old])
    assert reset.kind is ParameterKind.TEXT


def test_rendering_substitutes_literal_user_input_once_and_preserves_boolean_case():
    template = "${a} / ${n@boolean} / ${plain} / ${t@multiline}"
    values = {"a": "${n}", "n": "TRUE", "plain": True, "t": "line 1\nline 2"}
    assert render_template(template, values) == "${n} / true / True / line 1\nline 2"


@pytest.mark.parametrize(
    "definition",
    [
        "bad id",
        "__",
        "n@unknown",
        "n@android_device",
        "n@directory",
        "n@choice",
        "n@choice:a",
        "n@radio:a=",
        "n@choice:=1",
        "n@choice:a=1|a=2",
        "n@file:a=1|b=2",
        "n@dir:a=1|b=2",
        "n@boolean:0",
        "n@integer:1.0",
        "n@number:NaN",
    ],
)
def test_malformed_definitions_are_rejected(definition):
    with pytest.raises(ValueError):
        synchronize_parameters(["${" + definition + "}"])


@pytest.mark.parametrize(
    "template",
    [
        "${x@integer:3} ${x@number:3}",
        "${x:1} ${x:2}",
        "${x@choice:A=1|B=2} ${x@choice:A=1|C=2}",
        "var x = ${A}\npval x = ${B}",
        "var x=${数量@integer:1}\n${x@integer:2}",
    ],
)
def test_conflicting_definitions_are_rejected(template):
    with pytest.raises(ValueError):
        synchronize_parameters([template])


def test_identical_declarations_coalesce_and_accept_matching_inline_definition():
    template = "Var x = ${数量@integer:3}\npVal x: ${数量@integer:3}\necho ${x@integer:3}"
    assert len(synchronize_parameters([template])) == 1
    assert render_template(template, {}) == "echo 3"


@pytest.mark.parametrize(
    ("template", "expected"),
    [
        ("${x=old} ${x} ${y:other}", "${x:new} ${x} ${y:other}"),
        ("${x} ${x}", "${x:new} ${x:new}"),
        ("pVal x: ${标题@file:old}\r\n${x}", "pVal x: ${标题@file:new}\r\n${x}"),
        ("Var y=${x:other}\n${x}", "Var y=${x:other}\n${x:new}"),
    ],
)
def test_updating_defaults_only_changes_appropriate_definitions(template, expected):
    assert update_parameter_default(template, "x", "new") == expected
    cleared = update_parameter_default(expected, "x", "")
    assert {p.id: p.default for p in synchronize_parameters([cleared])}["x"] == ""


@pytest.mark.parametrize(
    ("template", "target", "value"),
    [
        ("${x}", "missing", "v"),
        ("${x}", "bad id", "v"),
        ("${x}", "x", "line1\nline2"),
        ("${x}", "x", "a{b}"),
        ("${x}", "x", "yes=1|no=0"),
        ("var x=${label}\n${x}", "x", "yes=1|no=0"),
        ("${x@radio:yes=1}", "x", "1"),
        ("var x=${label@choice:yes=1}", "x", "1"),
        ("${x@integer:03}", "x", ".5"),
    ],
)
def test_invalid_default_edits_are_rejected(template, target, value):
    with pytest.raises(ValueError):
        update_parameter_default(template, target, value)


def test_strip_defaults_preserves_types_declarations_and_options():
    template = (
        "Var token = ${令牌@secret:saved}\n"
        "${token} ${name=old} ${count@integer:03} ${env@choice:dev=D|prod=P} ${on=1|off=0}"
    )
    assert strip_parameter_defaults(template) == (
        "Var token = ${令牌@secret}\n"
        "${token} ${name} ${count@integer} ${env@choice:dev=D|prod=P} ${on=1|off=0}"
    )


@pytest.mark.parametrize(
    ("kind", "value", "expected"),
    [
        ("integer", "-003", "-003"),
        ("number", "+.5e-01", "+.5e-01"),
        ("number", "1.", "1."),
        ("boolean", None, False),
        ("boolean", "", False),
        ("boolean", True, True),
        ("boolean", "FaLSe", False),
        ("number", "", ""),
        ("text", None, None),
        ("choice", "one", "one"),
        ("radio", "two", "two"),
        ("secret", "a\nb", "a\nb"),
    ],
)
def test_value_validation_preserves_spelling_and_normalizes_booleans(kind, value, expected):
    parameter = ParameterDefinition(
        id="x", label="X", kind=kind, options=["one", ParameterOption(label="2", value="two")]
    )
    assert validate_parameter_value(parameter, value) == expected


@pytest.mark.parametrize(
    ("kind", "value"),
    [
        ("integer", True),
        ("integer", "2.3"),
        ("integer", "３"),
        ("number", "1_000"),
        ("number", "NaN"),
        ("number", "inf"),
        ("number", " 5"),
        ("boolean", 1),
        ("boolean", "no"),
        ("choice", "label"),
        ("radio", "missing"),
    ],
)
def test_invalid_runtime_values_are_rejected(kind, value):
    parameter = ParameterDefinition(
        id="x", label="X", kind=kind, options=[ParameterOption(label="label", value="value")]
    )
    with pytest.raises(ValueError):
        validate_parameter_value(parameter, value)
