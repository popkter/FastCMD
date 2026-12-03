use crate::{AppError, AppEvent, AppResult, EventSender};
use poptools_domain::AppPaths;
use poptools_infra::{
    storage::config_repository::JsonConfigRepository,
    updating::app_updater::{AppUpdater, PendingUpdateStore, UpdateRelease},
};
use std::{path::PathBuf, sync::Arc};
use tokio::sync::Mutex;
pub struct UpdateService {
    inner: AppUpdater,
    store: PendingUpdateStore,
    events: EventSender,
    closed: Mutex<bool>,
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
        let closed = self.closed.lock().await;
        if *closed {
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
        let closed = self.closed.lock().await;
        if *closed {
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
        if result.is_ok() {
            self.emit("ready", version, Some(1.0));
        } else {
            self.emit("failed", version, None);
        }
        Ok(result?)
    }
    pub fn ready(&self, current: &str) -> AppResult<Option<PathBuf>> {
        Ok(self.store.ready(current)?)
    }
    pub fn clear(&self) -> AppResult<()> {
        Ok(self.store.clear()?)
    }
    pub(crate) async fn shutdown(&self) {
        *self.closed.lock().await = true;
    }
}
