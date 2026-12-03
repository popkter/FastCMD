use parking_lot::Mutex;
use poptools_app::{
    AppError, AppResult, LifecycleManager, ResourceOccupationCoordinator, ShutdownPhase,
};
use poptools_domain::{PluginKind, ResourceGuard, ResourceKind};
use std::sync::{
    atomic::{AtomicBool, Ordering},
    Arc,
};

#[tokio::test]
async fn simultaneous_shutdown_calls_share_one_ordered_run() -> AppResult<()> {
    use ShutdownPhase::*;
    let manager = LifecycleManager::default();
    let called = Arc::new(Mutex::new(vec![]));
    for (phase, label) in [
        (Infrastructure, "infra"),
        (Workers, "workers"),
        (Ui, "ui1"),
        (Workloads, "loads"),
        (Ui, "ui2"),
    ] {
        let called = called.clone();
        manager.register(
            phase,
            Box::new(move || {
                let called = called.clone();
                Box::pin(async move {
                    tokio::task::yield_now().await;
                    called.lock().push(label);
                })
            }),
        )?;
    }
    tokio::join!(manager.shutdown_all(), manager.shutdown_all());
    manager.shutdown_all().await;
    assert_eq!(
        *called.lock(),
        vec!["ui1", "ui2", "loads", "workers", "infra"]
    );
    assert!(matches!(
        manager.register(Ui, Box::new(|| Box::pin(async {}))),
        Err(AppError::Closed)
    ));
    Ok(())
}
struct AndroidGuard(AtomicBool);
impl ResourceGuard for AndroidGuard {
    fn occupation_reason(&self, r: &ResourceKind) -> Option<String> {
        (*r == ResourceKind::Plugin(PluginKind::Android) && self.0.load(Ordering::Acquire))
            .then(|| "recording".into())
    }
}
#[test]
fn registered_guards_and_raii_mutations_are_per_plugin() -> AppResult<()> {
    let c = ResourceOccupationCoordinator::default();
    c.register(Arc::new(AndroidGuard(AtomicBool::new(false))));
    let busy = Arc::new(AndroidGuard(AtomicBool::new(true)));
    c.register(busy.clone());
    let python = c.try_begin_mutation(PluginKind::Python)?;
    assert!(
        matches!(c.try_begin_mutation(PluginKind::Android),Err(AppError::Busy(reason)) if reason=="recording")
    );
    assert!(c.try_begin_mutation(PluginKind::Python).is_err());
    busy.0.store(false, Ordering::Release);
    let android = c.try_begin_mutation(PluginKind::Android)?;
    assert!(c.is_mutating(PluginKind::Android));
    drop(python);
    assert!(c.any_mutating());
    drop(android);
    assert!(!c.any_mutating());
    Ok(())
}
