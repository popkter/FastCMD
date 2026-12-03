use std::{collections::BTreeMap, fs, io, path::Path};

use poptools_domain::{AppPaths, DomainError, ThemeCatalogPort, ThemeSummary};
use serde_json::Value;

use crate::InfraError;

const DEFAULT: &str = "material3";
const COLORS: &[&str] = &[
    "primary",
    "primaryForeground",
    "primaryHover",
    "primaryContainer",
    "primaryContainerHover",
    "primaryText",
    "secondary",
    "secondaryForeground",
    "secondaryHover",
    "secondaryContainer",
    "secondaryContainerHover",
    "secondaryText",
    "tertiary",
    "tertiaryForeground",
    "tertiaryHover",
    "tertiaryContainer",
    "tertiaryContainerHover",
    "tertiaryText",
    "surface",
    "surfaceContainerLow",
    "surfaceContainer",
    "surfaceContainerHigh",
    "outline",
    "outlineVariant",
    "textPrimary",
    "textSecondary",
    "success",
    "successForeground",
    "successContainer",
    "tealContainer",
    "teal",
    "errorColor",
    "errorContainer",
    "middlePanel",
    "consoleBackground",
    "consoleText",
    "consoleMuted",
    "consoleHeaderBackground",
    "consoleTag",
    "consoleWarning",
    "consoleError",
    "consoleDivider",
    "buttonDefault",
    "buttonHover",
    "buttonPressed",
    "buttonDisabled",
    "buttonShadow",
    "buttonHighlight",
    "cardSelected",
];
const RADII: &[&str] = &["none", "tiny", "small", "medium", "large", "xlarge", "full"];

/// A validated snapshot. Re-load the catalog to pick up edits in the user's theme directory.
pub struct ThemeCatalog {
    entries: BTreeMap<String, Value>,
}

impl ThemeCatalog {
    pub fn load(bundled_dir: &Path, paths: &AppPaths) -> Result<Self, InfraError> {
        let mut entries = BTreeMap::new();
        entries.insert(
            DEFAULT.to_owned(),
            serde_json::from_str(include_str!("../../../../resources/themes/material3.json"))?,
        );
        for directory in [bundled_dir, &paths.themes_dir()] {
            let files = match fs::read_dir(directory) {
                Ok(files) => files,
                Err(e) if e.kind() == io::ErrorKind::NotFound => continue,
                Err(e) => return Err(e.into()),
            };
            for file in files {
                let file = file?;
                let path = file.path();
                if path.extension().and_then(|s| s.to_str()) != Some("json")
                    || !file.file_type()?.is_file()
                {
                    continue;
                }
                let Some(id) = path.file_stem().and_then(|s| s.to_str()) else {
                    continue;
                };
                if !valid_id(id) || matches!(id, "decade" | "zio") {
                    continue;
                }
                match load_theme(&path) {
                    Ok(value) => {
                        entries.insert(id.to_owned(), value);
                    }
                    Err(err) => {
                        tracing::warn!(path = %path.display(), %err, "skipping invalid theme")
                    }
                }
            }
        }
        Ok(Self { entries })
    }
}

fn valid_id(id: &str) -> bool {
    (1..=64).contains(&id.len())
        && id.as_bytes()[0].is_ascii_alphanumeric()
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}

fn load_theme(path: &Path) -> Result<Value, InfraError> {
    let value: Value = serde_json::from_reader(fs::File::open(path)?)?;
    if value["name"].as_str().map_or(true, |s| s.trim().is_empty()) {
        return Err(InfraError::Invalid("missing theme name".into()));
    }
    for section in ["colors", "darkColors"] {
        for key in COLORS {
            let valid = value[section][*key]
                .as_str()
                .and_then(|s| s.strip_prefix('#'))
                .is_some_and(|s| {
                    matches!(s.len(), 6 | 8) && s.bytes().all(|b| b.is_ascii_hexdigit())
                });
            if !valid {
                return Err(InfraError::Invalid(format!("invalid {section}.{key}")));
            }
        }
    }
    for key in RADII {
        if !value["radius"][*key].as_f64().is_some_and(|n| n >= 0.0) {
            return Err(InfraError::Invalid(format!("invalid radius.{key}")));
        }
    }
    Ok(value)
}

impl ThemeCatalogPort for ThemeCatalog {
    fn list_themes(&self) -> Result<Vec<ThemeSummary>, DomainError> {
        let mut themes: Vec<_> = self
            .entries
            .iter()
            .filter_map(|(id, value)| {
                Some(ThemeSummary {
                    id: id.clone(),
                    name: value["name"].as_str()?.trim().into(),
                })
            })
            .collect();
        themes.sort_by_key(|t| (t.id != DEFAULT, t.id.to_ascii_lowercase()));
        Ok(themes)
    }

    fn resolve(&self, theme_id: &str) -> String {
        if self.entries.contains_key(theme_id) {
            theme_id
        } else {
            DEFAULT
        }
        .to_owned()
    }

    fn theme_config(&self, theme_id: &str) -> Result<Option<Value>, DomainError> {
        Ok(self.entries.get(theme_id).cloned())
    }
}
