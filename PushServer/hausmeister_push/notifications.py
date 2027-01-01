"""Turns what `notify.mobile_app_<device>` sends into an APNs payload.

Only what APNs itself needs is mapped here (alert, sound, badge, grouping, interruption
level, silent commands). The full notification goes along under `hausmeister`; the app's
notification service extension reads it with the same parser as local push
(`HANotification` in HACore) for actions and attachments.
"""

from __future__ import annotations

import json
from typing import Any

# Messages that run a command in the app instead of showing something.
COMMANDS = {"clear_notification", "request_location_update", "command_update_sensors", "update_widgets"}
# Commands for kiosk mode, as the app recognises them (`HAKioskCommand`).
KIOSK_PREFIX = "kiosk_"

MAX_PAYLOAD = 4096


def _string(value: Any) -> str | None:
    if value is None:
        return None
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, float) and value.is_integer():
        return str(int(value))
    return str(value)


def is_command(message: str) -> bool:
    name = message.strip().lower()
    return message in COMMANDS or name == "command_webview" or name.startswith(KIOSK_PREFIX)


def apns_notification(body: dict[str, Any], home: str | None = None) -> tuple[dict[str, Any], dict[str, str]]:
    """APNs payload and extra headers (`apns-push-type`, `apns-priority`, collapse id).

    `home` is the app's id of the home that sent the notification (from the `push_url`).
    """
    message = _string(body.get("message")) or ""
    title = _string(body.get("title"))
    data = body.get("data") if isinstance(body.get("data"), dict) else {}
    push = data.get("push") if isinstance(data.get("push"), dict) else {}
    original = {"message": message, "data": data}
    if title:
        original["title"] = title
    if home:
        original["home"] = home

    if is_command(message):
        payload = {"aps": {"content-available": 1}, "hausmeister": original}
        return payload, {"apns-push-type": "background", "apns-priority": "5"}

    alert: dict[str, Any] = {"body": message}
    if title:
        alert["title"] = title
    if subtitle := _string(data.get("subtitle")):
        alert["subtitle"] = subtitle
    aps: dict[str, Any] = {"alert": alert, "mutable-content": 1}

    sound = push.get("sound", data.get("sound"))
    if isinstance(sound, dict):
        if sound.get("critical") in (1, True, "1"):
            aps["sound"] = {"critical": 1, "name": _string(sound.get("name")) or "default",
                            "volume": float(sound.get("volume", 1.0))}
        elif name := _string(sound.get("name")):
            aps["sound"] = name
    elif name := _string(sound):
        aps["sound"] = name
    if isinstance(push.get("badge"), (int, float)) and not isinstance(push.get("badge"), bool):
        aps["badge"] = int(push["badge"])
    level = _string(push.get("interruption-level", push.get("interruption_level")))
    if isinstance(aps.get("sound"), dict):
        level = "critical"
    if level in {"passive", "active", "time-sensitive", "critical"}:
        aps["interruption-level"] = level
    if thread := _string(push.get("thread-id", data.get("group"))):
        aps["thread-id"] = thread

    headers = {"apns-push-type": "alert", "apns-priority": "5" if level == "passive" else "10"}
    if tag := _string(data.get("tag")):
        headers["apns-collapse-id"] = tag[:64]

    payload = {"aps": aps, "hausmeister": original}
    if len(json.dumps(payload, separators=(",", ":")).encode()) > MAX_PAYLOAD:
        # Too much extra data: keep what the extension needs most.
        slim = {k: data[k] for k in ("url", "tag", "group", "actions", "image", "video", "audio", "attachment",
                                     "entity_id", "action_data") if k in data}
        payload["hausmeister"] = {**original, "data": slim}
        if len(json.dumps(payload, separators=(",", ":")).encode()) > MAX_PAYLOAD:
            payload["hausmeister"] = {"message": message, **({"home": home} if home else {})}
    return payload, headers
