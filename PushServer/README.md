# Hausmeister Push-Server

Hält die Live-Aktivitäten der App aktuell, auch wenn Hausmeister geschlossen ist.

```
Home Assistant ──WebSocket (state_changed)──▶ Push-Server ──APNs (liveactivity)──▶ iPhone
       ▲                                         ▲
       └── prüft Zugriffstoken ◀── App registriert Push-Token der Aktivität (HTTP)
```

- Der Server verbindet sich mit einem **langlebigen Zugriffstoken** per WebSocket mit Home Assistant und
  spiegelt alle Zustände.
- Startet die App eine Live-Aktivität, schickt sie deren **APNs-Push-Token** an den Server
  (`POST /v1/live-activities`). Die Anfrage trägt das normale Home-Assistant-Zugriffstoken der App; der
  Server fragt Home Assistant, ob es gültig ist. Ein eigenes Passwort gibt es nicht.
- Ändert sich die Entität, schickt der Server ein `liveactivity`-Update an APNs. Inhalt: derselbe
  Roh-Zustand, den auch die App sendet (`content.py` ↔ `Shared/LiveActivity/EntityActivityAttributes.swift`).
  Zustandswechsel gehen mit Priorität 10 raus, reine Attributänderungen mit 5; pro Aktivität höchstens ein
  Push alle `MIN_PUSH_INTERVAL` Sekunden (Zwischenstände werden zusammengefasst).
- Beendete Aktivitäten meldet die App ab; Tokens, die APNs ablehnt, und Registrierungen älter als
  12 Stunden werden verworfen.

## Voraussetzungen

- Apple-Developer-Account: ein **APNs-Schlüssel** (.p8) mit Key ID und Team ID, und Push Notifications für
  die App-ID (automatische Signierung richtet das ein, sobald `aps-environment` in den Entitlements steht).
- Der Server muss Home Assistant erreichen, und die App den Server (im LAN oder per Reverse Proxy mit HTTPS
  von außen). Registriert wird nur, während die App läuft; danach braucht nur der Server Verbindung.

## Starten

```sh
cp .env.example .env              # Werte eintragen
cp ~/Downloads/AuthKey_XXXX.p8 AuthKey.p8
docker compose up -d --build
```

Ohne Docker (Python 3.12):

```sh
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
set -a && . ./.env && set +a && .venv/bin/python -m hausmeister_push
```

In der App: **Einstellungen → Dieses Gerät → Live-Aktivitäten**, Adresse eintragen
(z. B. `http://homeassistant.local:8787`) und „Verbindung prüfen“. Live-Aktivitäten, die danach gestartet
werden, aktualisiert der Server.

Debug-Builds aus Xcode (auch im Simulator) bekommen Sandbox-Tokens, TestFlight- und App-Store-Builds
Produktions-Tokens; die App teilt dem Server mit, welche Umgebung gilt.

## API

| Methode | Pfad | Auth | |
|---|---|---|---|
| `GET` | `/v1/health` | – | `{"status", "version", "home_assistant", "activities"}` |
| `POST` | `/v1/live-activities` | `Bearer <HA-Token>` | `{"activity_id", "entity_id", "push_token", "environment"}` → 204 |
| `DELETE` | `/v1/live-activities/<activity_id>` | `Bearer <HA-Token>` | → 204 |

## Tests

```sh
python3 -m venv .venv && .venv/bin/pip install -r requirements-dev.txt
.venv/bin/python -m pytest
```
