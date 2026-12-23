use crate::{AppError, AppEvent, AppResult, EventSender};
use fastcmd_domain::{ConfigRepository, LauncherStyle};
use fastcmd_infra::storage::config_repository::JsonConfigRepository;
use fastcmd_platform::{
    geometry::{self, Rect, Size, WorkArea},
    ForegroundWindowInfo, PlatformError, PlatformIntegration,
};
use parking_lot::Mutex;
use serde::Serialize;
use std::{collections::BTreeSet, sync::Arc};

#[derive(Clone, Debug, Serialize)]
pub struct LauncherState {
    pub visible: bool,
    pub expanded: bool,
    pub pinned: bool,
    pub style: LauncherStyle,
    pub open_cards: BTreeSet<String>,
    pub foreground: Option<ForegroundWindowInfo>,
    #[serde(skip)]
    closed: bool,
}
pub struct FloatingLauncherService {
    state: Arc<Mutex<LauncherState>>,
    subscription: Mutex<Option<Box<dyn Send + Sync>>>,
    events: EventSender,
    config: Arc<JsonConfigRepository>,
}
impl FloatingLauncherService {
    pub fn new(
        platform: &dyn PlatformIntegration,
        config: Arc<JsonConfigRepository>,
        events: EventSender,
    ) -> AppResult<Self> {
        let settings = config.load()?.floating_launcher;
        let state = Arc::new(Mutex::new(LauncherState {
            visible: settings.enabled,
            expanded: false,
            pinned: false,
            style: settings.style,
            open_cards: Default::default(),
            foreground: platform.current_foreground(),
            closed: false,
        }));
        let observed = state.clone();
        let tx = events.clone();
        let subscription = match platform.subscribe(Box::new(move |info| {
            let mut s = observed.lock();
            if s.closed || s.foreground.as_ref() == Some(&info) {
                return;
            }
            if !s.pinned && info.pid != std::process::id() {
                s.expanded = false;
            }
            s.foreground = Some(info);
            let _ = tx.send(AppEvent::LauncherStateChanged);
        })) {
            Ok(s) => Some(s),
            Err(PlatformError::Unsupported(_)) => None,
            Err(e) => return Err(e.into()),
        };
        Ok(Self {
            state,
            subscription: Mutex::new(subscription),
            events,
            config,
        })
    }
    fn edit(&self, f: impl FnOnce(&mut LauncherState) -> AppResult<()>) -> AppResult<()> {
        let mut s = self.state.lock();
        if s.closed {
            return Err(AppError::Closed);
        }
        f(&mut s)?;
        let _ = self.events.send(AppEvent::LauncherStateChanged);
        Ok(())
    }
    pub fn state(&self) -> LauncherState {
        self.state.lock().clone()
    }
    pub fn geometry(
        &self,
        area: WorkArea,
        closed: Size,
        expanded: Size,
        ratio: f64,
    ) -> (Rect, Rect) {
        geometry::edge_drawer_geometry(area, closed, expanded, ratio)
    }
    pub fn set_strategy(&self, style: LauncherStyle) -> AppResult<()> {
        self.edit(|s| {
            self.config.update(|c| c.floating_launcher.style = style)?;
            s.style = style;
            if style == LauncherStyle::Panel {
                s.expanded = false;
            }
            Ok(())
        })
    }
    pub fn set_visible(&self, visible: bool) -> AppResult<()> {
        self.edit(|s| {
            self.config
                .update(|c| c.floating_launcher.enabled = visible)?;
            s.visible = visible;
            if !visible {
                s.expanded = false
            }
            Ok(())
        })
    }
    pub fn set_expanded(&self, expanded: bool) -> AppResult<()> {
        self.edit(|s| {
            s.expanded = expanded && s.visible && s.style == LauncherStyle::Card;
            Ok(())
        })
    }
    pub fn set_pinned(&self, pinned: bool) -> AppResult<()> {
        self.edit(|s| {
            s.pinned = pinned;
            Ok(())
        })
    }
    pub fn open_card(&self, id: &str) -> AppResult<()> {
        self.edit(|s| {
            s.open_cards.insert(id.into());
            Ok(())
        })
    }
    pub fn close_card(&self, id: &str) -> AppResult<()> {
        self.edit(|s| {
            s.open_cards.remove(id);
            Ok(())
        })
    }
    pub fn shutdown(&self) {
        drop(self.subscription.lock().take());
        let mut s = self.state.lock();
        s.closed = true;
        s.visible = false;
        s.expanded = false;
        s.open_cards.clear();
        let _ = self.events.send(AppEvent::LauncherStateChanged);
    }
}
