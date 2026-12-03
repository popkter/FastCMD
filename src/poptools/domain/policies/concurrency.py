"""Admission decisions for ordinary tools and the separately reserved scrcpy session."""

from __future__ import annotations

from collections.abc import Sequence
from dataclasses import dataclass
from typing import Literal

from poptools.domain.models.tool import ExecutorKind, ToolDefinition


@dataclass(frozen=True)
class CapacityDecision:
    """Only a start decision authorizes launching a process immediately."""

    action: Literal["start", "start_scrcpy", "already_running", "replace", "replacement_pending"]
    victim_id: str | None = None

    @property
    def can_start(self) -> bool:
        return self.action in {"start", "start_scrcpy"}


@dataclass(frozen=True)
class ConcurrencyPolicy:
    ordinary_limit: int = 2

    def __post_init__(self) -> None:
        object.__setattr__(self, "ordinary_limit", max(1, min(5, self.ordinary_limit)))

    def decide(
        self,
        tool: ToolDefinition,
        running_ordinary: Sequence[str],
        *,
        scrcpy_tool_id: str | None = None,
        replacement_pending: bool = False,
    ) -> CapacityDecision:
        """Evaluate a snapshot whose ordinary IDs are ordered from oldest to newest.

        Include starting and stopping sessions until their manager releases them.
        The caller owns replacement confirmation and the process lifecycle.
        """
        executor = tool.executor
        is_scrcpy = (
            executor.kind == ExecutorKind.INTERNAL and executor.command.casefold() == "scrcpy"
        )
        if replacement_pending and not is_scrcpy:
            return CapacityDecision("replacement_pending")
        if tool.id in running_ordinary or tool.id == scrcpy_tool_id:
            return CapacityDecision("already_running")
        if is_scrcpy:
            if scrcpy_tool_id:
                return CapacityDecision("already_running")
            return CapacityDecision("start_scrcpy")
        if len(running_ordinary) >= self.ordinary_limit:
            return CapacityDecision("replace", running_ordinary[0])
        return CapacityDecision("start")
