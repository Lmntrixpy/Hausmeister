# Offene Funktionen

Ideen für spätere Versionen, grob nach Nutzen sortiert. Der Aufwand ist geschätzt: **klein** (eine Ansicht oder
ein Dienst), **mittel** (mehrere Ansichten oder ein neues Protokoll), **groß** (neues Teilsystem).

Bewusst nicht geplant: Automationen, Szenen und Skripte erstellen oder bearbeiten. Das bleibt in Home Assistant.

## Bedienen

- [ ] **Skripte mit Eingabefeldern** (mittel): Skripte mit `fields` sind heute gesperrt, wenn ein Feld Pflicht ist.
      Formular aus den Selektoren bauen (Text, Zahl, Auswahl, Entität, Bereich, Zeit), auch für Kurzbefehle.
- [ ] **Medienbrowser und Lautsprechergruppen** (mittel): `media_player/browse_media`, `play_media`,
      `media_player.join` und `unjoin` in den Details.
- [ ] **Kalender bearbeiten** (mittel): Termine anlegen, ändern und löschen (`calendar/event/create`, `update`,
      `delete`), auch Serien.
- [ ] **To-do vollständig bearbeiten** (klein): Fälligkeit, Beschreibung und Reihenfolge, je nach
      `supported_features` der Liste.
- [ ] **Favoritenseite** (klein): eigene Seite aus gewählten Entitäten, unabhängig von Dashboards. Die Auswahl der
      Watch-Favoriten lässt sich wiederverwenden.

## Assist

- [ ] **Spracheingabe und Sprachausgabe** (mittel): Audio über `assist_pipeline/run` ab Stufe `stt`, Antwort als TTS.
- [ ] **Assist über Siri und Kurzbefehle** (klein): Aktion „Assist fragen“ mit Text und Antwort.
- [ ] **Assist auf der Apple Watch** (mittel): Diktat, Antwort als Text.

## Verbindung

- [ ] **Mehrere Zuhause** (groß): mehrere Server anmelden und wechseln. Widgets, Watch, Push und iCloud-Abgleich
      kennen heute nur einen eigenen Server; der Wechsel zum Demo-Server ist ein Anfang.
- [ ] **Server im Netzwerk finden** (klein): Bonjour (`_home-assistant._tcp`) bei der Einrichtung.
- [ ] **Client-Zertifikate und eigene Header** (mittel): für Server hinter mTLS oder einem Zugangs-Proxy; betrifft
      REST, WebSocket, Bilder, WebView, Widgets und Watch.

## Kameras und Kiosk

- [ ] **WebRTC-Kameras** (groß): geringe Verzögerung über `camera/webrtc/offer`, danach Gegensprechen. Braucht eine
      WebRTC-Bibliothek.
- [ ] **Kiosk fernsteuern** (klein): Benachrichtigungsbefehle für Helligkeit, Dashboard-Wechsel, Neuladen und
      Bildschirmschoner.
- [ ] **Kiosk bei Bewegung wecken** (mittel): über eine Präsenz-Entität oder die Frontkamera.

## Daten und Verwaltung

- [ ] **Verlauf exportieren und vergleichen** (klein): CSV teilen, zwei Zeiträume übereinanderlegen.
- [ ] **Systemseite für Administratoren** (mittel): Protokolle, Backups, Neustart und Updates mit Fortschritt.
- [ ] **Entitäten bearbeiten** (mittel): Name, Symbol, Bereich, Labels, Sichtbarkeit
      (`config/entity_registry/update`).
- [ ] **Filter nach Labels und Kategorien** (klein): in der Entitätenliste und bei Automationen, Szenen und Skripten.
- [ ] **Energie nach Quellen aufteilen** (mittel): „Quellen zusammenfassen“ auch für Verbrauchsgraph und Sankey
      abschaltbar machen; beide fassen heute immer zusammen.
- [ ] **Verteilungsdiagramm wie im Frontend** (mittel): heute vereinfacht.

## System

- [ ] **NFC-Tags** (mittel): lesen und schreiben, Ereignis `tag_scanned`.
- [ ] **Anwesenheit über iBeacons** (mittel): Zonen mit Beacon wie in der offiziellen App.
- [ ] **Fokus-Filter** (klein): Start-Dashboard je Fokus, Fokus als Sensor.
- [ ] **CarPlay** (groß): Szenen, Tore und Schlösser. Braucht eine Freigabe von Apple.
