import asyncio

import aiohttp
from aiohttp import web
from aiohttp.test_utils import TestServer

from hausmeister_push.homeassistant import HomeAssistant

TOKEN = "long-lived-token"


def fake_home_assistant():
    """Minimal Home Assistant: WebSocket auth, get_states, one state_changed event."""

    async def websocket(request):
        ws = web.WebSocketResponse()
        await ws.prepare(request)
        await ws.send_json({"type": "auth_required"})
        auth = await ws.receive_json()
        if auth.get("access_token") != TOKEN:
            await ws.send_json({"type": "auth_invalid", "message": "bad token"})
            return ws
        await ws.send_json({"type": "auth_ok"})
        for _ in range(2):
            message = await ws.receive_json()
            if message["type"] == "get_states":
                await ws.send_json({"id": message["id"], "type": "result", "success": True,
                                    "result": [{"entity_id": "light.kitchen", "state": "off", "attributes": {}}]})
            else:
                await ws.send_json({"id": message["id"], "type": "result", "success": True, "result": None})
        # Home Assistant may coalesce messages into a list.
        await ws.send_json([{"type": "event", "event": {"data": {
            "entity_id": "light.kitchen", "new_state": {"entity_id": "light.kitchen", "state": "on", "attributes": {}}}}}])
        await asyncio.sleep(5)
        return ws

    async def api(request):
        ok = request.headers.get("Authorization") == "Bearer user-token"
        return web.json_response({"message": "API running."}, status=200 if ok else 401)

    app = web.Application()
    app.router.add_get("/api/websocket", websocket)
    app.router.add_get("/api/", api)
    return TestServer(app)


async def test_follows_states_and_checks_tokens():
    server = fake_home_assistant()
    await server.start_server()
    changes = []
    async with aiohttp.ClientSession() as session:
        url = str(server.make_url("")).rstrip("/")
        home_assistant = HomeAssistant(url, TOKEN, session, lambda entity, state: changes.append((entity, state and state["state"])))
        task = asyncio.create_task(home_assistant.run())
        for _ in range(100):
            if len(changes) >= 2:
                break
            await asyncio.sleep(0.02)
        assert home_assistant.connected
        assert changes == [("light.kitchen", "off"), ("light.kitchen", "on")]
        assert home_assistant.states["light.kitchen"]["state"] == "on"
        assert await home_assistant.is_valid_token("user-token")
        assert not await home_assistant.is_valid_token("someone-else")
        task.cancel()
    await server.close()
