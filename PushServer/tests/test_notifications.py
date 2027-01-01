import json

from aiohttp.test_utils import TestClient, TestServer

from hausmeister_push.apns import APNsResult
from hausmeister_push.devices import DeviceStore
from hausmeister_push.dispatcher import Dispatcher
from hausmeister_push.notifications import MAX_PAYLOAD, apns_notification
from hausmeister_push.server import create_app
from hausmeister_push.store import RegistrationStore

from .test_server import VALID, FakeHomeAssistant


def test_maps_alert_fields():
    payload, headers = apns_notification({
        "message": "Waschmaschine fertig", "title": "Haushalt", "push_token": "x",
        "registration_info": {"app_id": "a"},
        "data": {"subtitle": "Keller", "tag": "wm", "group": "laundry",
                 "push": {"sound": "default", "badge": 2, "interruption-level": "time-sensitive"}},
    })
    aps = payload["aps"]
    assert aps["alert"] == {"body": "Waschmaschine fertig", "title": "Haushalt", "subtitle": "Keller"}
    assert aps["sound"] == "default" and aps["badge"] == 2 and aps["thread-id"] == "laundry"
    assert aps["interruption-level"] == "time-sensitive" and aps["mutable-content"] == 1
    assert headers == {"apns-push-type": "alert", "apns-priority": "10", "apns-collapse-id": "wm"}
    # The push token and registration info never go to the device.
    assert set(payload["hausmeister"]) == {"message", "title", "data"}


def test_names_the_home():
    payload, _ = apns_notification({"message": "x"}, home="0A")
    assert payload["hausmeister"]["home"] == "0A"


def test_critical_sound():
    payload, _ = apns_notification({"message": "Rauch", "data": {"push": {"sound": {"name": "default", "critical": 1, "volume": 0.5}}}})
    assert payload["aps"]["sound"] == {"critical": 1, "name": "default", "volume": 0.5}
    assert payload["aps"]["interruption-level"] == "critical"


def test_commands_are_silent():
    payload, headers = apns_notification({"message": "request_location_update"})
    assert payload["aps"] == {"content-available": 1}
    assert headers["apns-push-type"] == "background"


def test_kiosk_commands_are_silent():
    for message in ("kiosk_set_brightness", "command_webview"):
        payload, headers = apns_notification({"message": message, "data": {"level": 50}})
        assert payload["aps"] == {"content-available": 1}
        assert payload["hausmeister"]["data"] == {"level": 50}
        assert headers["apns-push-type"] == "background"


def test_oversized_data_is_trimmed():
    payload, _ = apns_notification({"message": "x", "data": {"huge": "y" * 5000, "url": "/lovelace"}})
    assert len(json.dumps(payload, separators=(",", ":"))) <= MAX_PAYLOAD
    assert payload["hausmeister"]["data"] == {"url": "/lovelace"}


class FakeNotifier:
    def __init__(self, result=APNsResult(200)):
        self.sent = []
        self.result = result

    async def send_notification(self, push_token, environment, payload, headers):
        self.sent.append((push_token, environment, payload, headers))
        return self.result


async def make_client(result=APNsResult(200)):
    devices = DeviceStore(None)
    notifier = FakeNotifier(result)
    store = RegistrationStore(None)
    app = create_app(store, Dispatcher(notifier, store), FakeHomeAssistant(), devices, notifier, None)
    client = TestClient(TestServer(app))
    await client.start_server()
    return client, devices, notifier


async def test_register_device_then_home_assistant_notifies():
    client, devices, notifier = await make_client()
    auth = {"Authorization": f"Bearer {VALID}"}
    body = {"device_id": "6B1F2C3D-0000-4000-8000-000000000001", "push_token": "cd" * 32, "environment": "development"}
    response = await client.post("/v1/devices", json=body, headers=auth)
    assert response.status == 200
    registered = await response.json()
    assert registered["push_url"].endswith("/v1/notify")
    # Registering again keeps the token Home Assistant already has.
    again = await (await client.post("/v1/devices", json=body, headers=auth)).json()
    assert again["notify_token"] == registered["notify_token"]

    # What homeassistant/components/mobile_app/notify.py posts to push_url.
    response = await client.post("/v1/notify", json={
        "message": "Hallo", "title": "Test", "push_token": registered["notify_token"],
        "registration_info": {"app_id": "com.example.Hausmeister", "app_version": "1.5", "webhook_id": "abc"},
    })
    assert response.status == 201
    assert (await response.json()) == {"message": "Sent"}
    token, environment, payload, headers = notifier.sent[0]
    assert (token, environment) == ("cd" * 32, "development")
    assert payload["aps"]["alert"]["body"] == "Hallo"
    await client.close()


async def test_notify_rejects_unknown_tokens_with_json():
    client, *_ = await make_client()
    response = await client.post("/v1/notify", json={"message": "x", "push_token": "guess"})
    assert response.status == 404
    assert "errorMessage" in await response.json()
    response = await client.post("/v1/devices", json={"device_id": "a", "push_token": "cd" * 32})
    assert response.status == 401
    await client.close()


async def test_uninstalled_app_removes_device():
    client, devices, _ = await make_client(APNsResult(410, "Unregistered"))
    auth = {"Authorization": f"Bearer {VALID}"}
    token = (await (await client.post("/v1/devices", json={"device_id": "a", "push_token": "cd" * 32}, headers=auth)).json())["notify_token"]
    response = await client.post("/v1/notify", json={"message": "x", "push_token": token})
    assert response.status == 410
    assert len(devices) == 0
    await client.close()
