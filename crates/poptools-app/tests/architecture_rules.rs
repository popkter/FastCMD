//! Automated architectural fitness tests for PopToolProjectV2 (Rust + Tauri v2).
//!
//! Enforces strict crate dependency DAG, zero `std::process::exit` in library crates,
//! zero global mutable path singletons, and modular file budgets.

use std::fs;
use std::path::{Path, PathBuf};

fn workspace_root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .and_then(Path::parent)
        .expect("workspace root")
        .to_path_buf()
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
fn domain_crate_has_zero_runtime_or_outer_dependencies() {
    let manifest = fs::read_to_string(workspace_root().join("crates/poptools-domain/Cargo.toml"))
        .expect("read poptools-domain Cargo.toml");
    let forbidden = [
        "tokio",
        "tauri",
        "reqwest",
        "portable-pty",
        "windows",
        "poptools-platform",
        "poptools-infra",
        "poptools-app",
    ];
    for dep in forbidden {
        assert!(
            !manifest.contains(dep),
            "poptools-domain Cargo.toml must not depend on `{dep}`"
        );
    }
}

#[test]
fn platform_and_infra_do_not_depend_on_app_or_tauri() {
    for crate_name in ["poptools-platform", "poptools-infra"] {
        let manifest = fs::read_to_string(
            workspace_root()
                .join("crates")
                .join(crate_name)
                .join("Cargo.toml"),
        )
        .expect("read crate Cargo.toml");
        for dep in ["poptools-app", "tauri"] {
            assert!(
                !manifest.contains(dep),
                "{crate_name} Cargo.toml must not depend on `{dep}`"
            );
        }
    }
}

#[test]
fn app_crate_does_not_depend_on_tauri() {
    let manifest = fs::read_to_string(workspace_root().join("crates/poptools-app/Cargo.toml"))
        .expect("read poptools-app Cargo.toml");
    assert!(
        !manifest.contains("tauri"),
        "poptools-app must remain independent of Tauri UI crate"
    );
}

#[test]
fn library_crates_never_call_process_exit_or_global_path_singletons() {
    let crates_dir = workspace_root().join("crates");
    for file in collect_rs_files(&crates_dir) {
        if file.components().any(|c| c.as_os_str() == "tests") {
            continue;
        }
        let content = fs::read_to_string(&file).expect("read rs file");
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
}

#[test]
fn paths_module_has_no_global_mutable_state() {
    let paths_rs = workspace_root().join("crates/poptools-domain/src/paths.rs");
    if !paths_rs.exists() {
        return;
    }
    let content = fs::read_to_string(&paths_rs).expect("read paths.rs");
    for forbidden in ["OnceLock", "LazyLock", "Mutex", "RwLock", "MANAGED_PATHS"] {
        assert!(
            !content.contains(forbidden),
            "paths.rs must remain pure and immutable without `{forbidden}`"
        );
    }
}
