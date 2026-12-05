use fastcmd_domain::AppConfigSchema;
use fastcmd_infra::runtime::runtime_environment::{Executable, RuntimeEnvironment};
use std::path::{Path, PathBuf};

pub(crate) fn aliases(name: &str, value: &str) -> [(String, String); 2] {
    [
        (format!("FASTCMD_{name}"), value.into()),
        (format!("POPTOOLS_{name}"), value.into()),
    ]
}

pub(crate) fn python_env(
    runtime: &RuntimeEnvironment,
    config: &AppConfigSchema,
) -> Vec<(String, String)> {
    let Ok(python) = runtime.resolve(Executable::Python, config) else {
        return Vec::new();
    };
    let path = python.to_string_lossy();
    let mut vars = Vec::from(aliases("PYTHON", &path));
    vars.extend(aliases("PIP", &path));
    if let Some(site_packages) = python_site_packages(&python) {
        vars.extend(aliases(
            "PYTHON_SITE_PACKAGES",
            &site_packages.to_string_lossy(),
        ));
    }
    vars
}

// Discover the private venv's site-packages without executing a Python probe.
fn python_site_packages(python: &Path) -> Option<PathBuf> {
    let bin = python.parent()?;
    let root = if bin
        .file_name()
        .is_some_and(|name| name.to_string_lossy().eq_ignore_ascii_case("Scripts") || name == "bin")
    {
        bin.parent()?
    } else {
        bin
    };
    if cfg!(windows) {
        let candidate = root.join("Lib/site-packages");
        return candidate.is_dir().then_some(candidate);
    }
    let lib = root.join("lib");
    let mut candidates = std::fs::read_dir(lib)
        .ok()?
        .filter_map(Result::ok)
        .filter(|entry| entry.file_name().to_string_lossy().starts_with("python"))
        .map(|entry| entry.path().join("site-packages"))
        .filter(|path| path.is_dir())
        .collect::<Vec<_>>();
    // Avoid guessing between different Python versions installed under a shared prefix.
    if candidates.len() == 1 {
        candidates.pop()
    } else {
        None
    }
}
