"""Sends Live Activity updates to Apple Push Notification service (HTTP/2, token auth)."""

from __future__ import annotations

import json
import logging
import time
from dataclasses import dataclass
from typing import Any

import httpx
import jwt

log = logging.getLogger(__name__)

HOSTS = {
    "development": "https://api.sandbox.push.apple.com",
    "production": "https://api.push.apple.com",
}

# Provider tokens are valid for an hour; Apple rejects refreshing more than every 20 minutes.
TOKEN_LIFETIME = 50 * 60


@dataclass(frozen=True)
class APNsResult:
    status: int
    reason: str | None = None

    @property
    def ok(self) -> bool:
        return self.status == 200

    @property
    def token_invalid(self) -> bool:
        """The activity ended or the token belongs to another app/environment: forget it."""
        return self.status == 410 or self.reason in {
            "BadDeviceToken",
            "Unregistered",
            "DeviceTokenNotForTopic",
            "ExpiredToken",
        }


def update_payload(content_state: dict[str, Any], now: float | None = None) -> dict[str, Any]:
    return {
        "aps": {
            "timestamp": int(time.time() if now is None else now),
            "event": "update",
            "content-state": content_state,
        }
    }


class APNsClient:
    def __init__(
        self,
        key: str,
        key_id: str,
        team_id: str,
        bundle_id: str,
        transport: httpx.AsyncBaseTransport | None = None,
    ) -> None:
        self._key = key
        self._key_id = key_id
        self._team_id = team_id
        self.topic = f"{bundle_id}.push-type.liveactivity"
        self.app_topic = bundle_id
        self._token: tuple[str, float] | None = None
        self._client = httpx.AsyncClient(http2=transport is None, transport=transport, timeout=15)

    async def close(self) -> None:
        await self._client.aclose()

    def provider_token(self, now: float | None = None) -> str:
        now = time.time() if now is None else now
        if self._token is None or now - self._token[1] > TOKEN_LIFETIME:
            token = jwt.encode(
                {"iss": self._team_id, "iat": int(now)},
                self._key,
                algorithm="ES256",
                headers={"kid": self._key_id},
            )
            self._token = (token, now)
        return self._token[0]

    async def send(
        self, push_token: str, environment: str, payload: dict[str, Any], priority: int
    ) -> APNsResult:
        """A Live Activity update."""
        return await self.post(push_token, environment, payload, {
            "apns-push-type": "liveactivity",
            "apns-topic": self.topic,
            "apns-priority": str(priority),
        })

    async def send_notification(
        self, push_token: str, environment: str, payload: dict[str, Any], headers: dict[str, str]
    ) -> APNsResult:
        """A regular (alert or background) notification to the app."""
        return await self.post(push_token, environment, payload, {"apns-topic": self.app_topic, **headers})

    async def post(
        self, push_token: str, environment: str, payload: dict[str, Any], headers: dict[str, str]
    ) -> APNsResult:
        url = f"{HOSTS[environment]}/3/device/{push_token}"
        headers = {"authorization": f"bearer {self.provider_token()}", **headers}
        try:
            response = await self._client.post(url, content=json.dumps(payload, separators=(",", ":")), headers=headers)
        except httpx.HTTPError as error:
            log.warning("APNs request failed: %s", error)
            return APNsResult(status=0, reason=str(error))
        reason = None
        if response.status_code != 200:
            try:
                reason = response.json().get("reason")
            except ValueError:
                reason = response.text or None
            if reason in {"ExpiredProviderToken", "InvalidProviderToken"}:
                self._token = None
            log.warning("APNs rejected push (%s): %s", response.status_code, reason)
        return APNsResult(status=response.status_code, reason=reason)
