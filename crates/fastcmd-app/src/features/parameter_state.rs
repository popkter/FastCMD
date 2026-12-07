use super::scripts::WorkspaceCatalog;
use crate::{AppError, AppResult};
use fastcmd_domain::{
    normalize_remembered_value, parameter_values_equal, reconcile_parameter_overrides,
    resolve_effective_parameter_values, AppPaths, ParameterDefinition, ParameterKind,
    ParameterStateFile,
};
use fastcmd_infra::storage::parameter_state_store::ParameterStateStore;
use parking_lot::RwLock;
use serde_json::Value;
use std::{collections::BTreeMap, sync::Arc};

type Values = BTreeMap<String, Value>;
type Tools = BTreeMap<String, Values>;

pub struct ParameterStateService {
    store: ParameterStateStore,
    catalog: Arc<WorkspaceCatalog>,
    persisted: RwLock<Tools>,
    ephemeral_secrets: RwLock<Tools>,
}

fn prune(tools: &mut Tools, id: &str) {
    if tools.get(id).is_some_and(BTreeMap::is_empty) {
        tools.remove(id);
    }
}

impl ParameterStateService {
    pub fn new(paths: &AppPaths, catalog: Arc<WorkspaceCatalog>) -> AppResult<Self> {
        let store = ParameterStateStore::new(paths);
        let mut state = store.load()?;
        let original = state.tools.clone();
        state.tools.retain(|id, values| {
            let Some(tool) = catalog.get(id) else {
                return false;
            };
            values.retain(|key, _| {
                tool.parameters
                    .iter()
                    .any(|p| p.id == *key && p.kind != ParameterKind::Secret)
            });
            reconcile_parameter_overrides(&[], &tool.parameters, values);
            !values.is_empty()
        });
        if state.tools != original {
            store.save(&state)?;
        }
        Ok(Self {
            store,
            catalog,
            persisted: RwLock::new(state.tools),
            ephemeral_secrets: RwLock::default(),
        })
    }

    // Hold the catalog read lock through mutations; catalog lifecycle hooks run
    // under its write lock and never acquire it recursively.
    pub fn effective_values(&self, tool_id: &str) -> AppResult<Values> {
        let registry = self.catalog.registry.read();
        let tool = registry
            .get(tool_id)
            .ok_or_else(|| AppError::NotFound(tool_id.into()))?;
        let persisted = self.persisted.read();
        let secrets = self.ephemeral_secrets.read();
        Ok(resolve_effective_parameter_values(
            &tool.parameters,
            persisted.get(tool_id),
            secrets.get(tool_id),
        ))
    }

    fn mutate(&self, tool_id: &str, f: impl FnOnce(&mut Values, &mut Values)) -> AppResult<()> {
        let mut persisted = self.persisted.write();
        let mut secrets = self.ephemeral_secrets.write();
        let mut next = persisted.clone();
        let mut next_secrets = secrets.get(tool_id).cloned().unwrap_or_default();
        f(next.entry(tool_id.into()).or_default(), &mut next_secrets);
        prune(&mut next, tool_id);
        if *persisted != next {
            self.store.save(&ParameterStateFile {
                tools: next.clone(),
                ..Default::default()
            })?;
            *persisted = next;
        }
        if next_secrets.is_empty() {
            secrets.remove(tool_id);
        } else {
            secrets.insert(tool_id.into(), next_secrets);
        }
        Ok(())
    }

    pub fn set_values(&self, tool_id: &str, values: &Values) -> AppResult<Values> {
        {
            let registry = self.catalog.registry.read();
            let tool = registry
                .get(tool_id)
                .ok_or_else(|| AppError::NotFound(tool_id.into()))?;
            self.mutate(tool_id, |persisted, secrets| {
                for (id, value) in values {
                    let Some(param) = tool.parameters.iter().find(|p| p.id == *id) else {
                        continue;
                    };
                    let target = if param.kind == ParameterKind::Secret {
                        persisted.remove(id);
                        &mut *secrets
                    } else {
                        &mut *persisted
                    };
                    let Some(normalized) = normalize_remembered_value(param, value) else {
                        continue;
                    };
                    if parameter_values_equal(param, &normalized, &param.default) {
                        target.remove(id);
                    } else {
                        target.insert(id.clone(), normalized);
                    }
                }
            })?;
        }
        self.effective_values(tool_id)
    }

    pub fn reset_values(&self, tool_id: &str, parameter_id: Option<&str>) -> AppResult<Values> {
        {
            let registry = self.catalog.registry.read();
            registry
                .get(tool_id)
                .ok_or_else(|| AppError::NotFound(tool_id.into()))?;
            self.mutate(tool_id, |persisted, secrets| {
                if let Some(id) = parameter_id {
                    persisted.remove(id);
                    secrets.remove(id);
                } else {
                    persisted.clear();
                    secrets.clear();
                }
            })?;
        }
        self.effective_values(tool_id)
    }

    pub fn clear_saved_defaults<'a>(
        &self,
        tool_id: &str,
        param_ids: impl IntoIterator<Item = &'a str>,
    ) -> AppResult<()> {
        self.mutate(tool_id, |persisted, secrets| {
            for id in param_ids {
                persisted.remove(id);
                secrets.remove(id);
            }
        })
    }

    pub fn reconcile_tool_update(
        &self,
        tool_id: &str,
        old_params: &[ParameterDefinition],
        new_params: &[ParameterDefinition],
    ) -> AppResult<()> {
        self.mutate(tool_id, |persisted, secrets| {
            reconcile_parameter_overrides(old_params, new_params, persisted);
            reconcile_parameter_overrides(old_params, new_params, secrets);
            persisted.retain(|id, _| {
                new_params
                    .iter()
                    .any(|p| p.id == *id && p.kind != ParameterKind::Secret)
            });
            secrets.retain(|id, _| {
                new_params
                    .iter()
                    .any(|p| p.id == *id && p.kind == ParameterKind::Secret)
            });
        })
    }

    pub fn remove_tool(&self, tool_id: &str) -> AppResult<()> {
        self.mutate(tool_id, |persisted, secrets| {
            persisted.clear();
            secrets.clear();
        })
    }
}
