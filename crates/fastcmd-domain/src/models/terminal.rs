use crate::DomainError;
use serde::{de::Error as _, Deserialize, Deserializer, Serialize};
use serde_json::Value;

pub const TERMINAL_GROUP_COLORS: &[&str] = &[
    "slate", "blue", "red", "amber", "green", "pink", "purple", "teal",
];

fn title<'de, D: Deserializer<'de>>(input: D) -> Result<String, D::Error> {
    Ok(short_title(&String::deserialize(input)?))
}

fn short_title(title: &str) -> String {
    title.chars().take(60).collect()
}

fn directory<'de, D: Deserializer<'de>>(input: D) -> Result<String, D::Error> {
    let dir = String::deserialize(input)?;
    check_directory(&dir).map_err(D::Error::custom)?;
    Ok(dir)
}

fn check_directory(dir: &str) -> Result<(), DomainError> {
    if dir.contains('\0') {
        return Err(DomainError::Path("terminal directory contains NUL".into()));
    }
    Ok(())
}

fn slate() -> String {
    "slate".into()
}

fn default_true() -> bool {
    true
}

fn color<'de, D: Deserializer<'de>>(input: D) -> Result<String, D::Error> {
    Ok(group_color(&Value::deserialize(input)?))
}

fn group_color(value: &Value) -> String {
    value
        .as_str()
        .filter(|name| TERMINAL_GROUP_COLORS.contains(name))
        .unwrap_or("slate")
        .into()
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct TerminalTabSpec {
    #[serde(deserialize_with = "title")]
    pub title: String,
    #[serde(deserialize_with = "directory")]
    pub directory: String,
    pub active: bool,
}

impl TerminalTabSpec {
    pub fn validate(&self) -> Result<(), DomainError> {
        if self.title.chars().count() > 60 {
            return Err(DomainError::Validation(
                "terminal title exceeds 60 characters".into(),
            ));
        }
        check_directory(&self.directory)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TerminalGroupSpec {
    #[serde(default)]
    pub collapsed: bool,
    #[serde(default = "default_true")]
    pub persistent: bool,
    #[serde(default, deserialize_with = "title")]
    pub title: String,
    #[serde(default = "slate", deserialize_with = "color")]
    pub color: String,
    #[serde(default)]
    pub tabs: Vec<TerminalTabSpec>,
}

impl Default for TerminalGroupSpec {
    fn default() -> Self {
        Self {
            collapsed: false,
            persistent: true,
            title: String::new(),
            color: slate(),
            tabs: Vec::new(),
        }
    }
}

impl TerminalGroupSpec {
    pub(super) fn restore(group: &Value) -> Option<Self> {
        let title = short_title(group["title"].as_str().unwrap_or(""));
        let color = group_color(&group["color"]);
        let persistent = group
            .get("persistent")
            .and_then(Value::as_bool)
            .unwrap_or(!(title.is_empty() && color == "slate"));
        let tabs = group["tabs"]
            .as_array()?
            .iter()
            .filter(|tab| tab.is_object())
            .map(|tab| {
                let directory = tab["directory"].as_str().unwrap_or("");
                TerminalTabSpec {
                    title: short_title(tab["title"].as_str().unwrap_or("")),
                    directory: if check_directory(directory).is_ok() {
                        directory.into()
                    } else {
                        String::new()
                    },
                    active: tab["active"].as_bool().unwrap_or(false),
                }
            })
            .collect::<Vec<_>>();
        Some(Self {
            collapsed: group["collapsed"].as_bool().unwrap_or(false),
            persistent,
            title,
            color,
            tabs,
        })
    }

    pub fn validate(&self) -> Result<(), DomainError> {
        if self.title.chars().count() > 60 || !TERMINAL_GROUP_COLORS.contains(&self.color.as_str())
        {
            return Err(DomainError::Validation(
                "invalid terminal group title or color".into(),
            ));
        }
        self.tabs.iter().try_for_each(TerminalTabSpec::validate)
    }
}
