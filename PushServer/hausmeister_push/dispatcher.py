"""Decides when to push which content to which activity.

Per activity, pushes are spaced at least `min_interval` apart; changes in between are
merged and the latest content is sent once the interval is over. A changed `state` is
sent with priority 10 (shown at once), attribute-only changes with priority 5 (which
APNs does not count against the activity's update budget).
"""

from __future__ import annotations

import asyncio
import logging
import time
from dataclasses import dataclass, field
from typing import Any, Callable, Protocol

from .apns import APNsResult, update_payload
from .store import Registration, RegistrationStore

log = logging.getLogger(__name__)


class Sender(Protocol):
    async def send(
        self, push_token: str, environment: str, payload: dict[str, Any], priority: int
    ) -> APNsResult: ...


@dataclass
class _ActivityState:
    sent: dict[str, Any] | None = None
    sent_at: float = float("-inf")
    latest: dict[str, Any] | None = None
    pending: asyncio.Task[None] | None = field(default=None, repr=False)


class Dispatcher:
    def __init__(
        self,
        sender: Sender,
        store: RegistrationStore,
        min_interval: float = 2.0,
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        self._sender = sender
        self._store = store
        self._min_interval = min_interval
        self._clock = clock
        self._activities: dict[str, _ActivityState] = {}

    def prime(self, activity_id: str, content: dict[str, Any]) -> None:
        """The app just showed `content`: no need to push it again."""
        state = self._activities.setdefault(activity_id, _ActivityState())
        state.sent = content
        state.latest = content

    def forget(self, activity_id: str) -> None:
        state = self._activities.pop(activity_id, None)
        if state and state.pending:
            state.pending.cancel()

    def entity_changed(self, entity_id: str, content: dict[str, Any]) -> None:
        for registration in self._store.for_entity(entity_id):
            self._submit(registration, content)

    async def drain(self) -> None:
        """Waits for all scheduled pushes (tests, shutdown)."""
        while tasks := [s.pending for s in self._activities.values() if s.pending]:
            await asyncio.gather(*tasks, return_exceptions=True)

    def _submit(self, registration: Registration, content: dict[str, Any]) -> None:
        state = self._activities.setdefault(registration.activity_id, _ActivityState())
        state.latest = content
        if state.pending is not None:
            return  # the scheduled push will send the latest content
        if content == state.sent:
            return
        delay = max(0.0, state.sent_at + self._min_interval - self._clock())
        state.pending = asyncio.create_task(self._send_later(registration.activity_id, delay))

    async def _send_later(self, activity_id: str, delay: float) -> None:
        if delay > 0:
            await asyncio.sleep(delay)
        state = self._activities.get(activity_id)
        registration = self._store.get(activity_id)
        if state is None or registration is None:
            return
        state.pending = None
        content = state.latest
        if content is None or content == state.sent:
            return
        priority = 10 if state.sent is None or state.sent.get("state") != content.get("state") else 5
        state.sent_at = self._clock()
        result = await self._sender.send(
            registration.push_token, registration.environment, update_payload(content), priority
        )
        if result.ok:
            state.sent = content
        elif result.token_invalid:
            log.info("Activity %s ended (%s), removing it", activity_id, result.reason or result.status)
            self._store.remove(activity_id)
            self._activities.pop(activity_id, None)
