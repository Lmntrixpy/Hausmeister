import json

import httpx
import jwt
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec

from hausmeister_push.apns import APNsClient, update_payload


def key_pair():
    private = ec.generate_private_key(ec.SECP256R1())
    pem = private.private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()
    ).decode()
    return pem, private.public_key()


async def test_sends_live_activity_push():
    pem, public = key_pair()
    requests = []

    def handler(request):
        requests.append(request)
        return httpx.Response(200)

    client = APNsClient(pem, "KEY123", "TEAM123", "com.example.Hausmeister", transport=httpx.MockTransport(handler))
    payload = update_payload({"state": "on", "attributes": {}}, now=1000)
    result = await client.send("ab" * 32, "development", payload, 10)
    await client.close()

    assert result.ok
    request = requests[0]
    assert str(request.url) == f"https://api.sandbox.push.apple.com/3/device/{'ab' * 32}"
    assert request.headers["apns-push-type"] == "liveactivity"
    assert request.headers["apns-topic"] == "com.example.Hausmeister.push-type.liveactivity"
    assert request.headers["apns-priority"] == "10"
    assert json.loads(request.content) == {
        "aps": {"timestamp": 1000, "event": "update", "content-state": {"state": "on", "attributes": {}}}
    }
    token = request.headers["authorization"].removeprefix("bearer ")
    assert jwt.get_unverified_header(token)["kid"] == "KEY123"
    assert jwt.decode(token, public, algorithms=["ES256"])["iss"] == "TEAM123"


async def test_reports_unregistered_tokens():
    pem, _ = key_pair()
    transport = httpx.MockTransport(lambda _: httpx.Response(410, json={"reason": "Unregistered"}))
    client = APNsClient(pem, "K", "T", "com.example.Hausmeister", transport=transport)
    result = await client.send("ab" * 32, "production", update_payload({}), 5)
    await client.close()
    assert result.token_invalid


def test_provider_token_is_reused_for_50_minutes():
    pem, _ = key_pair()
    client = APNsClient(pem, "K", "T", "com.example.Hausmeister", transport=httpx.MockTransport(lambda _: httpx.Response(200)))
    first = client.provider_token(now=0)
    assert client.provider_token(now=49 * 60) == first
    assert client.provider_token(now=51 * 60) != first
