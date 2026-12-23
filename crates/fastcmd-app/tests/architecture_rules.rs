//! Architectural fitness tests for the Rust services behind the Qt shell.
//!
//! Check dependency direction, library error handling and immutable paths.

use std::path::{Path, PathBuf};
use std::{fs, io};

fn workspace_root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../..")
}

fn collect_rs_files(dir: &Path) -> Vec<PathBuf> {
    let mut files = Vec::new();
    if !dir.exists() {
        return files;
    }
    let mut stack = vec![dir.to_path_buf()];
    while let Some(current) = stack.pop() {
        let Ok(entries) = fs::read_dir(&current) else {
            continue;
        };
        for entry in entries.flatten() {
            let path = entry.path();
            if path.is_dir() {
                stack.push(path);
            } else if path.extension().and_then(|e| e.to_str()) == Some("rs") {
                files.push(path);
            }
        }
    }
    files.sort();
    files
}

#[test]
fn domain_crate_has_zero_runtime_or_outer_dependencies() -> io::Result<()> {
    let manifest = fs::read_to_string(workspace_root().join("crates/fastcmd-domain/Cargo.toml"))?;
    let forbidden = [
        "tokio",
        "reqwest",
        "portable-pty",
        "windows",
        "fastcmd-platform",
        "fastcmd-infra",
        "fastcmd-app",
        "fastcmd-ffi",
    ];
    for dep in forbidden {
        assert!(
            !manifest.contains(dep),
            "fastcmd-domain Cargo.toml must not depend on `{dep}`"
        );
    }
    Ok(())
}

#[test]
fn domain_dependencies_are_pure_implementation_crates() -> io::Result<()> {
    let manifest = fs::read_to_string(workspace_root().join("crates/fastcmd-domain/Cargo.toml"))?;
    let whitelist = [
        "serde",
        "serde_json",
        "regex",
        "thiserror",
        "uuid",
        "chrono",
    ];
    let mut in_dependencies = false;
    for line in manifest.lines() {
        let line = line.trim();
        if line.starts_with('[') && line.ends_with(']') {
            // The plain `[dependencies]` table and target-specific dependency
            // tables (`[target.'cfg(...)'.dependencies]`) both count; otherwise a
            // future dependency could bypass the whitelist through a target
            // section. dev-dependencies, build-dependencies and other tables
            // stay out of scope here.
            let dev_or_build =
                line.contains("dev-dependencies") || line.contains("build-dependencies");
            let dependencies_table = line == "[dependencies]"
                || (line.starts_with("[target.") && line.ends_with(".dependencies]"));
            in_dependencies = dependencies_table && !dev_or_build;
            continue;
        }
        if !in_dependencies || line.is_empty() || line.starts_with('#') {
            continue;
        }
        // Split on every byte that can follow a dependency key: whitespace,
        // `=`/`{`/`(` for inline tables, and `.` for `name.workspace` syntax.
        // Crate names themselves contain only letters, digits, `-` and `_`.
        let name = line
            .split([' ', '=', '{', '(', '[', ',', '.'])
            .next()
            .unwrap_or_default()
            .trim_matches('"');
        assert!(
            whitelist.contains(&name),
            "fastcmd-domain dependency `{name}` is outside the pure-domain whitelist {whitelist:?}"
        );
    }
    Ok(())
}

#[test]
fn domain_sources_have_no_filesystem_or_runtime_environment_access() -> io::Result<()> {
    // Compile-time constants such as `env::consts::OS` stay allowed; anything
    // that touches the filesystem, spawns processes, reads the environment at
    // runtime or reaches into native code is forbidden in the domain.
    let forbidden = [
        "std::fs",
        "fs::",
        "std::process",
        "process::Command",
        "env::var",
        "env::var_os",
        "env::vars",
        "env::current_dir",
        "env::temp_dir",
        "env::set_var",
        "directories::",
        "extern \"system\"",
        "extern \"C\"",
        "windows_sys",
    ];
    for file in collect_rs_files(&workspace_root().join("crates/fastcmd-domain/src")) {
        let source = fs::read_to_string(&file)?;
        for pattern in forbidden {
            assert!(
                !source.contains(pattern),
                "{} must not contain `{pattern}` (domain stays free of filesystem and runtime OS access)",
                file.display()
            );
        }
    }
    Ok(())
}

#[test]
fn app_sources_avoid_direct_win32_or_native_ffi() -> io::Result<()> {
    let forbidden = [
        "extern \"system\"",
        "extern \"C\"",
        "windows_sys",
        "MultiByteToWideChar",
        "GetACP",
        "GetOEMCP",
    ];
    for file in collect_rs_files(&workspace_root().join("crates/fastcmd-app/src")) {
        let source = fs::read_to_string(&file)?;
        for pattern in forbidden {
            assert!(
                !source.contains(pattern),
                "{} must not contain `{pattern}` (route Win32 calls through fastcmd-platform)",
                file.display()
            );
        }
    }
    Ok(())
}

#[test]
fn backend_crates_do_not_depend_on_outer_layers() -> io::Result<()> {
    for (crate_name, forbidden) in [
        (
            "fastcmd-platform",
            &["fastcmd-infra", "fastcmd-app", "fastcmd-ffi"][..],
        ),
        ("fastcmd-infra", &["fastcmd-app", "fastcmd-ffi"][..]),
        ("fastcmd-app", &["fastcmd-ffi"][..]),
    ] {
        let manifest = fs::read_to_string(
            workspace_root()
                .join("crates")
                .join(crate_name)
                .join("Cargo.toml"),
        )?;
        for &dep in forbidden {
            assert!(
                !manifest.contains(dep),
                "{crate_name} Cargo.toml must not depend on `{dep}`"
            );
        }
    }
    Ok(())
}

#[test]
fn app_services_do_not_unwrap_errors() -> io::Result<()> {
    for file in collect_rs_files(&workspace_root().join("crates/fastcmd-app/src")) {
        let source = fs::read_to_string(&file)?;
        for forbidden in [".unwrap()", ".expect("] {
            assert!(
                !source.contains(forbidden),
                "{} contains {forbidden}",
                file.display()
            );
        }
    }
    Ok(())
}

#[test]
fn library_crates_never_call_process_exit_or_global_path_singletons() -> io::Result<()> {
    let crates_dir = workspace_root().join("crates");
    for file in collect_rs_files(&crates_dir) {
        if file.components().any(|c| c.as_os_str() == "tests") {
            continue;
        }
        let content = fs::read_to_string(&file)?;
        assert!(
            !content.contains("std::process::exit(") && !content.contains("process::exit("),
            "Library file {} must not call process::exit()",
            file.display()
        );
        assert!(
            !content.contains("static mut "),
            "Library file {} must not use `static mut`",
            file.display()
        );
    }
    Ok(())
}

#[test]
fn paths_module_has_no_global_mutable_state() -> io::Result<()> {
    let paths_rs = workspace_root().join("crates/fastcmd-domain/src/paths.rs");
    let content = fs::read_to_string(&paths_rs)?;
    for forbidden in ["OnceLock", "LazyLock", "Mutex", "RwLock", "MANAGED_PATHS"] {
        assert!(
            !content.contains(forbidden),
            "paths.rs must remain pure and immutable without `{forbidden}`"
        );
    }
    Ok(())
}
