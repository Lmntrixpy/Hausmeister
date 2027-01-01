# Hausmeister push server

Delivers notifications from `notify.mobile_app_<device>` and keeps the app's Live Activities up to date, even when
Hausmeister is closed. It takes the place of the official app's push relay, which Hausmeister can't use because that relay
is tied to the official app's APNs certificates.

The server is optional. While the app is connected, notifications and Live Activities work without it.

## Requirements

- An Apple Developer account with an **APNs key** (.p8), its key ID and your team ID, and push notifications enabled for
  the app ID. Automatic signing sets up the latter once `aps-environment` is in the entitlements.
- The server must be able to reach Home Assistant, and the app must be able to reach the server, on the local network or
  from outside through a reverse proxy with HTTPS. The app only registers while it is running; after that, only the server
  needs a connection.

## Installation

With Docker:

```sh
cp .env.example .env              # fill in your values
cp ~/Downloads/AuthKey_XXXX.p8 AuthKey.p8
docker compose up -d --build
```

Without Docker (Python 3.12):

```sh
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
set -a && . ./.env && set +a && .venv/bin/python -m hausmeister_push
```

All settings are explained in [`.env.example`](.env.example). Without Docker, set `APNS_KEY_PATH` to the actual location
of your key.

### Connecting the app

1. In the app, open **Settings → This device → Live Activities**.
2. Enter the server's address, for example `http://homeassistant.local:8787`, and tap “Check connection”.

The server updates Live Activities started from then on. The app registers the device for notifications the next time it
starts.

With several homes in the app, each home needs its own push server, because a server is tied to one Home Assistant. The
address is set for the home that is open.

If Home Assistant reaches the server at a different address than the app does, for example inside the same Docker network,
set `PUBLIC_URL`.

Debug builds from Xcode (including the simulator) get sandbox tokens; TestFlight and App Store builds get production
tokens. The app tells the server which environment applies.

## How it works

### Notifications

```
notify.mobile_app_iphone ──POST push_url──▶ push server ──APNs (alert)──▶ iPhone ──▶ notification service
```

- The app registers its APNs device token (`POST /v1/devices`, with the Home Assistant token) and receives a random
  `notify_token` and the `push_url`. It adds both to its mobile app registration (`app_data.push_token` / `push_url`).
  The server never passes the APNs token on to Home Assistant.
- Home Assistant sends notifications to `POST /v1/notify`, without authentication, as with the official relay. Unknown
  `notify_token`s are rejected. The server sets title, text, sound, badge, group, interruption level and `tag` (collapse
  ID) for APNs and includes the whole message under `hausmeister`. The app's notification service extension builds actions
  and attachments from it. Commands such as `request_location_update` are sent as silent pushes.
- The app adds `?home=<id>` to the `push_url`. The server passes the value on as `hausmeister.home`, so that the app knows
  which of its homes a notification belongs to.
- While the app is connected, Home Assistant delivers notifications directly over the WebSocket connection (“local
  push”), and the push server isn't needed.

### Live Activities

```
Home Assistant ──WebSocket (state_changed)──▶ push server ──APNs (liveactivity)──▶ iPhone
       ▲                                         ▲
       └── validates access token ◀── app registers the activity's push token (HTTP)
```

- The server connects to Home Assistant over WebSocket with a **long-lived access token** and mirrors all states.
- When the app starts a Live Activity, it sends the activity's **APNs push token** to the server
  (`POST /v1/live-activities`). The request carries the app's regular Home Assistant access token, and the server asks Home
  Assistant whether it is valid. There is no separate password.
- When the entity changes, the server sends a `liveactivity` update to APNs. It contains the same raw state that the app
  sends (`content.py` ↔ `Shared/LiveActivity/EntityActivityAttributes.swift`). State changes are sent with priority 10,
  attribute-only changes with 5. Each activity gets at most one push every `MIN_PUSH_INTERVAL` seconds; changes in between
  are combined.
- The app unregisters activities that have ended. Tokens rejected by APNs and registrations older than 12 hours
  (`MAX_ACTIVITY_AGE_HOURS`) are discarded.

## API

| Method | Path | Authentication | Body and response |
|---|---|---|---|
| `GET` | `/v1/health` | – | → `{"status", "version", "home_assistant", "activities"}` |
| `POST` | `/v1/live-activities` | `Bearer <HA token>` | `{"activity_id", "entity_id", "push_token", "environment"}` → 204 |
| `DELETE` | `/v1/live-activities/<activity_id>` | `Bearer <HA token>` | → 204 |
| `POST` | `/v1/devices` | `Bearer <HA token>` | `{"device_id", "push_token", "environment"}` → `{"notify_token", "push_url"}` |
| `DELETE` | `/v1/devices/<device_id>` | `Bearer <HA token>` | → 204 |
| `POST` | `/v1/notify` | `push_token` in the body | Format of `homeassistant/components/mobile_app/notify.py` → 201 |

## Tests

```sh
python3 -m venv .venv && .venv/bin/pip install -r requirements-dev.txt
.venv/bin/python -m pytest
```

## License

[PolyForm Noncommercial License 1.0.0](../LICENSE), like the rest of the project.
