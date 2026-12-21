use std::{env, io, path::PathBuf, process::Command};

fn main() -> io::Result<()> {
    // Build the independent console program for the target, not the build host.
    // Embedding it keeps the FFI DLL usable without a separate deployment step.
    println!("cargo:rerun-if-changed=../../tools/runtime-launcher.rs");
    if env::var_os("CARGO_CFG_WINDOWS").is_none() {
        return Ok(());
    }
    let output = PathBuf::from(env::var_os("OUT_DIR").unwrap_or_default());
    let mut rustc = Command::new(env::var_os("RUSTC").unwrap_or_else(|| "rustc".into()));
    if let Some(linker) = env::var_os("RUSTC_LINKER") {
        rustc
            .arg("-C")
            .arg(format!("linker={}", linker.to_string_lossy()));
    }
    let status = rustc
        .args([
            "--edition=2021",
            "-Copt-level=s",
            "-Cpanic=abort",
            "-Cstrip=symbols",
        ])
        .arg("--target")
        .arg(env::var_os("TARGET").unwrap_or_default())
        .arg("../../tools/runtime-launcher.rs")
        .arg("-o")
        .arg(output.join("runtime-launcher.exe"))
        .status()?;
    if !status.success() {
        return Err(io::Error::other(
            "could not build the Windows runtime launcher",
        ));
    }
    Ok(())
}
