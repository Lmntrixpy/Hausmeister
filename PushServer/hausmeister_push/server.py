"""HTTP API for the app and the process entry point."""

from __future__ import annotations

import asyncio
import logging
import re
import time
from typing import Any, Awaitable, Callable, Protocol

import aiohttp
from aiohttp import web

from . import __version__
from .apns import APNsClient
from .config import Config, ConfigError
from .content import content_state
from .dispatcher import Dispatcher
from .homeassistant import HomeAssistant
from .store import Registration, RegistrationStore

log = logging.getLogger("hausmeister_push")

ENTITY_ID = re.compile(r"^(?!_)[a-z0-9_]+(?<!_)\.[a-z0-9_]+$")
PUSH_TOKEN = re.compile(r"^[0-9a-fA-F]{16,512}$")
ACTIVITY_ID = re.compile(r"^[A-Za-z0-9-]{1,128}$")


class TokenValidator(Protocol):
    connected: bool
    states: dict[str, dict[str, Any]]

    async def is_valid_token(self, token: str) -> bool: ...


def create_app(store: RegistrationStore, dispatcher: Dispatcher, home_assistant: TokenValidator) -> web.Application:
    @web.middleware
    async def authenticate(
        request: web.Request, handler: Callable[[web.Request], Awaitable[web.StreamResponse]]
    ) -> web.StreamResponse:
        if request.path.startswith("/v1/live-activities"):
            header = request.headers.get("Authorization", "")
            token = header[7:] if header.lower().startswith("bearer ") else ""
            if not token or not await home_assistant.is_valid_token(token):
                raise web.HTTPUnauthorized(text="Home Assistant access token required")
        return await handler(request)

    async def health(_: web.Request) -> web.Response:
        return web.json_response(
            {
                "status": "ok",
                "version": __version__,
                "home_assistant": "connected" if home_assistant.connected else "disconnected",
                "activities": len(store),
            }
        )

    async def register(request: web.Request) -> web.Response:
        try:
            body = await request.json()
        except ValueError:
            raise web.HTTPBadRequest(text="JSON body required") from None
        if not isinstance(body, dict):
            raise web.HTTPBadRequest(text="JSON object required")
        activity_id = body.get("activity_id")
        entity_id = body.get("entity_id")
        push_token = body.get("push_token")
        environment = body.get("environment", "production")
        if not isinstance(activity_id, str) or not ACTIVITY_ID.match(activity_id):
            raise web.HTTPBadRequest(text="invalid activity_id")
        if not isinstance(entity_id, str) or not ENTITY_ID.match(entity_id):
            raise web.HTTPBadRequest(text="invalid entity_id")
        if not isinstance(push_token, str) or not PUSH_TOKEN.match(push_token):
            raise web.HTTPBadRequest(text="invalid push_token")
        if environment not in ("development", "production"):
            raise web.HTTPBadRequest(text="environment must be development or production")
        existing = store.get(activity_id)
        store.upsert(
            Registration(
                activity_id=activity_id,
                entity_id=entity_id,
                push_token=push_token.lower(),
                environment=environment,
                created_at=existing.created_at if existing else time.time(),
            )
        )
        if existing is None:
            # The app started the activity with the current state.
            dispatcher.prime(activity_id, content_state(home_assistant.states.get(entity_id)))
        log.info("Registered activity %s for %s", activity_id, entity_id)
        return web.Response(status=204)

    async def unregister(request: web.Request) -> web.Response:
        activity_id = request.match_info["activity_id"]
        if store.remove(activity_id):
            log.info("Unregistered activity %s", activity_id)
        dispatcher.forget(activity_id)
        return web.Response(status=204)

    app = web.Application(middlewares=[authenticate], client_max_size=16 * 1024)
    app.router.add_get("/v1/health", health)
    app.router.add_post("/v1/live-activities", register)
    app.router.add_delete("/v1/live-activities/{activity_id}", unregister)
    return app


async def run(config: Config) -> None:
    store = RegistrationStore(config.data_path)
    apns = APNsClient(config.apns_key, config.apns_key_id, config.apns_team_id, config.bundle_id)
    dispatcher = Dispatcher(apns, store, min_interval=config.min_interval)

    def on_change(entity_id: str, state: dict[str, Any] | None) -> None:
        dispatcher.entity_changed(entity_id, content_state(state))

    async with aiohttp.ClientSession() as session:
        home_assistant = HomeAssistant(config.ha_url, config.ha_token, session, on_change)
        app = create_app(store, dispatcher, home_assistant)
        runner = web.AppRunner(app, access_log=None)
        await runner.setup()
        await web.TCPSite(runner, config.host, config.port).start()
        log.info("Listening on %s:%s, %d activities registered", config.host, config.port, len(store))

        async def prune() -> None:
            while True:
                for registration in store.prune(config.max_age_hours * 3600):
                    dispatcher.forget(registration.activity_id)
                await asyncio.sleep(600)

        try:
            await asyncio.gather(home_assistant.run(), prune())
        finally:
            await runner.cleanup()
            await apns.close()


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(name)s: %(message)s")
    try:
        config = Config.from_env()
    except ConfigError as error:
        raise SystemExit(f"Configuration error: {error}") from None
    try:
        asyncio.run(run(config))
    except KeyboardInterrupt:
        pass
