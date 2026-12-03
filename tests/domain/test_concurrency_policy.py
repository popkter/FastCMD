from dataclasses import FrozenInstanceError

import pytest

from poptools.domain.models.tool import (
    ExecutorDefinition,
    ExecutorKind,
    ToolDefinition,
    ToolSection,
)
from poptools.domain.policies.concurrency import CapacityDecision, ConcurrencyPolicy


def tool(
    tool_id: str, kind: ExecutorKind = ExecutorKind.PROCESS, command: str = "example"
) -> ToolDefinition:
    return ToolDefinition(
        id=tool_id,
        section=ToolSection.CUSTOM,
        title=tool_id,
        executor=ExecutorDefinition(kind=kind, command=command),
    )


def test_start_with_space_in_ordinary_quota_even_when_scrcpy_is_active():
    policy = ConcurrencyPolicy(2)
    assert policy.decide(tool("next"), ["busy"], scrcpy_tool_id="screen") == CapacityDecision(
        "start"
    )


def test_capacity_requests_confirmation_for_the_earliest_ordinary_tool():
    running = ["third-in-catalog", "first-in-catalog"]
    decision = ConcurrencyPolicy(2).decide(tool("new"), running, scrcpy_tool_id="screen")
    assert decision == CapacityDecision("replace", "third-in-catalog")
    assert not decision.can_start
    assert running == ["third-in-catalog", "first-in-catalog"]


@pytest.mark.parametrize("running", [[], ["new"]])
def test_pending_confirmation_blocks_ordinary_tools_until_resolved(running):
    result = ConcurrencyPolicy().decide(tool("new"), running, replacement_pending=True)
    assert result == CapacityDecision("replacement_pending")
    assert not result.can_start


def test_running_tool_conflicts_before_capacity_eviction():
    policy = ConcurrencyPolicy(1)
    assert policy.decide(tool("busy"), ["busy"]) == CapacityDecision("already_running")


def test_scrcpy_slot_is_available_at_full_ordinary_capacity_or_during_confirmation():
    screen = tool("mirror", ExecutorKind.INTERNAL, "ScrCpY")
    decision = ConcurrencyPolicy(1).decide(screen, ["busy"], replacement_pending=True)
    assert decision == CapacityDecision("start_scrcpy")
    assert decision.can_start


@pytest.mark.parametrize("tool_id", ["screen-a", "screen-b"])
def test_scrcpy_conflicts_with_any_active_scrcpy_tool(tool_id):
    screen = tool(tool_id, ExecutorKind.INTERNAL, "scrcpy")
    decision = ConcurrencyPolicy(3).decide(screen, [], scrcpy_tool_id="screen-a")
    assert decision == CapacityDecision("already_running")


@pytest.mark.parametrize(
    ("kind", "command"),
    [
        (ExecutorKind.PROCESS, "scrcpy"),
        (ExecutorKind.INTERNAL, "scrcpy-helper"),
    ],
)
def test_only_internal_scrcpy_uses_the_reserved_slot(kind, command):
    decision = ConcurrencyPolicy(1).decide(tool("candidate", kind, command), ["busy"])
    assert decision == CapacityDecision("replace", "busy")


@pytest.mark.parametrize(("configured", "quota"), [(0, 1), (1, 1), (3, 3), (5, 5), (10, 5)])
def test_configured_ordinary_quota_bounds(configured, quota):
    policy = ConcurrencyPolicy(configured)
    running = [f"tool-{i}" for i in range(quota)]
    assert policy.decide(tool("new"), running[:-1]).can_start
    assert policy.decide(tool("new"), running) == CapacityDecision("replace", running[0])


def test_capacity_check_is_repeatable_and_victim_changes_when_snapshot_changes():
    policy = ConcurrencyPolicy(1)
    candidate = tool("new")
    assert policy.decide(candidate, ["first"]) == policy.decide(candidate, ["first"])
    assert policy.decide(candidate, ["second"]) == CapacityDecision("replace", "second")
    assert policy.decide(candidate, []).can_start
    with pytest.raises(FrozenInstanceError):
        policy.ordinary_limit = 4
