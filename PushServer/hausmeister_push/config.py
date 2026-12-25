"""Configuration from environment variables (see .env.example)."""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path
from typing import Mapping


class ConfigError(Exception):
    pass


@dataclass(frozen=True)
class Config:
    ha_url: str
    ha_token: str
    apns_key: str
    apns_key_id: str
    apns_team_id: str
    bundle_id: str
    host: str = "0.0.0.0"
    port: int = 8787
    data_path: Path = Path("data/registrations.json")
    # Minimum seconds between two pushes to the same activity (later changes are merged).
    min_interval: float = 2.0
    # Live Activities end after at most 12 hours; registrations are dropped after that.
    max_age_hours: float = 12.0
    # Address under which Home Assistant reaches this server (for `push_url`); defaults to
    # the address the app used.
    public_url: str | None = None

    @classmethod
    def from_env(cls, env: Mapping[str, str] = os.environ) -> "Config":
        def required(name: str) -> str:
            value = env.get(name, "").strip()
            if not value:
                raise ConfigError(f"{name} is not set")
            return value

        key = env.get("APNS_KEY", "").strip()
        if not key:
            path = Path(required("APNS_KEY_PATH"))
            try:
                key = path.read_text()
            except OSError as error:
                raise ConfigError(f"APNS_KEY_PATH: {error}") from error

        return cls(
            ha_url=required("HA_URL").rstrip("/"),
            ha_token=required("HA_TOKEN"),
            apns_key=key,
            apns_key_id=required("APNS_KEY_ID"),
            apns_team_id=required("APNS_TEAM_ID"),
            bundle_id=required("APNS_BUNDLE_ID"),
            host=env.get("HOST", "0.0.0.0"),
            port=int(env.get("PORT", "8787")),
            data_path=Path(env.get("DATA_PATH", "data/registrations.json")),
            min_interval=float(env.get("MIN_PUSH_INTERVAL", "2")),
            max_age_hours=float(env.get("MAX_ACTIVITY_AGE_HOURS", "12")),
            public_url=env.get("PUBLIC_URL", "").strip() or None,
        )
