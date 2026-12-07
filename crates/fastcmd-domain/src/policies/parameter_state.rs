use crate::{validate_parameter_value, ParameterDefinition, ParameterKind};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::BTreeMap;

fn default_parameter_state_schema_version() -> u32 {
    1
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ParameterStateFile {
    #[serde(default = "default_parameter_state_schema_version")]
    pub schema_version: u32,
    #[serde(default)]
    pub tools: BTreeMap<String, BTreeMap<String, Value>>,
}
impl Default for ParameterStateFile {
    fn default() -> Self {
        Self {
            schema_version: default_parameter_state_schema_version(),
            tools: BTreeMap::new(),
        }
    }
}

fn scalar_string(value: &Value) -> String {
    match value {
        Value::String(s) => s.clone(),
        Value::Null => String::new(),
        other => other.to_string(),
    }
}

fn boolean(value: &Value) -> Option<bool> {
    match value {
        Value::Bool(b) => Some(*b),
        Value::String(s) if s.eq_ignore_ascii_case("true") => Some(true),
        Value::String(s) if s.eq_ignore_ascii_case("false") => Some(false),
        _ => None,
    }
}

pub fn parameter_values_equal(param: &ParameterDefinition, lhs: &Value, rhs: &Value) -> bool {
    if param.kind == ParameterKind::Boolean {
        let normalize = |v: &Value| {
            boolean(v).or_else(|| (v.is_null() || v.as_str() == Some("")).then_some(false))
        };
        match (normalize(lhs), normalize(rhs)) {
            (Some(a), Some(b)) => a == b,
            _ => lhs == rhs,
        }
    } else {
        scalar_string(lhs) == scalar_string(rhs)
    }
}

pub fn normalize_remembered_value(param: &ParameterDefinition, value: &Value) -> Option<Value> {
    match param.kind {
        ParameterKind::AndroidDevice => None,
        ParameterKind::Boolean => boolean(value).map(Value::Bool),
        ParameterKind::Choice | ParameterKind::Radio => {
            let s = value.as_str()?;
            param
                .options
                .iter()
                .any(|o| o.value() == s)
                .then(|| value.clone())
        }
        kind => {
            if value.is_array() || value.is_object() {
                return None;
            }
            let s = scalar_string(value);
            let normalized = Value::String(s.clone());
            match kind {
                ParameterKind::Integer if !s.is_empty() && s.parse::<i64>().is_err() => None,
                ParameterKind::Integer | ParameterKind::Number => {
                    validate_parameter_value(param, &normalized)
                        .ok()
                        .map(|_| normalized)
                }
                _ => Some(normalized),
            }
        }
    }
}

pub fn resolve_effective_parameter_values(
    parameters: &[ParameterDefinition],
    persisted_overrides: Option<&BTreeMap<String, Value>>,
    secret_overrides: Option<&BTreeMap<String, Value>>,
) -> BTreeMap<String, Value> {
    parameters
        .iter()
        .filter(|p| p.kind != ParameterKind::AndroidDevice)
        .map(|p| {
            let overrides = if p.kind == ParameterKind::Secret {
                secret_overrides
            } else {
                persisted_overrides
            };
            let value = overrides
                .and_then(|m| m.get(&p.id))
                .and_then(|v| normalize_remembered_value(p, v))
                .unwrap_or_else(|| {
                    if p.kind == ParameterKind::Boolean {
                        validate_parameter_value(p, &p.default)
                            .unwrap_or_else(|_| p.default.clone())
                    } else {
                        normalize_remembered_value(p, &p.default)
                            .unwrap_or_else(|| p.default.clone())
                    }
                });
            (p.id.clone(), value)
        })
        .collect()
}

pub fn reconcile_parameter_overrides(
    old_params: &[ParameterDefinition],
    new_params: &[ParameterDefinition],
    overrides: &mut BTreeMap<String, Value>,
) -> bool {
    let previous = overrides.clone();
    overrides.retain(|id, val| {
        let Some(new) = new_params.iter().find(|p| p.id == *id) else {
            return false;
        };
        if old_params.iter().find(|p| p.id == *id).is_some_and(|old| {
            old.kind != new.kind || !parameter_values_equal(new, &old.default, &new.default)
        }) {
            return false;
        }
        let Some(normalized) = normalize_remembered_value(new, val) else {
            return false;
        };
        if parameter_values_equal(new, &normalized, &new.default) {
            return false;
        }
        *val = normalized;
        true
    });
    *overrides != previous
}
