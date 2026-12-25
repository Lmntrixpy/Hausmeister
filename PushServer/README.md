# Hausmeister Push-Server

Stellt Benachrichtigungen von `notify.mobile_app_<gerät>` zu und hält die Live-Aktivitäten der App aktuell,
auch wenn Hausmeister geschlossen ist. Er übernimmt damit die Rolle des Push-Relays der offiziellen App, das
Hausmeister nicht nutzen kann (es ist an die APNs-Zertifikate der offiziellen App gebunden).

## Benachrichtigungen

```
notify.mobile_app_iphone ──POST push_url──▶ Push-Server ──APNs (alert)──▶ iPhone ──▶ Notification-Service
```

- Die App meldet ihr APNs-Gerätetoken an (`POST /v1/devices`, mit dem Home-Assistant-Token) und bekommt ein
  zufälliges `notify_token` und die `push_url` zurück. Beides trägt sie in ihre Mobile-App-Registrierung ein
  (`app_data.push_token` / `push_url`). Das APNs-Token selbst verlässt den Server nicht.
- Home Assistant schickt Benachrichtigungen an `POST /v1/notify` (ohne Anmeldung, wie beim offiziellen
  Relay); unbekannte `notify_token` werden abgewiesen. Der Server setzt Titel, Text, Ton, Badge, Gruppe,
  Unterbrechungsstufe und `tag` (Collapse-ID) für APNs und gibt die ganze Nachricht unter `hausmeister` mit;
  Aktionen und Anhänge baut die Notification-Service-Erweiterung der App. Befehle wie
  `request_location_update` gehen als stille Pushes raus.
- Solange die App verbunden ist, liefert Home Assistant Benachrichtigungen direkt über die WebSocket-Verbindung
  („local push“); der Push-Server wird dann nicht gebraucht.

## Live-Aktivitäten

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
werden, aktualisiert der Server; beim nächsten Start meldet die App ihr Gerät für Benachrichtigungen an.
Erreicht Home Assistant den Server unter einer anderen Adresse als die App (z. B. im selben Docker-Netz),
`PUBLIC_URL` setzen.

Debug-Builds aus Xcode (auch im Simulator) bekommen Sandbox-Tokens, TestFlight- und App-Store-Builds
Produktions-Tokens; die App teilt dem Server mit, welche Umgebung gilt.

## API

| Methode | Pfad | Auth | |
|---|---|---|---|
| `GET` | `/v1/health` | – | `{"status", "version", "home_assistant", "activities"}` |
| `POST` | `/v1/live-activities` | `Bearer <HA-Token>` | `{"activity_id", "entity_id", "push_token", "environment"}` → 204 |
| `DELETE` | `/v1/live-activities/<activity_id>` | `Bearer <HA-Token>` | → 204 |
| `POST` | `/v1/devices` | `Bearer <HA-Token>` | `{"device_id", "push_token", "environment"}` → `{"notify_token", "push_url"}` |
| `DELETE` | `/v1/devices/<device_id>` | `Bearer <HA-Token>` | → 204 |
| `POST` | `/v1/notify` | `push_token` im Body | Format von `homeassistant/components/mobile_app/notify.py` → 201 |

## Tests

```sh
python3 -m venv .venv && .venv/bin/pip install -r requirements-dev.txt
.venv/bin/python -m pytest
```
