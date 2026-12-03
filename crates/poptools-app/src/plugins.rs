use crate::{AppEvent, AppResult, EventSender, MutationGuard, ResourceOccupationCoordinator};
use poptools_domain::{AppPaths, PluginInstallRecord, PluginKind, PluginPackage};
use poptools_infra::{runtime::plugin_service::PluginService, InfraError};
use std::{
    path::{Path, PathBuf},
    sync::Arc,
};

/// The shell receives this guarded facade. Only the runtime resolver needs the
/// lower-level read path to find installed executables.
pub struct ManagedPluginService {
    inner: Arc<PluginService>,
    occupation: Arc<ResourceOccupationCoordinator>,
    events: EventSender,
}
struct Mutation {
    _guard: MutationGuard,
    kind: PluginKind,
    events: EventSender,
    status: String,
}
impl Mutation {
    fn finish<T>(mut self, result: Result<T, InfraError>) -> AppResult<T> {
        self.status = result
            .as_ref()
            .map_or_else(|e| e.to_string(), |_| "complete".into());
        Ok(result?)
    }
}
impl Drop for Mutation {
    fn drop(&mut self) {
        // Publish completion before releasing the lease so the next busy event follows it.
        let _ = self.events.send(AppEvent::PluginStateChanged {
            plugin: self.kind,
            busy: false,
            status: std::mem::take(&mut self.status),
        });
    }
}
impl ManagedPluginService {
    pub(crate) fn new(
        paths: AppPaths,
        occupation: Arc<ResourceOccupationCoordinator>,
        events: EventSender,
    ) -> AppResult<Self> {
        let inner = Arc::new(PluginService::new(paths));
        {
            let _recovery = [
                PluginKind::Android,
                PluginKind::Powershell,
                PluginKind::Python,
            ]
            .into_iter()
            .map(|kind| occupation.try_begin_mutation(kind))
            .collect::<AppResult<Vec<_>>>()?;
            inner.recover()?;
        }
        Ok(Self {
            inner,
            occupation,
            events,
        })
    }
    fn begin(&self, kind: PluginKind, status: &str) -> AppResult<Mutation> {
        let guard = self.occupation.try_begin_mutation(kind)?;
        let _ = self.events.send(AppEvent::PluginStateChanged {
            plugin: kind,
            busy: true,
            status: status.into(),
        });
        Ok(Mutation {
            _guard: guard,
            kind,
            events: self.events.clone(),
            status: "cancelled".into(),
        })
    }
    pub fn record(&self, kind: PluginKind) -> AppResult<Option<PluginInstallRecord>> {
        Ok(self.inner.record(kind)?)
    }
    pub fn executable(&self, kind: PluginKind) -> AppResult<PathBuf> {
        Ok(self.inner.executable(kind)?)
    }
    pub fn install(
        &self,
        kind: PluginKind,
        package: &PluginPackage,
        archive: &Path,
    ) -> AppResult<PluginInstallRecord> {
        self.begin(kind, "installing")?
            .finish(self.inner.install(kind, package, archive))
    }
    pub async fn install_from_url(
        &self,
        kind: PluginKind,
        package: PluginPackage,
    ) -> AppResult<PluginInstallRecord> {
        let mutation = self.begin(kind, "downloading")?;
        let inner = self.inner.clone();
        // Keep the lease with the install task if its caller drops the command future.
        tokio::spawn(async move { mutation.finish(inner.install_from_url(kind, &package).await) })
            .await
            .map_err(std::io::Error::other)?
    }
    pub fn uninstall(&self, kind: PluginKind) -> AppResult<()> {
        self.begin(kind, "uninstalling")?
            .finish(self.inner.uninstall(kind))
    }
    pub fn seed(&self, kind: PluginKind) -> AppResult<bool> {
        self.begin(kind, "seeding")?.finish(self.inner.seed(kind))
    }
    pub fn migrate(
        &self,
        kind: PluginKind,
        package: &PluginPackage,
        source: &Path,
    ) -> AppResult<bool> {
        self.begin(kind, "migrating")?
            .finish(self.inner.migrate(kind, package, source))
    }
}
