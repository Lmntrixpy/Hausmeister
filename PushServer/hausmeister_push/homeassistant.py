"""Connection to Home Assistant: state changes over WebSocket, token checks over REST."""

from __future__ import annotations

import asyncio
import hashlib
import logging
import time
from typing import Any, Callable

import aiohttp

log = logging.getLogger(__name__)

StateCallback = Callable[[str, "dict[str, Any] | None"], None]


class HomeAssistant:
    """Keeps a mirror of all entity states and reports every change."""

    def __init__(self, url: str, token: str, session: aiohttp.ClientSession, on_change: StateCallback) -> None:
        self._url = url.rstrip("/")
        self._token = token
        self._session = session
        self._on_change = on_change
        self.states: dict[str, dict[str, Any]] = {}
        self.connected = False
        self._valid_tokens: dict[str, float] = {}

    @property
    def websocket_url(self) -> str:
        base = self._url.replace("https://", "wss://", 1).replace("http://", "ws://", 1)
        return f"{base}/api/websocket"

    async def run(self) -> None:
        """Connects and reconnects forever (backoff up to a minute)."""
        delay = 1.0
        while True:
            try:
                await self._connect_once()
                delay = 1.0
            except asyncio.CancelledError:
                raise
            except AuthError as error:
                log.error("Home Assistant rejected HA_TOKEN: %s", error)
                delay = 60.0
            except Exception as error:  # noqa: BLE001 - reconnect on anything
                log.warning("Home Assistant connection lost: %s", error)
            self.connected = False
            await asyncio.sleep(delay)
            delay = min(delay * 2, 60.0)

    async def _connect_once(self) -> None:
        async with self._session.ws_connect(self.websocket_url, heartbeat=30, max_msg_size=0) as ws:
            message = await ws.receive_json()
            if message.get("type") != "auth_required":
                raise ConnectionError(f"unexpected greeting {message.get('type')}")
            await ws.send_json({"type": "auth", "access_token": self._token})
            message = await ws.receive_json()
            if message.get("type") != "auth_ok":
                raise AuthError(message.get("message", "auth failed"))
            await ws.send_json({"id": 1, "type": "subscribe_events", "event_type": "state_changed"})
            await ws.send_json({"id": 2, "type": "get_states"})
            self.connected = True
            log.info("Connected to Home Assistant")
            async for raw in ws:
                if raw.type != aiohttp.WSMsgType.TEXT:
                    if raw.type in (aiohttp.WSMsgType.CLOSED, aiohttp.WSMsgType.ERROR):
                        break
                    continue
                payload = raw.json()
                for message in payload if isinstance(payload, list) else [payload]:
                    self._handle(message)

    def _handle(self, message: dict[str, Any]) -> None:
        if message.get("type") == "result" and message.get("id") == 2 and message.get("success"):
            # Snapshot after (re)connecting: catches up on changes missed while offline.
            fresh = {s["entity_id"]: s for s in message.get("result") or [] if "entity_id" in s}
            gone = set(self.states) - set(fresh)
            self.states = fresh
            for entity_id, state in fresh.items():
                self._on_change(entity_id, state)
            for entity_id in gone:
                self._on_change(entity_id, None)
        elif message.get("type") == "event":
            data = (message.get("event") or {}).get("data") or {}
            entity_id = data.get("entity_id")
            if not entity_id:
                return
            new_state = data.get("new_state")
            if new_state is None:
                self.states.pop(entity_id, None)
            else:
                self.states[entity_id] = new_state
            self._on_change(entity_id, new_state)

    async def is_valid_token(self, token: str) -> bool:
        """Whether `token` is a valid access token of this Home Assistant (cached 10 min)."""
        key = hashlib.sha256(token.encode()).hexdigest()
        now = time.monotonic()
        self._valid_tokens = {k: t for k, t in self._valid_tokens.items() if t > now}
        if key in self._valid_tokens:
            return True
        try:
            async with self._session.get(
                f"{self._url}/api/", headers={"Authorization": f"Bearer {token}"}, timeout=aiohttp.ClientTimeout(total=10)
            ) as response:
                valid = response.status == 200
        except aiohttp.ClientError as error:
            log.warning("Token check failed: %s", error)
            return False
        if valid:
            self._valid_tokens[key] = now + 600
        return valid


class AuthError(Exception):
    pass
