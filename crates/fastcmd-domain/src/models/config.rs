use super::plugin::RuntimeSourceKind;
use super::terminal::TerminalGroupSpec;
use super::tool::ToolSection;
use crate::single_path_segment;
use crate::DomainError;
use serde::{de::DeserializeOwned, Deserialize, Serialize};
use serde_json::{Map, Value};
use std::collections::{BTreeMap, HashSet};

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ThemeMode {
    #[default]
    System,
    Light,
    Dark,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum LauncherStyle {
    #[default]
    Default,
    Decade,
    Zio,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TerminalTabLayout {
    #[default]
    Horizontal,
    Vertical,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum UpdateCheckFrequency {
    Daily,
    #[default]
    Weekly,
    Never,
    Startup,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ToolSortMode {
    #[default]
    AddedTime,
    Name,
    Usage,
    Custom,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct FloatingPositionConfig {
    pub screen: String,
    pub vertical_ratio: f64,
}

impl Default for FloatingPositionConfig {
    fn default() -> Self {
        Self {
            screen: String::new(),
            vertical_ratio: 0.5,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(try_from = "PendingFields")]
pub struct PendingUpdateRecord {
    pub version: String,
    pub file_name: String,
    pub size: u64,
    pub sha256: String,
}

#[derive(Deserialize)]
struct PendingFields {
    version: String,
    file_name: String,
    size: u64,
    sha256: String,
}

impl TryFrom<PendingFields> for PendingUpdateRecord {
    type Error = DomainError;

    fn try_from(fields: PendingFields) -> Result<Self, Self::Error> {
        let record = Self {
            version: fields.version.trim().into(),
            file_name: fields.file_name,
            size: fields.size,
            sha256: fields.sha256.trim().to_ascii_lowercase(),
        };
        record.validate()?;
        Ok(record)
    }
}

impl PendingUpdateRecord {
    pub fn validate(&self) -> Result<(), DomainError> {
        if !single_path_segment(&self.file_name) {
            return Err(DomainError::Path("invalid pending update file name".into()));
        }
        if self.version.trim().is_empty() || self.size == 0 {
            return Err(DomainError::Validation(
                "invalid pending update version or size".into(),
            ));
        }
        if self.sha256.len() != 64 || !self.sha256.bytes().all(|c| c.is_ascii_hexdigit()) {
            return Err(DomainError::Validation(
                "invalid pending update SHA-256 digest".into(),
            ));
        }
        Ok(())
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AppearanceConfig {
    pub theme_mode: ThemeMode,
    pub theme_style: String,
    pub language: String,
    pub last_section: ToolSection,
    pub console_expanded: bool,
    pub user_guide_seen: bool,
}

impl Default for AppearanceConfig {
    fn default() -> Self {
        Self {
            theme_mode: ThemeMode::System,
            theme_style: "material3".into(),
            language: "zh-CN".into(),
            last_section: ToolSection::Custom,
            console_expanded: true,
            user_guide_seen: false,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TerminalConfig {
    pub enabled: bool,
    pub history_list_view_enabled: bool,
    pub tab_layout: TerminalTabLayout,
    pub sidebar_width: u16,
    pub open_groups: Vec<TerminalGroupSpec>,
}

impl Default for TerminalConfig {
    fn default() -> Self {
        Self {
            enabled: false,
            history_list_view_enabled: false,
            tab_layout: TerminalTabLayout::Horizontal,
            sidebar_width: 200,
            open_groups: vec![],
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct FloatingLauncherConfig {
    pub enabled: bool,
    pub style: LauncherStyle,
    pub position: FloatingPositionConfig,
    pub dock_screen: String,
}

impl Default for FloatingLauncherConfig {
    fn default() -> Self {
        Self {
            enabled: true,
            style: LauncherStyle::Default,
            position: FloatingPositionConfig::default(),
            dock_screen: String::new(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ExecutionConfig {
    pub custom_script_concurrency: usize,
    pub default_timeout_seconds: u32,
    pub confirm_untrusted_commands: bool,
}

impl Default for ExecutionConfig {
    fn default() -> Self {
        Self {
            custom_script_concurrency: 2,
            default_timeout_seconds: 300,
            confirm_untrusted_commands: true,
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct RuntimeSourceConfig {
    pub provider: RuntimeSourceKind,
    pub custom_executable: Option<String>,
    pub custom_version: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct AndroidConfig {
    pub selected_device: String,
    pub tool_devices: BTreeMap<String, String>,
    #[serde(flatten)]
    pub runtime: RuntimeSourceConfig,
    pub custom_scrcpy: Option<String>,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct UpdateConfig {
    pub skipped_update_version: String,
    pub prerelease_updates_enabled: bool,
    pub last_update_check_at: f64,
    pub last_auto_update_check_at: f64,
    pub update_check_frequency: UpdateCheckFrequency,
    pub pending_update: Option<PendingUpdateRecord>,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct CustomToolMetadataConfig {
    pub sort_mode: ToolSortMode,
    pub order: Vec<String>,
    pub added_at: BTreeMap<String, f64>,
    pub usage_count: BTreeMap<String, u64>,
    pub recent_tools: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct WorkspaceConfig {
    pub nav_merged: bool,
    pub portrait_ratio: f64,
    pub landscape_ratio: f64,
    pub orientation_locked: bool,
    pub orientation: String,
}

impl Default for WorkspaceConfig {
    fn default() -> Self {
        Self {
            nav_merged: true,
            portrait_ratio: 0.0,
            landscape_ratio: 0.0,
            orientation_locked: false,
            orientation: "portrait".into(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(try_from = "Value")]
pub struct AppConfigSchema {
    pub schema_version: u32,
    pub appearance: AppearanceConfig,
    pub terminal: TerminalConfig,
    pub floating_launcher: FloatingLauncherConfig,
    pub execution: ExecutionConfig,
    pub python: RuntimeSourceConfig,
    pub powershell: RuntimeSourceConfig,
    pub bash: RuntimeSourceConfig,
    pub android: AndroidConfig,
    pub update: UpdateConfig,
    pub custom_tools: CustomToolMetadataConfig,
    pub workspace: WorkspaceConfig,
}

impl Default for AppConfigSchema {
    fn default() -> Self {
        Self {
            schema_version: 2,
            appearance: AppearanceConfig::default(),
            terminal: TerminalConfig::default(),
            floating_launcher: FloatingLauncherConfig::default(),
            execution: ExecutionConfig::default(),
            python: RuntimeSourceConfig::default(),
            powershell: RuntimeSourceConfig::default(),
            bash: RuntimeSourceConfig {
                provider: RuntimeSourceKind::Auto,
                ..Default::default()
            },
            android: AndroidConfig::default(),
            update: UpdateConfig::default(),
            custom_tools: CustomToolMetadataConfig::default(),
            workspace: WorkspaceConfig::default(),
        }
    }
}

impl TryFrom<Value> for AppConfigSchema {
    type Error = DomainError;

    fn try_from(value: Value) -> Result<Self, Self::Error> {
        Self::from_json_value(value)
    }
}

impl AppConfigSchema {
    pub fn from_json_value(value: Value) -> Result<Self, DomainError> {
        let Value::Object(mut sections) = value else {
            return Err(DomainError::Migration(
                "configuration must be an object".into(),
            ));
        };
        match sections.get("schema_version").map(Value::as_u64) {
            None | Some(Some(1)) => migrate_v1(&mut sections),
            Some(Some(2)) => (),
            _ => {
                return Err(DomainError::Migration(
                    "unsupported configuration schema version".into(),
                ))
            }
        }
        let doc = Value::Object(sections);
        let android = &doc["android"];
        Ok(Self {
            schema_version: 2,
            appearance: read_appearance(&doc["appearance"]),
            terminal: read_terminal(&doc["terminal"]),
            floating_launcher: read_launcher(&doc["floating_launcher"]),
            execution: read_execution(&doc["execution"]),
            python: read_runtime(&doc["python"], RuntimeSourceKind::Managed),
            powershell: read_runtime(&doc["powershell"], RuntimeSourceKind::Managed),
            bash: read_runtime(&doc["bash"], RuntimeSourceKind::Auto),
            android: AndroidConfig {
                selected_device: field(android, "selected_device", String::new()),
                runtime: read_runtime(android, RuntimeSourceKind::Managed),
                custom_scrcpy: optional_path(&android["custom_scrcpy"]),
                tool_devices: read_map(&android["tool_devices"], |v| {
                    v.as_str().filter(|s| !s.is_empty()).map(String::from)
                }),
            },
            update: read_update(&doc["update"]),
            custom_tools: read_custom_tools(&doc["custom_tools"]),
            workspace: read_workspace(&doc["workspace"]),
        })
    }
}

fn migrate_v1(sections: &mut Map<String, Value>) {
    let app = sections.remove("app").unwrap_or_default();
    let appearance = [
        ("theme", "theme_mode"),
        ("theme_style", "theme_style"),
        ("language", "language"),
        ("last_section", "last_section"),
        ("console_expanded", "console_expanded"),
        ("user_guide_seen", "user_guide_seen"),
    ];
    let terminal = [
        ("terminal_enabled", "enabled"),
        (
            "terminal_history_list_view_enabled",
            "history_list_view_enabled",
        ),
        ("terminal_tab_layout", "tab_layout"),
        ("terminal_sidebar_width", "sidebar_width"),
        ("open_terminal_groups", "open_groups"),
    ];
    let launcher = [
        ("floating_launcher_enabled", "enabled"),
        ("floating_launcher_style", "style"),
        ("floating_launcher_position", "position"),
        ("floating_dock_screen", "dock_screen"),
    ];
    let update = [
        "skipped_update_version",
        "prerelease_updates_enabled",
        "last_update_check_at",
        "last_auto_update_check_at",
        "update_check_frequency",
        "pending_update",
    ]
    .map(|key| (key, key));
    for (name, fields) in [
        ("appearance", appearance.as_slice()),
        ("terminal", terminal.as_slice()),
        ("floating_launcher", launcher.as_slice()),
        ("update", update.as_slice()),
    ] {
        let section = sections
            .entry(name)
            .or_insert_with(|| Value::Object(Map::new()));
        if let Some(section) = section.as_object_mut() {
            for &(old, new) in fields {
                if let Some(value) = app.get(old) {
                    section.entry(new).or_insert_with(|| value.clone());
                }
            }
        }
    }
    if let Some(style @ ("decade" | "zio")) = app["theme"].as_str() {
        if let Some(appearance) = sections
            .get_mut("appearance")
            .and_then(Value::as_object_mut)
        {
            if appearance.get("theme_mode").and_then(Value::as_str) == Some(style) {
                appearance.insert("theme_mode".into(), "dark".into());
            }
        }
        if let Some(launcher) = sections
            .get_mut("floating_launcher")
            .and_then(Value::as_object_mut)
        {
            launcher.entry("style").or_insert_with(|| style.into());
        }
    }
    if let Some(android) = sections.get_mut("android").and_then(Value::as_object_mut) {
        if let Some(device) = android.remove("preferred_device") {
            android.entry("selected_device").or_insert(device);
        }
    }
    if let Some(update) = sections.get_mut("update").and_then(Value::as_object_mut) {
        if let Some(last) = update.get("last_update_check_at").cloned() {
            update.entry("last_auto_update_check_at").or_insert(last);
        }
    }
}

fn field<T: DeserializeOwned>(object: &Value, name: &str, default: T) -> T {
    object
        .get(name)
        .and_then(|v| T::deserialize(v).ok())
        .unwrap_or(default)
}

fn read_appearance(value: &Value) -> AppearanceConfig {
    let defaults = AppearanceConfig::default();
    let style = value["theme_style"].as_str().filter(|s| {
        !matches!(*s, "decade" | "zio")
            && s.len() <= 64
            && s.as_bytes().first().is_some_and(u8::is_ascii_alphanumeric)
            && s.bytes()
                .all(|c| c.is_ascii_alphanumeric() || matches!(c, b'_' | b'-'))
    });
    AppearanceConfig {
        theme_mode: field(value, "theme_mode", defaults.theme_mode),
        theme_style: style.map(String::from).unwrap_or(defaults.theme_style),
        language: value["language"]
            .as_str()
            .filter(|s| !s.trim().is_empty())
            .map(String::from)
            .unwrap_or(defaults.language),
        last_section: match value["last_section"].as_str() {
            Some("online" | "preset") => ToolSection::Preset,
            _ => ToolSection::Custom,
        },
        console_expanded: field(value, "console_expanded", defaults.console_expanded),
        user_guide_seen: field(value, "user_guide_seen", defaults.user_guide_seen),
    }
}

fn read_terminal(value: &Value) -> TerminalConfig {
    let defaults = TerminalConfig::default();
    let open_groups = value["open_groups"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(TerminalGroupSpec::restore)
        .collect();
    TerminalConfig {
        enabled: field(value, "enabled", defaults.enabled),
        history_list_view_enabled: field(
            value,
            "history_list_view_enabled",
            defaults.history_list_view_enabled,
        ),
        tab_layout: field(value, "tab_layout", defaults.tab_layout),
        sidebar_width: value["sidebar_width"]
            .as_i64()
            .map(|n| n.clamp(140, 360) as u16)
            .unwrap_or(defaults.sidebar_width),
        open_groups,
    }
}

fn nonnegative(value: &Value) -> Option<f64> {
    value.as_f64().filter(|n| n.is_finite() && *n >= 0.0)
}

fn read_launcher(value: &Value) -> FloatingLauncherConfig {
    let pos = &value["position"];
    FloatingLauncherConfig {
        enabled: field(value, "enabled", true),
        style: field(value, "style", LauncherStyle::Default),
        position: FloatingPositionConfig {
            screen: field(pos, "screen", String::new()),
            vertical_ratio: nonnegative(&pos["vertical_ratio"]).unwrap_or(0.5).min(1.0),
        },
        dock_screen: field(value, "dock_screen", String::new()),
    }
}

fn read_execution(value: &Value) -> ExecutionConfig {
    let defaults = ExecutionConfig::default();
    let limit = value["custom_script_concurrency"].as_i64().or_else(|| {
        value["max_parallel"]
            .as_i64()
            .map(|total| total.saturating_sub(1))
    });
    ExecutionConfig {
        custom_script_concurrency: limit
            .map(|n| n.clamp(1, 5) as usize)
            .unwrap_or(defaults.custom_script_concurrency),
        default_timeout_seconds: value["default_timeout_seconds"]
            .as_u64()
            .filter(|n| (1..=86400).contains(n))
            .map(|n| n as u32)
            .unwrap_or(defaults.default_timeout_seconds),
        confirm_untrusted_commands: field(
            value,
            "confirm_untrusted_commands",
            defaults.confirm_untrusted_commands,
        ),
    }
}

fn optional_path(value: &Value) -> Option<String> {
    value
        .as_str()
        .filter(|p| !p.is_empty() && !p.contains('\0'))
        .map(String::from)
}

fn read_runtime(value: &Value, default: RuntimeSourceKind) -> RuntimeSourceConfig {
    let mut provider = field(value, "provider", default);
    if provider == RuntimeSourceKind::Auto && default != RuntimeSourceKind::Auto {
        provider = default;
    }
    RuntimeSourceConfig {
        provider,
        custom_executable: optional_path(&value["custom_executable"]),
        custom_version: field(value, "custom_version", String::new()),
    }
}

fn read_update(value: &Value) -> UpdateConfig {
    UpdateConfig {
        skipped_update_version: value["skipped_update_version"]
            .as_str()
            .unwrap_or("")
            .trim()
            .into(),
        prerelease_updates_enabled: field(value, "prerelease_updates_enabled", false),
        last_update_check_at: nonnegative(&value["last_update_check_at"]).unwrap_or(0.0),
        last_auto_update_check_at: nonnegative(&value["last_auto_update_check_at"]).unwrap_or(0.0),
        update_check_frequency: field(
            value,
            "update_check_frequency",
            UpdateCheckFrequency::Weekly,
        ),
        pending_update: field(value, "pending_update", None),
    }
}

fn read_map<T>(value: &Value, entry: impl Fn(&Value) -> Option<T>) -> BTreeMap<String, T> {
    value
        .as_object()
        .into_iter()
        .flatten()
        .filter_map(|(key, value)| entry(value).map(|v| (key.clone(), v)))
        .collect()
}

fn read_custom_tools(value: &Value) -> CustomToolMetadataConfig {
    let strings = |v: &Value, limit| {
        let mut seen = HashSet::new();
        v.as_array()
            .into_iter()
            .flatten()
            .filter_map(Value::as_str)
            .filter(|s| seen.insert(*s))
            .take(limit)
            .map(String::from)
            .collect()
    };
    CustomToolMetadataConfig {
        sort_mode: field(value, "sort_mode", ToolSortMode::AddedTime),
        order: strings(&value["order"], usize::MAX),
        added_at: read_map(&value["added_at"], nonnegative),
        usage_count: read_map(&value["usage_count"], Value::as_u64),
        recent_tools: strings(&value["recent_tools"], 10),
    }
}

fn read_workspace(value: &Value) -> WorkspaceConfig {
    let defaults = WorkspaceConfig::default();
    let read_ratio = |name| {
        let ratio: f64 = field(value, name, 0.0);
        if ratio.is_finite() && (0.0..=1.0).contains(&ratio) {
            ratio
        } else {
            0.0
        }
    };
    let orientation = match field(value, "orientation", defaults.orientation.clone()).as_str() {
        "portrait" => "portrait".into(),
        "landscape" => "landscape".into(),
        _ => defaults.orientation,
    };
    WorkspaceConfig {
        nav_merged: field(value, "nav_merged", defaults.nav_merged),
        portrait_ratio: read_ratio("portrait_ratio"),
        landscape_ratio: read_ratio("landscape_ratio"),
        orientation_locked: field(value, "orientation_locked", defaults.orientation_locked),
        orientation,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn workspace_defaults_when_section_missing() -> Result<(), DomainError> {
        let config = AppConfigSchema::from_json_value(json!({ "schema_version": 2 }))?;
        assert_eq!(config.workspace, WorkspaceConfig::default());
        assert!(config.workspace.nav_merged);
        assert_eq!(config.workspace.portrait_ratio, 0.0);
        assert_eq!(config.workspace.landscape_ratio, 0.0);
        assert!(!config.workspace.orientation_locked);
        assert_eq!(config.workspace.orientation, "portrait");
        Ok(())
    }

    #[test]
    fn workspace_sanitizes_invalid_values() -> Result<(), DomainError> {
        let config = AppConfigSchema::from_json_value(json!({
            "schema_version": 2,
            "workspace": {
                "nav_merged": false,
                "portrait_ratio": -0.2,
                "landscape_ratio": 1.5,
                "orientation_locked": true,
                "orientation": "diagonal"
            }
        }))?;
        assert_eq!(
            config.workspace,
            WorkspaceConfig {
                nav_merged: false,
                portrait_ratio: 0.0,
                landscape_ratio: 0.0,
                orientation_locked: true,
                orientation: "portrait".into(),
            }
        );

        let valid = AppConfigSchema::from_json_value(json!({
            "schema_version": 2,
            "workspace": {
                "portrait_ratio": 0.65,
                "landscape_ratio": 0.44,
                "orientation": "landscape",
                "recent_command_ids": ["x", "y"]
            }
        }))?;
        assert_eq!(valid.workspace.portrait_ratio, 0.65);
        assert_eq!(valid.workspace.landscape_ratio, 0.44);
        assert_eq!(valid.workspace.orientation, "landscape");
        // Older workspaces may include command history. Ignore it on load and save.
        let saved = json!(valid.workspace);
        assert!(saved.get("recent_command_ids").is_none());
        Ok(())
    }
}
