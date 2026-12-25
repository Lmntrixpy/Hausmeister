"""Registered Live Activities, persisted as JSON so a restart keeps them."""

from __future__ import annotations

import json
import os
import time
from dataclasses import asdict, dataclass
from pathlib import Path


@dataclass(frozen=True)
class Registration:
    activity_id: str
    entity_id: str
    push_token: str
    environment: str  # "development" (sandbox) or "production"
    created_at: float


class RegistrationStore:
    def __init__(self, path: Path | None) -> None:
        self._path = path
        self._items: dict[str, Registration] = {}
        self._load()

    def __len__(self) -> int:
        return len(self._items)

    def upsert(self, registration: Registration) -> None:
        self._items[registration.activity_id] = registration
        self._save()

    def remove(self, activity_id: str) -> Registration | None:
        removed = self._items.pop(activity_id, None)
        if removed is not None:
            self._save()
        return removed

    def get(self, activity_id: str) -> Registration | None:
        return self._items.get(activity_id)

    def for_entity(self, entity_id: str) -> list[Registration]:
        return [r for r in self._items.values() if r.entity_id == entity_id]

    def entity_ids(self) -> set[str]:
        return {r.entity_id for r in self._items.values()}

    def prune(self, max_age_seconds: float, now: float | None = None) -> list[Registration]:
        """Drops registrations older than `max_age_seconds` (the activity has ended)."""
        now = time.time() if now is None else now
        old = [r for r in self._items.values() if now - r.created_at > max_age_seconds]
        for registration in old:
            del self._items[registration.activity_id]
        if old:
            self._save()
        return old

    def _load(self) -> None:
        if self._path is None or not self._path.exists():
            return
        try:
            raw = json.loads(self._path.read_text())
            self._items = {item["activity_id"]: Registration(**item) for item in raw}
        except (OSError, ValueError, TypeError, KeyError):
            self._items = {}

    def _save(self) -> None:
        if self._path is None:
            return
        self._path.parent.mkdir(parents=True, exist_ok=True)
        temporary = self._path.with_suffix(".tmp")
        temporary.write_text(json.dumps([asdict(r) for r in self._items.values()], indent=2))
        os.chmod(temporary, 0o600)  # push tokens are personal data
        temporary.replace(self._path)
