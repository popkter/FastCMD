use std::{collections::BTreeMap, fs, path::Path};

use poptools_domain::{ToolDefinition, ToolRepository, ToolSection};
use serde_json::Value;

use crate::InfraError;

/// An effective snapshot of the bundled definitions and the user's local tools.
pub struct ToolRegistry {
    tools: BTreeMap<String, ToolDefinition>,
}

impl ToolRegistry {
    pub fn load(bundled_dir: &Path, repository: &dyn ToolRepository) -> Result<Self, InfraError> {
        let mut files = Vec::new();
        for entry in fs::read_dir(bundled_dir)? {
            let entry = entry?;
            let path = entry.path();
            if path.extension().is_some_and(|ext| ext == "json") && entry.file_type()?.is_file() {
                files.push(path);
            }
        }
        files.sort();

        let mut bundled = BTreeMap::new();
        for path in files {
            let document: Value = serde_json::from_reader(fs::File::open(&path)?)?;
            let definitions = match document {
                Value::Array(definitions) => definitions,
                single => vec![single],
            };
            for definition in definitions {
                let tool = ToolDefinition::from_json_value(definition)?;
                bundled.insert(tool.id.clone(), tool);
            }
        }
        let mut tools = BTreeMap::new();
        for tool in repository.list_tools()? {
            match (bundled.get(&tool.id), tool.section) {
                // Only an active bundled preset can receive a preset override.
                (Some(base), ToolSection::Preset)
                    if base.section == ToolSection::Preset && base.enabled => {}
                (Some(base), ToolSection::Custom) if base.section == ToolSection::Custom => {}
                (None, ToolSection::Custom) => {}
                _ => continue,
            }
            tools.insert(tool.id.clone(), tool);
        }
        for (id, tool) in bundled {
            if tool.enabled || tool.section != ToolSection::Preset {
                tools.entry(id).or_insert(tool);
            }
        }
        Ok(Self { tools })
    }

    pub fn get(&self, id: &str) -> Option<&ToolDefinition> {
        self.tools.get(id)
    }

    /// Visible tools in the same section, presentation order and title order as v1.
    pub fn all(&self) -> Vec<&ToolDefinition> {
        let mut visible: Vec<_> = self.tools.values().filter(|tool| tool.enabled).collect();
        visible.sort_by_key(|tool| {
            (
                tool.section == ToolSection::Preset,
                tool.presentation.order,
                &tool.title,
            )
        });
        visible
    }
}
