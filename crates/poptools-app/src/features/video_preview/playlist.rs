use crate::{AppError, AppResult};
use poptools_domain::AppPaths;
use poptools_infra::{media::local_video_paths, storage::atomic_json::AtomicJsonFile};
use serde::{Deserialize, Serialize};
use std::{
    fs, io,
    path::{Path, PathBuf},
};

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct PlaylistEntry {
    pub path: PathBuf,
    #[serde(default)]
    pub name: String,
    #[serde(default)]
    pub position: f64,
}
#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct Playlist {
    pub playlist: Vec<PlaylistEntry>,
    #[serde(default)]
    pub selected: Option<PathBuf>,
}
pub struct PlaylistStore {
    path: PathBuf,
    pub(super) data: Playlist,
}
impl PlaylistStore {
    pub fn load(paths: &AppPaths) -> AppResult<Self> {
        let path = paths.video_session_file();
        let mut data: Playlist = match fs::File::open(&path) {
            Ok(file) => match serde_json::from_reader(file) {
                Ok(data) => data,
                Err(_) => {
                    AtomicJsonFile::new(paths.backups_dir()).backup(&path, "corrupt")?;
                    Playlist::default()
                }
            },
            Err(e) if e.kind() == io::ErrorKind::NotFound => Playlist::default(),
            Err(e) => return Err(e.into()),
        };
        data.playlist.retain_mut(|e| {
            if let Ok(p) = e.path.canonicalize() {
                if p.is_file() {
                    e.path = p;
                    e.position = e.position.max(0.0);
                    return true;
                }
            }
            false
        });
        data.selected = data
            .selected
            .and_then(|p| p.canonicalize().ok())
            .filter(|p| data.playlist.iter().any(|e| e.path == *p))
            .or_else(|| data.playlist.first().map(|e| e.path.clone()));
        Ok(Self { path, data })
    }
    pub(super) fn edit(&mut self, f: impl FnOnce(&mut Playlist) -> AppResult<()>) -> AppResult<()> {
        let mut next = self.data.clone();
        f(&mut next)?;
        AtomicJsonFile::write_at(&self.path, &next)?;
        self.data = next;
        Ok(())
    }
    pub(super) fn add(&mut self, files: &[PathBuf]) -> AppResult<()> {
        let files = local_video_paths(files);
        if files.is_empty() {
            return Err(AppError::Invalid("no supported local videos".into()));
        }
        self.edit(|d| {
            for p in files {
                if !d.playlist.iter().any(|e| e.path == p) {
                    d.selected.get_or_insert_with(|| p.clone());
                    d.playlist.push(PlaylistEntry {
                        name: p
                            .file_name()
                            .unwrap_or_default()
                            .to_string_lossy()
                            .into_owned(),
                        path: p,
                        position: 0.0,
                    });
                }
            }
            Ok(())
        })
    }
    pub(super) fn selected(&self) -> AppResult<&Path> {
        self.data
            .selected
            .as_deref()
            .ok_or_else(|| AppError::NotFound("selected video".into()))
    }
}
