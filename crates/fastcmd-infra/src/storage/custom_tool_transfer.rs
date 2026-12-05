use fastcmd_domain::{
    strip_parameter_defaults, ExecutorKind, ToolDefinition, ToolOrigin, ToolSection,
};
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::InfraError;

pub const TRANSFER_FORMAT: &str = "fastcmd.custom-script";
const LEGACY_TRANSFER_FORMAT: &str = "poptools.custom-script";
pub const TRANSFER_FORMAT_VERSION: u32 = 1;

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Transfer {
    format: String,
    format_version: u32,
    tool: Value,
}

pub fn encode_custom_tool(tool: &ToolDefinition) -> Result<String, InfraError> {
    if tool.section != ToolSection::Custom {
        return Err(InfraError::Invalid(
            "only custom scripts can be shared".into(),
        ));
    }
    tool.validate()?;
    let mut shared = tool.clone();
    let executor = &mut shared.executor;
    for template in std::iter::once(&mut executor.command)
        .chain(&mut executor.args)
        .chain(executor.cwd.iter_mut())
        .chain(executor.env.values_mut())
    {
        *template = strip_parameter_defaults(template)?;
    }

    let mut tool = serde_json::to_value(shared)?;
    if let Some(parameters) = tool["parameters"].as_array_mut() {
        for fields in parameters.iter_mut().filter_map(Value::as_object_mut) {
            fields.remove("default");
        }
    }
    Ok(serde_json::to_string_pretty(&Transfer {
        format: TRANSFER_FORMAT.into(),
        format_version: TRANSFER_FORMAT_VERSION,
        tool,
    })?)
}

/// Accept the v1 sharing envelope and raw definitions copied by older clients.
pub fn decode_custom_tool(text: &str) -> Result<ToolDefinition, InfraError> {
    let payload: Value = serde_json::from_str(text)?;
    let value = if payload.get("format").is_some() {
        let transfer: Transfer = serde_json::from_value(payload)?;
        if !matches!(
            transfer.format.as_str(),
            TRANSFER_FORMAT | LEGACY_TRANSFER_FORMAT
        ) || transfer.format_version != TRANSFER_FORMAT_VERSION
        {
            return Err(InfraError::Invalid(
                "unsupported custom script format or version".into(),
            ));
        }
        transfer.tool
    } else {
        payload
    };
    let mut tool = ToolDefinition::from_json_value(value)?;
    if tool.schema_version != 1 || tool.section != ToolSection::Custom {
        return Err(InfraError::Invalid("expected a v1 custom script".into()));
    }
    if tool.executor.kind == ExecutorKind::Internal || tool.executor.command.trim().is_empty() {
        return Err(InfraError::Invalid(
            "a custom script needs a nonempty external command".into(),
        ));
    }
    tool.origin = ToolOrigin::Custom;
    tool.editable = true;
    tool.enabled = true;
    Ok(tool)
}
