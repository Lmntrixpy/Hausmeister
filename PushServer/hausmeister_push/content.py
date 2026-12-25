"""The Live Activity content state, exactly as the app encodes it.

Mirrors `EntityActivityAttributes.ContentState` in
`Shared/LiveActivity/EntityActivityAttributes.swift`: the raw state, a few attributes and
the last change as seconds since 1970. Keep `CONTENT_ATTRIBUTES` in sync with
`ContentState.attributeKeys`.
"""

from __future__ import annotations

from datetime import datetime
from typing import Any

CONTENT_ATTRIBUTES = frozenset(
    {
        "friendly_name",
        "icon",
        "unit_of_measurement",
        "device_class",
        "app_name",
        "finishes_at",
        "current_position",
    }
)


def _timestamp(value: Any) -> float | None:
    if not isinstance(value, str):
        return None
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()
    except ValueError:
        return None


def content_state(state: dict[str, Any] | None) -> dict[str, Any]:
    """Content state for a Home Assistant state object (`None`: entity is gone)."""
    if state is None:
        return {"state": "unavailable", "attributes": {}}
    attributes = state.get("attributes") or {}
    content: dict[str, Any] = {
        "state": str(state.get("state", "unknown")),
        "attributes": {k: v for k, v in attributes.items() if k in CONTENT_ATTRIBUTES},
    }
    # Swift omits nil optionals; so do we.
    last_changed = _timestamp(state.get("last_changed"))
    if last_changed is not None:
        content["lastChanged"] = last_changed
    return content
