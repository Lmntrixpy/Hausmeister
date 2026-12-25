"""Devices that receive notifications from `notify.mobile_app_<device>`.

The app registers its APNs device token here and gets an opaque `notify_token` back,
which it gives Home Assistant as `push_token`. Home Assistant calls `/v1/notify`
without authentication (as with the official relay), so the APNs token itself never
leaves the push server and an unknown `notify_token` is simply rejected.
"""

from __future__ import annotations

import json
import os
import secrets
import time
from dataclasses import asdict, dataclass, replace
from pathlib import Path


@dataclass(frozen=True)
class Device:
    device_id: str
    apns_token: str
    environment: str
    notify_token: str
    updated_at: float


class DeviceStore:
    def __init__(self, path: Path | None) -> None:
        self._path = path
        self._by_id: dict[str, Device] = {}
        self._load()

    def __len__(self) -> int:
        return len(self._by_id)

    def register(self, device_id: str, apns_token: str, environment: str) -> Device:
        """Adds or updates a device; its `notify_token` stays the same across updates."""
        existing = self._by_id.get(device_id)
        device = (
            replace(existing, apns_token=apns_token, environment=environment, updated_at=time.time())
            if existing
            else Device(device_id, apns_token, environment, secrets.token_urlsafe(32), time.time())
        )
        self._by_id[device_id] = device
        self._save()
        return device

    def by_notify_token(self, notify_token: str) -> Device | None:
        for device in self._by_id.values():
            if secrets.compare_digest(device.notify_token, notify_token):
                return device
        return None

    def remove(self, device_id: str) -> None:
        if self._by_id.pop(device_id, None) is not None:
            self._save()

    def _load(self) -> None:
        if self._path is None or not self._path.exists():
            return
        try:
            self._by_id = {d["device_id"]: Device(**d) for d in json.loads(self._path.read_text())}
        except (OSError, ValueError, TypeError, KeyError):
            self._by_id = {}

    def _save(self) -> None:
        if self._path is None:
            return
        self._path.parent.mkdir(parents=True, exist_ok=True)
        temporary = self._path.with_suffix(".tmp")
        temporary.write_text(json.dumps([asdict(d) for d in self._by_id.values()], indent=2))
        os.chmod(temporary, 0o600)
        temporary.replace(self._path)
