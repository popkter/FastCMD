use poptools_domain::{CapacityDecision, ConcurrencyPolicy, DomainError, ToolDefinition};
use serde_json::json;

fn tool(id: &str, kind: &str, command: &str) -> Result<ToolDefinition, DomainError> {
    ToolDefinition::from_json_value(json!({
        "id": id, "title": id, "section": "custom",
        "executor": { "kind": kind, "command": command }
    }))
}

#[test]
fn ordinary_limit_is_clamped_and_the_oldest_active_tool_is_selected() -> Result<(), DomainError> {
    assert_eq!(ConcurrencyPolicy::new(0).ordinary_limit(), 1);
    assert_eq!(ConcurrencyPolicy::new(usize::MAX).ordinary_limit(), 5);
    let policy = ConcurrencyPolicy::new(2);
    let ordinary = tool("next", "process", "scrcpy")?;
    let active = ["z-first".to_owned(), "a-second".to_owned()];
    assert_eq!(
        policy.decide(&ordinary, &active[..1], true, false),
        CapacityDecision::Start
    );
    assert_eq!(
        policy.decide(&ordinary, &active, true, false),
        CapacityDecision::Replace {
            victim_id: active[0].clone()
        }
    );
    let duplicate = tool(&active[1], "process", "ordinary")?;
    assert_eq!(
        policy.decide(&duplicate, &active, false, false),
        CapacityDecision::AlreadyRunning
    );
    Ok(())
}

#[test]
fn replacement_confirmation_only_blocks_ordinary_starts() -> Result<(), DomainError> {
    let policy = ConcurrencyPolicy::new(1);
    let ordinary = tool("next", "process", "run")?;
    let scrcpy = tool("preset.android.scrcpy", "internal", "ScRcPy")?;
    let active = ["first".to_owned()];
    assert_eq!(
        policy.decide(&ordinary, &active, false, true),
        CapacityDecision::ReplacementPending
    );
    assert_eq!(
        policy.decide(&ordinary, &[], true, false),
        CapacityDecision::Start
    );
    assert_eq!(
        policy.decide(&scrcpy, &active, false, true),
        CapacityDecision::StartScrcpy
    );
    assert_eq!(
        policy.decide(&scrcpy, &[], true, false),
        CapacityDecision::AlreadyRunning
    );
    Ok(())
}
