use std::collections::{HashMap, HashSet};

use serde::{de, Deserialize, Deserializer, Serialize, Serializer};
use serde_json::Value;

use crate::DomainError;

pub const LEGACY_TOOL_IDS: &[(&str, &str)] = &[
    ("online.colors", "preset.colors"),
    ("local.android.scrcpy", "preset.android.scrcpy"),
];

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ToolOrigin {
    #[default]
    Builtin,
    Override,
    Custom,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ToolSection {
    Preset,
    Custom,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ExecutorKind {
    Internal,
    Process,
    Python,
    Powershell,
    Bash,
    Batch,
    Url,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AndroidDeviceMode {
    #[default]
    Auto,
    Use,
    None,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ParameterKind {
    #[default]
    Text,
    Multiline,
    Integer,
    Number,
    Boolean,
    Choice,
    Radio,
    File,
    Directory,
    AndroidDevice,
    Secret,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ParameterOption {
    pub label: String,
    pub value: String,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(untagged)]
pub enum ParameterChoice {
    String(String),
    Option(ParameterOption),
}

impl ParameterChoice {
    pub fn value(&self) -> &str {
        match self {
            Self::String(value) => value,
            Self::Option(option) => &option.value,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ParameterDefinition {
    #[serde(deserialize_with = "deserialize_parameter_id")]
    pub id: String,
    pub label: String,
    #[serde(default)]
    pub kind: ParameterKind,
    #[serde(default)]
    pub required: bool,
    #[serde(default = "empty_default")]
    pub default: Value,
    #[serde(default)]
    pub placeholder: String,
    #[serde(default)]
    pub options: Vec<ParameterChoice>,
}

fn empty_default() -> Value {
    Value::String(String::new())
}

pub(crate) fn valid_parameter_id(id: &str) -> bool {
    id.chars().any(char::is_alphanumeric) && id.chars().all(|c| c == '_' || c.is_alphanumeric())
}

fn deserialize_parameter_id<'de, D: Deserializer<'de>>(
    deserializer: D,
) -> Result<String, D::Error> {
    let id = String::deserialize(deserializer)?;
    if valid_parameter_id(&id) {
        Ok(id)
    } else {
        Err(de::Error::custom(format!("invalid parameter ID {id:?}")))
    }
}

impl ParameterDefinition {
    pub fn new(id: impl Into<String>, label: impl Into<String>) -> Self {
        Self {
            id: id.into(),
            label: label.into(),
            kind: ParameterKind::Text,
            required: false,
            default: empty_default(),
            placeholder: String::new(),
            options: Vec::new(),
        }
    }

    pub fn validate(&self) -> Result<(), DomainError> {
        if !valid_parameter_id(&self.id) {
            return Err(DomainError::Validation(format!(
                "invalid parameter ID {:?}",
                self.id
            )));
        }
        Ok(())
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ExecutorDefinition {
    pub kind: ExecutorKind,
    pub command: String,
    #[serde(default)]
    pub args: Vec<String>,
    #[serde(default)]
    pub cwd: Option<String>,
    #[serde(default = "default_timeout")]
    pub timeout_seconds: Option<u32>,
    #[serde(default = "default_encoding")]
    pub encoding: String,
    #[serde(default)]
    pub env: HashMap<String, String>,
    #[serde(default)]
    pub requirements: Vec<String>,
    #[serde(default)]
    pub android_device_mode: AndroidDeviceMode,
}

fn default_timeout() -> Option<u32> {
    Some(300)
}

fn default_encoding() -> String {
    "utf-8".into()
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default, deny_unknown_fields)]
pub struct PresentationDefinition {
    pub icon: String,
    pub order: i32,
    pub confirm_before_run: bool,
    pub output_mode: String,
}

impl Default for PresentationDefinition {
    fn default() -> Self {
        Self {
            icon: "terminal".into(),
            order: 100,
            confirm_before_run: false,
            output_mode: "console".into(),
        }
    }
}

// Keep a single wire schema while routing every deserialization through migration
// and validation, including tools nested in a JSON array.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(remote = "Self", deny_unknown_fields)]
pub struct ToolDefinition {
    #[serde(default = "one")]
    pub schema_version: u32,
    pub id: String,
    #[serde(default = "one")]
    pub revision: u32,
    #[serde(default)]
    pub origin: ToolOrigin,
    pub section: ToolSection,
    pub title: String,
    #[serde(default)]
    pub description: String,
    #[serde(default)]
    pub tags: Vec<String>,
    #[serde(default = "enabled")]
    pub editable: bool,
    #[serde(default = "enabled")]
    pub enabled: bool,
    pub executor: ExecutorDefinition,
    #[serde(default)]
    pub parameters: Vec<ParameterDefinition>,
    #[serde(default)]
    pub presentation: PresentationDefinition,
}

fn one() -> u32 {
    1
}

fn enabled() -> bool {
    true
}

impl ToolDefinition {
    pub fn from_json_value(mut value: Value) -> Result<Self, DomainError> {
        let fields = value.as_object_mut().ok_or_else(|| {
            DomainError::Migration("tool definition must be a JSON object".into())
        })?;
        if let Some(id) = fields.get_mut("id") {
            if let Some((_, new_id)) = LEGACY_TOOL_IDS
                .iter()
                .find(|(old, _)| Some(*old) == id.as_str())
            {
                *id = Value::from(*new_id);
            }
        }
        let section = match fields.get("section").and_then(Value::as_str) {
            Some("online") => Some("preset"),
            Some("local") => Some(match fields.get("origin").and_then(Value::as_str) {
                None | Some("builtin") => "preset",
                _ => "custom",
            }),
            _ => None,
        };
        if let Some(section) = section {
            fields.insert("section".into(), Value::from(section));
        }
        let tool = Self::deserialize(value).map_err(|e| DomainError::Validation(e.to_string()))?;
        tool.validate()?;
        Ok(tool)
    }

    pub fn validate_id(id: &str) -> Result<(), DomainError> {
        let bytes = id.as_bytes();
        if bytes.len() > 200
            || !crate::single_path_segment(&format!("{id}.json"))
            || !bytes.first().is_some_and(u8::is_ascii_alphanumeric)
            || !bytes
                .iter()
                .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-'))
        {
            return Err(DomainError::Validation(format!("invalid tool ID {:?}", id)));
        }
        Ok(())
    }

    pub fn validate(&self) -> Result<(), DomainError> {
        Self::validate_id(&self.id)?;
        if self.revision == 0 {
            return Err(DomainError::Validation(
                "tool revision must be positive".into(),
            ));
        }
        if self
            .executor
            .timeout_seconds
            .is_some_and(|n| !(1..=86400).contains(&n))
        {
            return Err(DomainError::Validation(
                "timeout must be between 1 and 86400 seconds".into(),
            ));
        }
        let mut ids = HashSet::new();
        for parameter in &self.parameters {
            parameter.validate()?;
            if !ids.insert(&parameter.id) {
                return Err(DomainError::Validation(format!(
                    "duplicate parameter ID {:?}",
                    parameter.id
                )));
            }
        }
        Ok(())
    }
}

impl<'de> Deserialize<'de> for ToolDefinition {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        Self::from_json_value(Value::deserialize(deserializer)?).map_err(de::Error::custom)
    }
}

impl Serialize for ToolDefinition {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        ToolDefinition::serialize(self, serializer)
    }
}
