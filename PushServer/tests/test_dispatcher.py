import asyncio

from hausmeister_push.apns import APNsResult
from hausmeister_push.dispatcher import Dispatcher
from hausmeister_push.store import Registration, RegistrationStore


class FakeSender:
    def __init__(self, result=APNsResult(200)):
        self.sent = []
        self.result = result

    async def send(self, push_token, environment, payload, priority):
        self.sent.append((push_token, environment, payload["aps"]["content-state"], priority))
        return self.result


def setup(min_interval=0.05, result=APNsResult(200)):
    store = RegistrationStore(None)
    store.upsert(Registration("a1", "light.kitchen", "ab" * 32, "development", 0))
    sender = FakeSender(result)
    return store, sender, Dispatcher(sender, store, min_interval=min_interval)


def on(state="on", brightness=None):
    attributes = {"friendly_name": "Kitchen"}
    if brightness is not None:
        attributes["current_position"] = brightness
    return {"state": state, "attributes": attributes}


async def test_state_change_is_pushed_with_high_priority():
    _, sender, dispatcher = setup()
    dispatcher.entity_changed("light.kitchen", on())
    await dispatcher.drain()
    assert sender.sent == [("ab" * 32, "development", on(), 10)]


async def test_other_entities_and_unchanged_content_are_ignored():
    _, sender, dispatcher = setup()
    dispatcher.prime("a1", on())
    dispatcher.entity_changed("light.kitchen", on())
    dispatcher.entity_changed("light.hall", on("off"))
    await dispatcher.drain()
    assert sender.sent == []


async def test_attribute_change_uses_low_priority():
    _, sender, dispatcher = setup()
    dispatcher.prime("a1", on(brightness=10))
    dispatcher.entity_changed("light.kitchen", on(brightness=20))
    await dispatcher.drain()
    assert [s[3] for s in sender.sent] == [5]


async def test_bursts_are_merged_into_the_latest_content():
    _, sender, dispatcher = setup(min_interval=0.1)
    dispatcher.entity_changed("light.kitchen", on(brightness=1))
    await asyncio.sleep(0.01)  # first push goes out immediately
    for value in (2, 3, 4):
        dispatcher.entity_changed("light.kitchen", on(brightness=value))
    await dispatcher.drain()
    assert [s[2]["attributes"]["current_position"] for s in sender.sent] == [1, 4]


async def test_invalid_token_removes_the_registration():
    store, sender, dispatcher = setup(result=APNsResult(410, "Unregistered"))
    dispatcher.entity_changed("light.kitchen", on())
    await dispatcher.drain()
    assert store.get("a1") is None
