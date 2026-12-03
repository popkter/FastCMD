use crate::{
    utf8::Utf8Stream, AppError, AppEvent, AppResult, EventSender, ResourceOccupationCoordinator,
};
use parking_lot::Mutex;
use poptools_domain::{
    ConfigRepository, PluginKind, ResourceGuard, ResourceKind, TerminalGroupSpec, TerminalTabSpec,
};
use poptools_infra::{
    runtime::runtime_environment::{Executable, RuntimeEnvironment},
    storage::config_repository::JsonConfigRepository,
    terminal::{Osc7Parser, PortablePtySession},
};
use serde::{Deserialize, Serialize};
use std::{
    collections::HashMap,
    path::Path,
    sync::{Arc, Weak},
};
use uuid::Uuid;

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct TerminalTabState {
    pub id: String,
    #[serde(flatten)]
    pub spec: TerminalTabSpec,
    pub running: bool,
    pub exit_code: Option<u32>,
}
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct TerminalGroupState {
    pub id: String,
    pub title: String,
    pub color: String,
    pub collapsed: bool,
    pub tabs: Vec<TerminalTabState>,
}
fn id() -> String {
    Uuid::new_v4().to_string()
}
impl TerminalGroupState {
    fn from_spec(spec: TerminalGroupSpec) -> Self {
        Self {
            id: id(),
            title: spec.title,
            color: spec.color,
            collapsed: spec.collapsed,
            tabs: spec
                .tabs
                .into_iter()
                .map(|spec| TerminalTabState {
                    id: id(),
                    spec,
                    running: false,
                    exit_code: None,
                })
                .collect(),
        }
    }
    fn spec(&self) -> TerminalGroupSpec {
        TerminalGroupSpec {
            title: self.title.clone(),
            color: self.color.clone(),
            collapsed: self.collapsed,
            tabs: self.tabs.iter().map(|t| t.spec.clone()).collect(),
        }
    }
}
struct Live {
    generation: Uuid,
    session: Arc<PortablePtySession>,
    reader: tokio::task::JoinHandle<()>,
}
impl Drop for Live {
    fn drop(&mut self) {
        self.reader.abort();
        if let Err(error) = self.session.close() {
            tracing::warn!(%error,"could not close terminal session");
        }
    }
}
#[derive(Default)]
struct State {
    groups: Vec<TerminalGroupState>,
    live: HashMap<String, Live>,
    closed: bool,
}
pub struct TerminalSessionManager {
    state: Mutex<State>,
    config: Arc<JsonConfigRepository>,
    runtime: Arc<RuntimeEnvironment>,
    occupation: Weak<ResourceOccupationCoordinator>,
    events: EventSender,
}
fn group<'a>(
    groups: &'a mut [TerminalGroupState],
    id: &str,
) -> AppResult<&'a mut TerminalGroupState> {
    groups
        .iter_mut()
        .find(|g| g.id == id)
        .ok_or_else(|| AppError::NotFound(id.into()))
}
fn tab<'a>(groups: &'a mut [TerminalGroupState], id: &str) -> AppResult<&'a mut TerminalTabState> {
    groups
        .iter_mut()
        .flat_map(|g| &mut g.tabs)
        .find(|t| t.id == id)
        .ok_or_else(|| AppError::NotFound(id.into()))
}
fn take_tab(groups: &mut [TerminalGroupState], id: &str) -> AppResult<TerminalTabState> {
    for g in groups {
        if let Some(i) = g.tabs.iter().position(|t| t.id == id) {
            return Ok(g.tabs.remove(i));
        }
    }
    Err(AppError::NotFound(id.into()))
}
impl TerminalSessionManager {
    pub fn new(
        config: Arc<JsonConfigRepository>,
        runtime: Arc<RuntimeEnvironment>,
        occupation: Weak<ResourceOccupationCoordinator>,
        events: EventSender,
    ) -> AppResult<Self> {
        let groups = config
            .load()?
            .terminal
            .open_groups
            .into_iter()
            .map(TerminalGroupState::from_spec)
            .collect();
        Ok(Self {
            state: Mutex::new(State {
                groups,
                ..Default::default()
            }),
            config,
            runtime,
            occupation,
            events,
        })
    }
    pub fn groups(&self) -> Vec<TerminalGroupState> {
        self.state.lock().groups.clone()
    }
    fn changed(&self) {
        let _ = self.events.send(AppEvent::TerminalTabsChanged);
    }
    fn edit<T>(
        &self,
        s: &mut State,
        f: impl FnOnce(&mut Vec<TerminalGroupState>) -> AppResult<T>,
    ) -> AppResult<T> {
        if s.closed {
            return Err(AppError::Closed);
        }
        let mut groups = s.groups.clone();
        let result = f(&mut groups)?;
        let specs = groups
            .iter()
            .map(TerminalGroupState::spec)
            .collect::<Vec<_>>();
        for spec in &specs {
            spec.validate()?;
        }
        self.config.update(|c| c.terminal.open_groups = specs)?;
        s.groups = groups;
        self.changed();
        Ok(result)
    }
    pub fn create_group(&self, title: String, color: String) -> AppResult<String> {
        self.edit(&mut self.state.lock(), |groups| {
            let g = TerminalGroupState::from_spec(TerminalGroupSpec {
                title,
                color,
                ..Default::default()
            });
            let id = g.id.clone();
            groups.push(g);
            Ok(id)
        })
    }
    pub fn update_group(
        &self,
        id: &str,
        title: String,
        color: String,
        collapsed: bool,
    ) -> AppResult<()> {
        self.edit(&mut self.state.lock(), |groups| {
            let g = group(groups, id)?;
            g.title = title;
            g.color = color;
            g.collapsed = collapsed;
            Ok(())
        })
    }
    pub fn reorder_group(&self, id: &str, index: usize) -> AppResult<()> {
        self.edit(&mut self.state.lock(), |gs| {
            let i = gs
                .iter()
                .position(|g| g.id == id)
                .ok_or_else(|| AppError::NotFound(id.into()))?;
            let g = gs.remove(i);
            gs.insert(index.min(gs.len()), g);
            Ok(())
        })
    }
    pub fn close_group(&self, id: &str) -> AppResult<()> {
        let mut s = self.state.lock();
        let tabs = self.edit(&mut s, |gs| {
            let i = gs
                .iter()
                .position(|g| g.id == id)
                .ok_or_else(|| AppError::NotFound(id.into()))?;
            Ok(gs.remove(i).tabs)
        })?;
        let live: Vec<_> = tabs.iter().filter_map(|t| s.live.remove(&t.id)).collect();
        drop(live);
        Ok(())
    }
    pub fn create_tab(&self, group_id: &str, spec: TerminalTabSpec) -> AppResult<String> {
        self.edit(&mut self.state.lock(), |gs| {
            let id = id();
            group(gs, group_id)?.tabs.push(TerminalTabState {
                id: id.clone(),
                spec,
                running: false,
                exit_code: None,
            });
            Ok(id)
        })
    }
    pub fn open_tab(self: &Arc<Self>, group_id: &str, spec: TerminalTabSpec) -> AppResult<String> {
        let id = self.create_tab(group_id, spec)?;
        if let Err(error) = self.restart_tab(&id) {
            self.close_tab(&id)?;
            return Err(error);
        }
        Ok(id)
    }
    pub fn rename_tab(&self, id: &str, title: String) -> AppResult<()> {
        self.edit(&mut self.state.lock(), |gs| {
            tab(gs, id)?.spec.title = title;
            Ok(())
        })
    }
    pub fn activate_tab(&self, id: &str) -> AppResult<()> {
        self.edit(&mut self.state.lock(), |gs| {
            tab(gs, id)?;
            for t in gs.iter_mut().flat_map(|g| &mut g.tabs) {
                t.spec.active = t.id == id;
            }
            Ok(())
        })
    }
    pub fn move_tab(&self, id: &str, group_id: &str, index: usize) -> AppResult<()> {
        self.edit(&mut self.state.lock(), |gs| {
            let t = take_tab(gs, id)?;
            let tabs = &mut group(gs, group_id)?.tabs;
            tabs.insert(index.min(tabs.len()), t);
            Ok(())
        })
    }
    pub fn close_tab(&self, id: &str) -> AppResult<()> {
        let mut s = self.state.lock();
        self.edit(&mut s, |gs| take_tab(gs, id))?;
        s.live.remove(id);
        Ok(())
    }
    /// Resume saved tab specifications on terminal activation. Keep failed tabs
    /// in the layout so the user can correct a missing runtime or directory.
    pub fn resume_tabs(self: &Arc<Self>) -> Vec<(String, AppError)> {
        let groups = self.groups();
        let mut failures = Vec::new();
        for tab in groups
            .into_iter()
            .flat_map(|g| g.tabs)
            .filter(|t| !t.running && t.exit_code.is_none())
        {
            if let Err(error) = self.restart_tab(&tab.id) {
                failures.push((tab.id, error));
            }
        }
        failures
    }
    pub fn restart_tab(self: &Arc<Self>, tab_id: &str) -> AppResult<()> {
        let handle =
            tokio::runtime::Handle::try_current().map_err(|e| AppError::Invalid(e.to_string()))?;
        self.occupation
            .upgrade()
            .ok_or(AppError::Closed)?
            .admit(&[PluginKind::Powershell], || {
                let mut s = self.state.lock();
                if s.closed {
                    return Err(AppError::Closed);
                }
                let spec = tab(&mut s.groups, tab_id)?.spec.clone();
                let program = self
                    .runtime
                    .resolve(Executable::Powershell, &self.config.load()?)?;
                let cwd = (!spec.directory.is_empty()).then(|| Path::new(&spec.directory));
                let (session, mut output, mut exit) =
                    PortablePtySession::spawn(&program.to_string_lossy(), &[], cwd, &[], 100, 30)?;
                let id = tab_id.to_owned();
                let weak = Arc::downgrade(self);
                let generation = Uuid::new_v4();
                let reader = handle.spawn(async move {
                    let mut parser = Osc7Parser::new();
                    let mut decoder = Utf8Stream::default();
                    while let Some(bytes) = output.recv().await {
                        let Some(manager) = weak.upgrade() else {
                            return;
                        };
                        let mut state = manager.state.lock();
                        if !state
                            .live
                            .get(&id)
                            .is_some_and(|l| l.generation == generation)
                        {
                            return;
                        }
                        let text = decoder.push(&bytes);
                        if !text.is_empty() {
                            let _ = manager.events.send(AppEvent::TerminalData {
                                tab_id: id.clone(),
                                data_base64_or_utf8: text,
                            });
                        }
                        if let Some(dir) = parser.feed(&bytes) {
                            if let Err(error) = manager.edit(&mut state, |gs| {
                                tab(gs, &id)?.spec.directory = dir.to_string_lossy().into_owned();
                                Ok(())
                            }) {
                                tracing::warn!(%error,"could not persist terminal directory");
                            }
                        }
                    }
                    let code = exit.wait_for(Option::is_some).await.ok().and_then(|r| *r);
                    if let Some(manager) = weak.upgrade() {
                        let mut s = manager.state.lock();
                        if s.live.get(&id).is_some_and(|l| l.generation == generation) {
                            let tail = decoder.finish();
                            if !tail.is_empty() {
                                let _ = manager.events.send(AppEvent::TerminalData {
                                    tab_id: id.clone(),
                                    data_base64_or_utf8: tail,
                                });
                            }
                            if let Ok(t) = tab(&mut s.groups, &id) {
                                t.running = false;
                                t.exit_code = code;
                            }
                            s.live.remove(&id);
                            manager.changed();
                        }
                    }
                });
                s.live.insert(
                    tab_id.into(),
                    Live {
                        generation,
                        session: Arc::new(session),
                        reader,
                    },
                );
                let t = tab(&mut s.groups, tab_id)?;
                t.running = true;
                t.exit_code = None;
                self.changed();
                Ok(())
            })
    }
    fn session(&self, id: &str) -> AppResult<Arc<PortablePtySession>> {
        self.state
            .lock()
            .live
            .get(id)
            .map(|s| s.session.clone())
            .ok_or_else(|| AppError::NotFound(id.into()))
    }
    pub fn write(&self, id: &str, bytes: &[u8]) -> AppResult<()> {
        Ok(self.session(id)?.write(bytes)?)
    }
    pub fn resize(&self, id: &str, cols: u16, rows: u16) -> AppResult<()> {
        Ok(self.session(id)?.resize(cols, rows)?)
    }
    pub fn shutdown(&self) {
        let mut s = self.state.lock();
        s.closed = true;
        s.live.clear();
        for t in s.groups.iter_mut().flat_map(|g| &mut g.tabs) {
            t.running = false;
        }
        self.changed();
    }
}
impl ResourceGuard for TerminalSessionManager {
    fn occupation_reason(&self, resource: &ResourceKind) -> Option<String> {
        (*resource == ResourceKind::Plugin(PluginKind::Powershell)
            && !self.state.lock().live.is_empty())
        .then(|| "PowerShell terminal sessions are open".into())
    }
}
