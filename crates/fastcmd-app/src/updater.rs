use crate::{AppError, AppEvent, AppResult, EventSender};
use fastcmd_domain::{AppEdition, AppPaths};
use fastcmd_infra::{
    storage::config_repository::JsonConfigRepository,
    updating::app_updater::{
        detect_current_edition, AppUpdater, PendingUpdateInfo, PendingUpdateStore, UpdateRelease,
    },
};
use std::{
    path::PathBuf,
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Mutex as StdMutex,
    },
};
use tokio::sync::Mutex;
pub struct UpdateService {
    inner: AppUpdater,
    store: PendingUpdateStore,
    events: EventSender,
    closed: AtomicBool,
    check_lock: Mutex<()>,
    cancel: StdMutex<Option<Arc<AtomicBool>>>,
    downloaded_path: StdMutex<Option<PathBuf>>,
}
impl UpdateService {
    pub(crate) fn new(
        paths: AppPaths,
        config: Arc<JsonConfigRepository>,
        events: EventSender,
    ) -> AppResult<Self> {
        Ok(Self {
            inner: AppUpdater::new()?,
            store: PendingUpdateStore::new(paths, config),
            events,
            closed: Default::default(),
            check_lock: Default::default(),
            cancel: Default::default(),
            downloaded_path: Default::default(),
        })
    }
    fn emit(&self, state: &str, version: Option<&str>, progress: Option<f64>) {
        let _ = self.events.send(AppEvent::UpdateStateChanged {
            state: state.into(),
            version: version.map(str::to_owned),
            progress,
        });
    }
    pub async fn check(
        &self,
        current: &str,
        prereleases: bool,
    ) -> AppResult<Option<UpdateRelease>> {
        let _check = self.check_lock.lock().await;
        if self.closed.load(Ordering::Acquire) {
            return Err(AppError::Closed);
        }
        self.emit("checking", None, None);
        let result = self.inner.check(current, prereleases).await;
        match &result {
            Ok(Some(r)) => self.emit("available", Some(&r.version), None),
            Ok(None) => self.emit("current", None, None),
            Err(_) => self.emit("failed", None, None),
        }
        Ok(result?)
    }
    pub async fn stage(&self, release: &UpdateRelease) -> AppResult<PathBuf> {
        let _check = self.check_lock.lock().await;
        if self.closed.load(Ordering::Acquire) {
            return Err(AppError::Closed);
        }
        let version = Some(release.version.as_str());
        self.emit("downloading", version, Some(0.0));
        let result = self
            .inner
            .stage_with_progress(release, &self.store, |n, total| {
                self.emit("downloading", version, Some(n as f64 / total.max(1) as f64))
            })
            .await;
        if let Ok(path) = &result {
            *self
                .downloaded_path
                .lock()
                .unwrap_or_else(|e| e.into_inner()) = Some(path.clone());
            self.emit("ready", version, Some(1.0));
        } else {
            self.emit("failed", version, None);
        }
        Ok(result?)
    }
    pub fn download_release(&self, release: &UpdateRelease) -> AppResult<PathBuf> {
        self.download_release_with_cancel(release, Arc::default())
    }
    pub fn download_release_with_cancel(
        &self,
        release: &UpdateRelease,
        cancel: Arc<AtomicBool>,
    ) -> AppResult<PathBuf> {
        {
            let mut active = self.cancel.lock().unwrap_or_else(|e| e.into_inner());
            if self.closed.load(Ordering::Acquire) {
                return Err(AppError::Closed);
            }
            if cancel.load(Ordering::Acquire) {
                return Err(fastcmd_infra::InfraError::Invalid("更新下载已取消".into()).into());
            }
            if active.is_some() {
                return Err(AppError::Busy("update download".into()));
            }
            *active = Some(cancel.clone());
        }
        *self
            .downloaded_path
            .lock()
            .unwrap_or_else(|e| e.into_inner()) = None;
        let version = Some(release.version.as_str());
        self.emit("downloading", version, Some(0.0));
        let result = self
            .inner
            .download_release(release, &self.store.directory(), &cancel, |progress| {
                self.emit("downloading", version, Some(progress))
            })
            .and_then(|path| {
                self.store.remember(release, &path)?;
                Ok(path)
            });
        match &result {
            Ok(path) => {
                *self
                    .downloaded_path
                    .lock()
                    .unwrap_or_else(|e| e.into_inner()) = Some(path.clone());
                self.emit("ready", version, Some(1.0));
            }
            Err(_) if cancel.load(Ordering::Acquire) => self.emit("cancelled", version, None),
            Err(_) => self.emit("error", version, None),
        }
        *self.cancel.lock().unwrap_or_else(|e| e.into_inner()) = None;
        Ok(result?)
    }
    pub fn cancel_download(&self) -> bool {
        if let Some(token) = self
            .cancel
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .as_ref()
        {
            token.store(true, Ordering::Release);
            true
        } else {
            false
        }
    }
    pub fn install_and_restart(&self) -> AppResult<bool> {
        let active = self.cancel.lock().unwrap_or_else(|e| e.into_inner());
        if active.is_some() {
            return Err(AppError::Busy("update download".into()));
        }
        let mut downloaded = self
            .downloaded_path
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        // Re-validate the persisted release before executing it, including after
        // a restart. Never trust an on-disk path merely because download succeeded.
        *downloaded = self.store.ready(env!("CARGO_PKG_VERSION"))?;
        let Some(path) = downloaded.as_ref() else {
            return Ok(false);
        };
        self.emit("installing", None, None);
        if let Err(error) = self.inner.launch_downloaded_update(path, None) {
            self.emit("error", None, None);
            return Err(error.into());
        }
        *downloaded = None;
        Ok(true)
    }
    pub fn ready(&self, current: &str) -> AppResult<Option<PathBuf>> {
        Ok(self.pending_update(current)?.map(|info| info.path))
    }
    pub fn pending_update(&self, current: &str) -> AppResult<Option<PendingUpdateInfo>> {
        // A same-name package is published before its new record is persisted.
        // Do not validate or clean that file against the previous record in between.
        let active = self.cancel.lock().unwrap_or_else(|e| e.into_inner());
        if active.is_some() {
            return Err(AppError::Busy("update download".into()));
        }
        let pending = self.store.ready_info(current)?;
        *self
            .downloaded_path
            .lock()
            .unwrap_or_else(|e| e.into_inner()) = pending.as_ref().map(|info| info.path.clone());
        Ok(pending)
    }
    pub fn current_edition(&self) -> Option<AppEdition> {
        detect_current_edition()
    }
    pub fn clear(&self) -> AppResult<()> {
        let active = self.cancel.lock().unwrap_or_else(|e| e.into_inner());
        if active.is_some() {
            return Err(AppError::Busy("update download".into()));
        }
        self.store.clear()?;
        *self
            .downloaded_path
            .lock()
            .unwrap_or_else(|e| e.into_inner()) = None;
        Ok(())
    }
    pub(crate) async fn shutdown(&self) {
        self.closed.store(true, Ordering::Release);
        self.cancel_download();
        let _check = self.check_lock.lock().await;
    }
}
