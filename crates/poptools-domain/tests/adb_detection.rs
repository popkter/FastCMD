use poptools_domain::models::tool::{
    AndroidDeviceMode, ParameterDefinition, ParameterKind, ToolDefinition, ToolSection,
};
use poptools_domain::policies::adb_detection::{analyze_adb_usage, AdbAnalysis};
use poptools_domain::DomainError;
use serde_json::json;

fn tool(kind: &str, command: &str) -> Result<ToolDefinition, DomainError> {
    ToolDefinition::from_json_value(json!({
        "id":"custom.adb", "section":"custom", "title":"ADB",
        "executor":{"kind":kind, "command":command}
    }))
}

fn analyze(kind: &str, command: &str) -> Result<AdbAnalysis, DomainError> {
    Ok(analyze_adb_usage(&tool(kind, command)?, &|_| None))
}

#[test]
fn recognizes_calls_at_command_boundaries() -> Result<(), DomainError> {
    for (kind, source) in [
        (
            "powershell",
            r#"& "C:\Program Files\platform-tools\adb.exe" shell getprop"#,
        ),
        ("powershell", "Write-Host 'ready'; if ($true) { adb shell }"),
        ("powershell", "adb \x60\r\n shell getprop"),
        (
            "bash",
            "echo ready && /opt/platform-tools/adb shell getprop",
        ),
        ("bash", "if true; then FOO=bar adb shell; fi"),
        ("bash", "adb -H ${server} shell getprop"),
        ("bash", "adb \\\n shell"),
        (
            "batch",
            r#"@call "C:\platform tools\adb.exe" shell getprop"#,
        ),
        ("batch", "@echo off\r\n@adb ^\r\n shell"),
        (
            "process",
            r#""C:\Program Files\platform-tools\adb.exe" shell getprop"#,
        ),
        (
            "python",
            "import subprocess\nsubprocess.run([\n 'adb', 'shell', 'getprop'\n])",
        ),
        (
            "python",
            "from subprocess import check_output as run\ncmd=['adb.exe', 'shell']\nrun(cmd)",
        ),
        ("python", "import os\nos.system('adb shell getprop')"),
        (
            "python",
            "import subprocess as sp\nsp.Popen(args='adb shell getprop')",
        ),
        (
            "python",
            "from os import system as launch\ns='adb shell'; launch(command=s)",
        ),
        (
            "python",
            "import subprocess as s\nexe=r'C:\\android\\ADB.EXE'\ns.call((exe, 'shell', variable))",
        ),
        (
            "python",
            "from subprocess import (Popen as launch, check_output)\nlaunch(['adb', 'shell'])",
        ),
    ] {
        let result = analyze(kind, source)?;
        assert!(
            result.uses_adb && result.needs_device && !result.explicit_target,
            "{kind}: {source}"
        );
    }
    Ok(())
}

