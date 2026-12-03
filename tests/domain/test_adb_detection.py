import pytest

from poptools.domain.models.tool import (
    ExecutorDefinition,
    ExecutorKind,
    ParameterDefinition,
    ParameterKind,
    ToolDefinition,
    ToolSection,
)
from poptools.domain.policies.adb_detection import MAX_SCRIPT_BYTES, analyze_adb_usage


def make_tool(command, kind="powershell", **executor_options):
    return ToolDefinition(
        id="custom.adb",
        title="ADB",
        section=ToolSection.CUSTOM,
        executor=ExecutorDefinition(kind=kind, command=command, **executor_options),
    )


@pytest.mark.parametrize(
    ("kind", "source"),
    [
        ("powershell", "adb shell getprop"),
        ("powershell", '& "C:\\Program Files\\platform-tools\\adb.exe" shell getprop'),
        ("powershell", 'Write-Host "ready"; adb.exe shell getprop'),
        ("powershell", "if ($true) { adb shell getprop }"),
        ("powershell", "adb `\n shell getprop"),
        ("bash", "echo ready && /opt/android/adb shell getprop"),
        ("bash", "if true; then adb shell getprop; fi"),
        ("bash", "FOO=bar adb shell getprop"),
        ("batch", '@call "C:\\platform tools\\adb.exe" shell getprop'),
        ("batch", "@echo off\r\n@adb shell getprop"),
        ("batch", "adb ^\n shell getprop"),
        ("process", '"C:\\Program Files\\adb.exe" shell getprop'),
        ("python", 'import subprocess\nsubprocess.run(["adb", "shell", "getprop"])'),
        (
            "python",
            'from subprocess import check_output as run\ncmd = ["adb.exe", "shell"]\nrun(cmd)',
        ),
        ("python", 'import os\nos.system("adb shell getprop")'),
        ("python", 'import subprocess as sp\nsp.Popen(args="adb shell getprop")'),
    ],
)
def test_detects_real_calls(kind, source):
    result = analyze_adb_usage(make_tool(source, kind))
    assert result.uses_adb and result.needs_device


@pytest.mark.parametrize(
    ("kind", "source"),
    [
        ("powershell", '# adb shell\nWrite-Host "adb shell"'),
        ("powershell", '$my_adb = "adb"\nWrite-Output "adb; adb shell"'),
        ("powershell", "<# adb shell #>\nWrite-Output ready"),
        ("powershell", 'Write-Output ("adb")'),
        ("powershell", '$text = @"\nadb shell\n"@\nWrite-Output $text'),
        ("powershell", 'Write-Host "text `"; adb shell"'),
        ("powershell", '"adb"'),
        ("bash", r'echo "text \"; adb shell"'),
        ("bash", 'echo "adb shell"\n# adb shell'),
        ("batch", "@REM adb shell\n:: adb shell\necho adb"),
        ("python", '# adb shell\nprint("adb shell")'),
        ("python", 'adb = "adb shell"'),
        ("python", 'subprocess.run(["echo", "adb"])'),
        ("process", "my-adb.exe shell"),
        ("process", "echo adb"),
        ("bash", "cat <<EOF\nadb shell\nEOF"),
    ],
)
def test_ignores_comments_and_descriptive_text(kind, source):
    assert not analyze_adb_usage(make_tool(source, kind)).uses_adb


@pytest.mark.parametrize(
    "command",
    [
        "devices -l",
        "version",
        "help",
        "start-server",
        "kill-server",
        "connect 127.0.0.1:5555",
        "disconnect",
        "-H localhost -P 5037 devices",
    ],
)
def test_host_commands_need_no_device(command):
    result = analyze_adb_usage(make_tool("adb " + command))
    assert result.uses_adb and not result.needs_device


@pytest.mark.parametrize("option", ["-s serial1", "-d", "-e", "-t 1"])
def test_explicit_targets_are_preserved(option):
    result = analyze_adb_usage(make_tool(f"adb {option} shell getprop"))
    assert result.explicit_target and not result.needs_device
    mixed = analyze_adb_usage(make_tool(f"adb {option} shell getprop\nadb shell getprop"))
    assert mixed.explicit_target and mixed.needs_device


