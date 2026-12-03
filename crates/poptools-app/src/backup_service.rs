use crate::{features::scripts::WorkspaceCatalog, AppError, AppResult};
use chrono::Utc;
use poptools_domain::AppPaths;
use std::{
    fs, io,
    path::{Path, PathBuf},
    sync::Arc,
};
use uuid::Uuid;

const TREES: [&str; 2] = ["tools", "scripts"];
pub struct WorkspaceBackupService {
    paths: AppPaths,
    catalog: Arc<WorkspaceCatalog>,
}
impl WorkspaceBackupService {
    pub fn new(paths: AppPaths, catalog: Arc<WorkspaceCatalog>) -> Self {
        Self { paths, catalog }
    }
    pub fn export(&self, target: &Path) -> AppResult<()> {
        let _guard = self.catalog.registry.write();
        let _workspace = self.catalog.lock_workspace()?;
        merge(self.paths.data_dir(), target, || Ok(()))
    }
    pub fn import(&self, source: &Path) -> AppResult<PathBuf> {
        let mut registry = self.catalog.registry.write();
        let _workspace = self.catalog.lock_workspace()?;
        check_roots(source, self.paths.data_dir())?;
        let backup = self.paths.backups_dir().join(format!(
            "workspace-{}-{}",
            Utc::now().format("%Y%m%dT%H%M%SZ"),
            Uuid::new_v4()
        ));
        merge(self.paths.data_dir(), &backup, || Ok(()))?;
        merge(source, self.paths.data_dir(), || {
            *registry = self.catalog.reload()?;
            Ok(())
        })?;
        Ok(backup)
    }
}
fn kind(path: &Path) -> AppResult<Option<fs::FileType>> {
    let meta = match fs::symlink_metadata(path) {
        Ok(m) => m,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(e.into()),
    };
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        if meta.file_attributes() & 0x400 != 0 {
            return Err(AppError::Invalid(format!("linked path {}", path.display())));
        }
    }
    let ty = meta.file_type();
    if !ty.is_dir() && !ty.is_file() {
        return Err(AppError::Invalid(format!(
            "unsupported file {}",
            path.display()
        )));
    }
    Ok(Some(ty))
}
fn check_roots(source: &Path, target: &Path) -> AppResult<Vec<&'static str>> {
    let src = source.canonicalize()?;
    let mut names = Vec::new();
    for name in TREES {
        if let Some(ty) = kind(&src.join(name))? {
            if !ty.is_dir() {
                return Err(AppError::Invalid(format!("{name} must be a directory")));
            }
            names.push(name);
        }
    }
    if names.is_empty() {
        return Err(AppError::Invalid("expected tools/ or scripts/".into()));
    }
    // Resolve aliases using the nearest existing ancestor before creating anything.
    let target = std::path::absolute(target)?;
    let ancestor = target
        .ancestors()
        .find(|p| p.exists())
        .ok_or_else(|| AppError::Invalid("missing destination parent".into()))?;
    let suffix = target
        .strip_prefix(ancestor)
        .map_err(|e| AppError::Invalid(e.to_string()))?;
    if suffix
        .components()
        .any(|c| matches!(c, std::path::Component::ParentDir))
    {
        return Err(AppError::Invalid(
            "ambiguous destination containing ..".into(),
        ));
    }
    let dst = ancestor.canonicalize()?.join(suffix);
    if src == dst
        || TREES
            .iter()
            .any(|name| dst.starts_with(src.join(name)) || src.starts_with(dst.join(name)))
    {
        return Err(AppError::Invalid("overlapping workspace trees".into()));
    }
    Ok(names)
}
fn copy_tree(src: &Path, dst: &Path, tools_root: bool) -> AppResult<()> {
    fs::create_dir_all(dst)?;
    for entry in fs::read_dir(src)? {
        let entry = entry?;
        if tools_root && entry.file_name() == ".tools.lock" {
            continue;
        }
        let from = entry.path();
        let to = dst.join(entry.file_name());
        if kind(&from)?.is_some_and(|ty| ty.is_dir()) {
            copy_tree(&from, &to, false)?;
        } else {
            fs::copy(from, to)?;
        }
    }
    Ok(())
}
/// Assemble both trees before publishing either. Keep the original directories until
/// registry reload succeeds so a failed import can be rolled back as a unit.
fn merge(source: &Path, target: &Path, after: impl FnOnce() -> AppResult<()>) -> AppResult<()> {
    let names = check_roots(source, target)?;
    fs::create_dir_all(target)?;
    let stage = target.join(format!(".workspace-{}", Uuid::new_v4()));
    fs::create_dir(&stage)?;
    let mut moved = Vec::new();
    let mut installed = Vec::new();
    let result = (|| {
        for name in &names {
            let old = target.join(name);
            let next = stage.join(name);
            if let Some(ty) = kind(&old)? {
                if !ty.is_dir() {
                    return Err(AppError::Invalid(format!(
                        "invalid destination {}",
                        old.display()
                    )));
                }
                copy_tree(&old, &next, *name == "tools")?;
            }
            copy_tree(&source.join(name), &next, *name == "tools")?;
        }
        for name in names {
            let dest = target.join(name);
            if dest.try_exists()? {
                fs::rename(&dest, stage.join(format!("old-{name}")))?;
                moved.push(name);
            }
            fs::rename(stage.join(name), dest)?;
            installed.push(name);
        }
        after()
    })();
    if result.is_err() {
        for name in installed.into_iter().rev() {
            fs::rename(target.join(name), stage.join(name))?;
        }
        for name in moved.into_iter().rev() {
            fs::rename(stage.join(format!("old-{name}")), target.join(name))?;
        }
    }
    if let Err(error) = fs::remove_dir_all(&stage) {
        tracing::warn!(%error,path=%stage.display(),"could not remove backup staging directory");
    }
    result
}