#[test]
fn ignores_comments_strings_and_dynamic_programs() -> Result<(), DomainError> {
    for (kind, source) in [
        ("powershell", "# adb shell\nWrite-Host \"adb shell\""),
        ("powershell", "$name = 'adb'\nWrite-Output 'abc; adb shell'"),
        ("powershell", "<#\nadb shell\n#>\nWrite-Output ('adb')"),
        (
            "powershell",
            "$text = @\"\nadb shell\n\"@\nWrite-Output $text",
        ),
        ("powershell", "Write-Host \"text \x60\"; adb shell\""),
        ("bash", r#"echo "text \"; adb shell""#),
        ("bash", "echo 'adb shell'\n# adb shell"),
        ("bash", "cat <<-'EOF'\n\tadb shell\n\tEOF\necho ready"),
        ("bash", "echo ${adb}"),
        ("powershell", "Write-Host ready && \"adb\""),
        ("bash", "echo '<<EOF'\necho adb"),
        (
            "batch",
            "@REM description & adb shell\n:: adb shell\necho adb",
        ),
        (
            "python",
            "# subprocess.run(['adb', 'shell'])\nprint('adb shell')",
        ),
        (
            "python",
            "\"\"\"\nsubprocess.call(['adb', 'shell'])\n\"\"\"\nprint('adb shell')",
        ),
        ("python", "subprocess.run(['echo', 'adb'])"),
        (
            "python",
            "cmd = ['adb', 'shell']\ncmd = get_command()\nsubprocess.run(cmd)",
        ),
        ("python", "import subprocess as sp\nsp.run(get_command())"),
        ("python", "import subprocess as sp\nsp.run(f'adb {arg}')"),
        ("process", "my-adb.exe shell"),
        ("process", "echo adb shell"),
    ] {
        assert!(!analyze(kind, source)?.uses_adb, "{kind}: {source}");
    }
    Ok(())
}

#[test]
fn host_commands_targets_and_mixed_calls() -> Result<(), DomainError> {
    for command in [
        "devices -l",
        "version",
        "help",
        "start-server",
        "kill-server",
        "connect 127.0.0.1:5555",
        "disconnect",
        "-H localhost -P 5037 devices",
    ] {
        let result = analyze("powershell", &format!("adb {command}"))?;
        assert!(
            result.uses_adb && !result.needs_device && !result.explicit_target,
            "{command}"
        );
    }
    for options in ["-s serial1", "-t 1", "-d", "-e"] {
        let command = format!("adb {options} shell getprop");
        let result = analyze("bash", &command)?;
        assert!(
            result.uses_adb && result.explicit_target && !result.needs_device,
            "{command}"
        );
        let mixed = analyze("bash", &format!("{command}\nadb shell getprop"))?;
        assert!(mixed.explicit_target && mixed.needs_device, "{command}");
    }
    let mut process = tool("process", "adb")?;
    process.executor.args = ["-s", "serial", "shell"].map(str::to_owned).into();
    let targeted = analyze_adb_usage(&process, &|_| None);
    assert!(targeted.uses_adb && targeted.explicit_target && !targeted.needs_device);
    Ok(())
}

#[test]
fn only_the_entry_script_is_requested_each_time() -> Result<(), DomainError> {
    use std::cell::Cell;
    let tool = tool("powershell", r#"& "scripts/with spaces/entry.py" argument"#)?;
    let count = Cell::new(0);
    let read = |path: &str| {
        assert_eq!(path, "scripts/with spaces/entry.py");
        let n = count.get();
        count.set(n + 1);
        match n {
            0 => Some(
                "\u{feff}import helper\nimport subprocess\nsubprocess.run(['adb','shell'])".into(),
            ),
            1 => Some("import helper\nprint('adb')".into()),
            _ => None,
        }
    };
    assert!(analyze_adb_usage(&tool, &read).needs_device);
    assert!(!analyze_adb_usage(&tool, &read).uses_adb);
    let missing = analyze_adb_usage(&tool, &read);
    assert!(!missing.uses_adb && missing.reason.contains("无法读取"));
    assert_eq!(count.get(), 3);
    Ok(())
}

#[test]
fn manual_modes_and_preset_declarations_take_precedence() -> Result<(), DomainError> {
    let mut tool = tool("python", "dispatcher.py")?;
    let must_skip = |_: &str| panic!("a definitive declaration should skip reading the dispatcher");
    tool.executor.android_device_mode = AndroidDeviceMode::Use;
    assert!(analyze_adb_usage(&tool, &must_skip).needs_device);
    tool.executor.android_device_mode = AndroidDeviceMode::None;
    assert!(!analyze_adb_usage(&tool, &must_skip).uses_adb);
    tool.executor.android_device_mode = AndroidDeviceMode::Auto;
    tool.section = ToolSection::Preset;
    tool.executor.requirements.push("ADB".into());
    let host = analyze_adb_usage(&tool, &must_skip);
    assert!(host.uses_adb && !host.needs_device);
    tool.executor.requirements.clear();
    let mut device = ParameterDefinition::new("device", "Device");
    device.kind = ParameterKind::AndroidDevice;
    tool.parameters.push(device);
    assert!(analyze_adb_usage(&tool, &must_skip).needs_device);
    tool.section = ToolSection::Custom;
    tool.executor.command = "subprocess.run(['adb','devices'])".into();
    assert!(analyze_adb_usage(&tool, &must_skip).needs_device);
    Ok(())
}

#[test]
fn resumes_after_here_documents_and_handles_empty_sources() -> Result<(), DomainError> {
    let bash = analyze(
        "bash",
        "cat <<A <<'B'\nadb shell\nA\nadb shell\nB\nadb devices",
    )?;
    assert!(bash.uses_adb && !bash.needs_device);
    let ps = analyze("powershell", "$msg = @'\nadb shell\n'@\nadb devices")?;
    assert!(ps.uses_adb && !ps.needs_device);
    for kind in [
        "internal",
        "process",
        "python",
        "powershell",
        "bash",
        "batch",
        "url",
    ] {
        assert!(!analyze(kind, "")?.uses_adb);
    }
    Ok(())
}
