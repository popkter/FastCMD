use crate::{AppConfigSchema, DomainError, PluginKind, ToolDefinition};
use serde::{Deserialize, Serialize};
use serde_json::Value;

/// User-owned tools and overrides. Bundled definitions are read-only.
pub trait ToolRepository: Send + Sync {
    fn list_tools(&self) -> Result<Vec<ToolDefinition>, DomainError>;
    fn save_tool(&self, tool: &ToolDefinition) -> Result<(), DomainError>;
    fn remove_override(&self, tool_id: &str) -> Result<bool, DomainError>;
    fn delete_tool(&self, tool_id: &str) -> Result<bool, DomainError>;
}

pub trait ConfigRepository: Send + Sync {
    fn load(&self) -> Result<AppConfigSchema, DomainError>;
    fn save(&self, config: &AppConfigSchema) -> Result<(), DomainError>;
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ThemeSummary {
    pub id: String,
    pub name: String,
}

pub trait ThemeCatalogPort: Send + Sync {
    fn list_themes(&self) -> Result<Vec<ThemeSummary>, DomainError>;
    /// Return an available theme ID, falling back to the catalog default.
    fn resolve(&self, theme_id: &str) -> String;
    fn theme_config(&self, theme_id: &str) -> Result<Option<Value>, DomainError>;
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ResourceKind {
    Plugin(PluginKind),
}

pub trait ResourceGuard: Send + Sync {
    /// Return the reason a proposed mutation must wait, if this service holds the resource.
    fn occupation_reason(&self, resource: &ResourceKind) -> Option<String>;
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct TrayMenuItem {
    pub tool_id: String,
    pub title: String,
}

/// Desktop operations requested by the application; the shell owns native tray handles.
pub trait TrayCommandPort: Send + Sync {
    fn set_tool_menus(
        &self,
        presets: &[TrayMenuItem],
        recent: &[TrayMenuItem],
    ) -> Result<(), DomainError>;
    fn show_main_window(&self) -> Result<(), DomainError>;
    fn notify_hidden(&self) -> Result<(), DomainError>;
}