def test_process_args_are_analyzed():
    result = analyze_adb_usage(make_tool("adb", "process", args=["-s", "serial", "shell"]))
    assert result.explicit_target and not result.needs_device


def test_external_script_is_reread_and_failures_have_manual_fallback(tmp_path):
    path = tmp_path / "script.py"
    path.write_text('import subprocess\nsubprocess.run(["adb", "shell"])', encoding="utf-8")
    tool = make_tool("script.py", "python")

    def read_source(name):
        return (tmp_path / name).read_bytes()

    assert analyze_adb_usage(tool, read_source).needs_device
    path.write_text('print("adb")', encoding="utf-8")
    assert not analyze_adb_usage(tool, read_source).uses_adb
    path.unlink()
    assert "无法读取" in analyze_adb_usage(tool, read_source).reason


def test_declaration_modes():
    for mode, expected in [("auto", False), ("use", True), ("none", False)]:
        tool = make_tool("run_dynamic_command()", "python", android_device_mode=mode)
        assert analyze_adb_usage(tool).uses_adb == expected
    assert not analyze_adb_usage(make_tool("adb shell", android_device_mode="none")).uses_adb
    assert make_tool("echo hi").executor.android_device_mode == "auto"


def test_builtin_dispatcher_uses_per_action_requirements():
    tool = make_tool("dispatcher.py", "python", requirements=["adb"])
    tool.section = ToolSection.PRESET
    assert analyze_adb_usage(tool).uses_adb
    assert not analyze_adb_usage(tool).needs_device
    tool.executor.requirements.append("android_device")
    assert analyze_adb_usage(tool).needs_device


def test_dynamic_code_is_not_executed(tmp_path):
    marker = tmp_path / "never-created"
    tool = make_tool(f'open({str(marker)!r}, "w"); subprocess.run(get_command())', "python")
    assert not analyze_adb_usage(tool).uses_adb
    assert not marker.exists()


@pytest.mark.parametrize("kind", list(ExecutorKind))
def test_empty_commands_do_not_crash(kind):
    assert not analyze_adb_usage(make_tool("", kind)).uses_adb


@pytest.mark.parametrize("encoding", ["utf-8-sig", "gb18030"])
def test_external_command_dispatches_using_suffix_and_decodes_source(encoding):
    contents = '# 中文注释\nimport os\nos.system("adb shell getprop")'.encode(encoding)
    tool = make_tool('& "folder with spaces/my tool.py"', "powershell")

    def read_source(filename):
        assert filename == "folder with spaces/my tool.py"
        return contents

    assert analyze_adb_usage(tool, read_source).needs_device


def test_external_source_size_limit_and_decode_errors():
    tool = make_tool("script.sh")
    command = b"adb shell getprop\n"
    full = command.ljust(MAX_SCRIPT_BYTES, b" ")
    assert analyze_adb_usage(tool, lambda _: full).needs_device
    for content in [full + b" ", b"\xff", "中" * (MAX_SCRIPT_BYTES // 3 + 1)]:
        result = analyze_adb_usage(tool, lambda _, content=content: content)
        assert not result.uses_adb
        assert "无法读取" in result.reason


def test_device_parameter_is_authoritative_for_preset_dispatcher():
    tool = make_tool("shared.ps1")
    tool.section = ToolSection.PRESET
    tool.parameters.append(
        ParameterDefinition(id="serial", label="Device", kind=ParameterKind.ANDROID_DEVICE)
    )

    def must_skip_dispatcher(_):
        pytest.fail("A declared preset must use the requirements for its own action")

    assert analyze_adb_usage(tool, must_skip_dispatcher).needs_device


def test_declarations_override_an_unreadable_external_file():
    tool = make_tool("unreadable.py", requirements=["ADB"])

    def missing(_):
        raise FileNotFoundError

    result = analyze_adb_usage(tool, missing)
    assert result.uses_adb and not result.needs_device
    assert "依赖声明" in result.reason


@pytest.mark.parametrize(
    ("kind", "source"),
    [
        ("process", '"unterminated'),
        ("python", "def malformed("),
        ("python", "import subprocess\nsubprocess.run(get_command())"),
        ("powershell", "& $program shell getprop"),
    ],
)
def test_ambiguous_or_invalid_code_requires_manual_declaration(kind, source):
    assert not analyze_adb_usage(make_tool(source, kind)).uses_adb
