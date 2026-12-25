from aiohttp.test_utils import TestClient, TestServer

from hausmeister_push.dispatcher import Dispatcher
from hausmeister_push.server import create_app
from hausmeister_push.store import RegistrationStore

from .test_dispatcher import FakeSender

VALID = "valid-token"


class FakeHomeAssistant:
    connected = True
    states = {"light.kitchen": {"entity_id": "light.kitchen", "state": "on", "attributes": {}}}

    async def is_valid_token(self, token):
        return token == VALID


async def client():
    store = RegistrationStore(None)
    sender = FakeSender()
    dispatcher = Dispatcher(sender, store, min_interval=0)
    app = create_app(store, dispatcher, FakeHomeAssistant())
    test_client = TestClient(TestServer(app))
    await test_client.start_server()
    return test_client, store, dispatcher, sender


BODY = {"activity_id": "A1B2-C3", "entity_id": "light.kitchen", "push_token": "ab" * 32, "environment": "development"}


async def test_health_needs_no_token():
    test_client, *_ = await client()
    response = await test_client.get("/v1/health")
    assert (await response.json())["home_assistant"] == "connected"
    await test_client.close()


async def test_registration_requires_a_valid_home_assistant_token():
    test_client, store, *_ = await client()
    response = await test_client.post("/v1/live-activities", json=BODY, headers={"Authorization": "Bearer nope"})
    assert response.status == 401
    response = await test_client.post("/v1/live-activities", json=BODY)
    assert response.status == 401
    assert len(store) == 0
    await test_client.close()


async def test_register_push_and_unregister():
    test_client, store, dispatcher, sender = await client()
    auth = {"Authorization": f"Bearer {VALID}"}
    response = await test_client.post("/v1/live-activities", json=BODY, headers=auth)
    assert response.status == 204
    assert store.get("A1B2-C3").entity_id == "light.kitchen"

    # Primed with the current state: only a real change is pushed.
    dispatcher.entity_changed("light.kitchen", {"state": "on", "attributes": {}})
    dispatcher.entity_changed("light.kitchen", {"state": "off", "attributes": {}})
    await dispatcher.drain()
    assert [s[2]["state"] for s in sender.sent] == ["off"]

    response = await test_client.delete("/v1/live-activities/A1B2-C3", headers=auth)
    assert response.status == 204
    assert len(store) == 0
    await test_client.close()


async def test_rejects_invalid_input():
    test_client, *_ = await client()
    auth = {"Authorization": f"Bearer {VALID}"}
    for field, value in [("entity_id", "not an id"), ("push_token", "xyz"), ("environment", "staging"), ("activity_id", "../x")]:
        response = await test_client.post("/v1/live-activities", json={**BODY, field: value}, headers=auth)
        assert response.status == 400, field
    await test_client.close()
