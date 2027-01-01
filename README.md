# Hausmeister

Eine native iOS- und iPadOS-App für [Home Assistant](https://www.home-assistant.io), die deine vorhandenen
Lovelace-Dashboards live lädt und mit SwiftUI darstellt. Sie ist kein Web-Wrapper: Layout, Reihenfolge und
Kartengrößen kommen aus deiner Dashboard-Konfiguration, die Bedienelemente sind native iOS-Komponenten.

> Inoffizielles Community-Projekt, nicht mit Home Assistant oder Nabu Casa verbunden.

## Funktionen

- **Dashboards automatisch:** Alle Dashboards und Ansichten werden aus Home Assistant geladen. Änderungen im
  Dashboard-Editor erscheinen sofort, ohne Neustart und ohne Flackern.
- **Layouts wie im Frontend:** Sections (12-Spalten-Raster mit `grid_options`, `column_span`, dichter
  Anordnung), Masonry, Panel und Sidebar. Dazu Sichtbarkeitsbedingungen, Badges, Header und Hintergründe.
- **Native Karten:**
  - **Standard:** Tile, Button, Entities, Entity, Grid, Horizontal und Vertical Stack, Heading, Markdown
    (mit Templates), Sensor, Gauge, Thermostat, Wettervorhersage, Kalender, Uhr, Picture, Picture-Entity,
    iframe, Glance, Light, Humidifier, History-Graph, Statistics-Graph, Statistic, Media Control, Alarm Panel,
    Area, Picture Glance, Picture Elements, Map, Logbook, To-do-Liste (auch Shopping List), Plant Status,
    Date, Toggle Group, Distribution, Alert, Updates, Shortcut, Conditional und Entity Filter.
  - **Energie:** Alle Energie-Karten (Verteilung, Quellen-Tabelle, Verbrauchs-, Solar-, Gas-, Wasser- und
    Geräte-Graphen, Sankey-Diagramme, Gauges, Netzbilanz, Zeitraumauswahl mit Vergleich) und das
    Energie-Panel aus Home Assistant mit den Ansichten Übersicht, Strom, Gas, Wasser und Jetzt.
  - **Home-Summary:** Zusammenfassungen für Beleuchtung, Raumklima, Sicherheit, Medien, Wartung,
    Energie, Personen und Alarme, mit denselben Regeln und Texten wie in Home Assistant.
  - **Admin-Karten:** Reparaturen und entdeckte Geräte, nur für Administratoren, mit nativer Liste
    (auch ignorierte Reparaturen). Dieselben Listen stehen Admins in den Einstellungen unter „Verwaltung“.
    Beheben und Hinzufügen öffnen die Assistenten in Home Assistant.
  - **Timer-Liste:** Timer eines `timer_list` anlegen, pausieren, verlängern und abbrechen, live über
    `timer_list/item/subscribe`.
  - **Beliebte Custom Cards nativ:** Mushroom, Bubble Card, Firemote und der Bambu-Lab-Druckstatus.
- **Echte Steuerung:** Schalten, Dimmen, Farben, Temperatur, Medien, Szenen, Skripte und Automationen,
  jeweils über die passenden Home-Assistant-Dienste. Den neuen Zustand liefert Home Assistant, die App
  simuliert nichts.
- **Automationen, Szenen und Skripte:** Eigene Listen in der Seitenleiste, nach Bereich gruppiert und
  durchsuchbar, mit „Zuletzt ausgeführt“. Nur Ausführen, kein Erstellen oder Bearbeiten: Automationen
  führen ihre Aktionen aus (ohne Bedingungen, wie „Aktionen ausführen“ in HA), Szenen werden aktiviert,
  laufende Skripte lassen sich stoppen. Skripte mit Pflichtfeldern bleiben gesperrt.
- **Detailansicht:** Ein Tipp auf eine Karte öffnet wie in Home Assistant die Details der Entität mit
  Verlauf (1 Std. bis 30 Tage, Statistiken mit Min/Max-Band für Sensoren mit `state_class`, Werte beim
  Berühren des Graphen). Verlaufs- und Statistik-Graphen öffnen eine große Ansicht aller ihrer Entitäten.
  Texte, Datum und Uhrzeit (`text`, `input_text`, `date`, `time`, `datetime`, `input_datetime`) lassen sich dort
  direkt ändern.
- **Benachrichtigungen aus Home Assistant:** Die dauerhaften Benachrichtigungen als Liste in der Seitenleiste und,
  solange welche da sind, über die Glocke im Dashboard. Einzeln oder alle verwerfen.
- **Assist:** Chat mit den Assistenten aus Home Assistant, per Text. Antworten erscheinen, während sie entstehen;
  die Karten-Aktion `assist` öffnet den Chat.
- **Live-Updates:** `state_changed` aktualisiert nur die betroffene Karte. Die Verbindung wird nach
  Unterbrechungen automatisch wiederhergestellt.
- **Andere Custom Cards:** Laufen in einer isolierten WebView mit der offiziellen Frontend-Runtime und dem
  echten `hass`-Objekt.
- **Themes und Darstellung:**
  - **Themes:** Die Home-Assistant-Themes werden übernommen, auch pro Ansicht.
  - **Hell/Dunkel:** Folgt dem System oder wird in der App festgelegt.
  - **Akzentfarbe:** Aus dem Theme, die iOS-Systemfarbe oder eine eigene.
  - **Liquid Glass:** Ab iOS 26 in Navigation und Bedienelementen.
- **Start-Dashboard:** Standardmäßig das in Home Assistant eingestellte Dashboard, in der App
  überschreibbar.
- **Offline-Start:** Dashboard-Liste und Konfigurationen werden zwischengespeichert. Zustände werden
  bewusst nicht gespeichert.
- **Versionsprüfung:** Die App zeigt in den Einstellungen, ob deine Home-Assistant-Version aktuell ist.
- **iPhone und iPad:** Seitenleiste, mehrspaltige Layouts und dynamische Schriftgrößen.
- **Sprachen:** Deutsch, Englisch und Französisch, nach der Systemsprache. Texte aus Home Assistant
  (Zustände, Reparaturen) kommen in derselben Sprache vom Server.
- **Willkommensbildschirm:** Beim ersten Start vor der Einrichtung.
- **Demo-Modus:** Ein simuliertes Zuhause mit Dashboards, Geräten und Entitäten, komplett auf dem Gerät und ohne
  Server. Start über den Willkommensbildschirm, die Einrichtung oder Einstellungen → „Demo-Modus starten“. Der
  eigene Server bleibt dabei angemeldet; „Demo beenden“ führt zu ihm zurück.
- **Widgets (Home- und Sperrbildschirm):**
  - **Entitäten:** Zustände; Tippen schaltet Geräte und führt Skripte und Szenen aus.
  - **Skripte und Szenen:** Knöpfe zum Ausführen.
  - **Sensoren:** Messwerte in großer Schrift.
  - **Dashboards:** Springt direkt in ein Dashboard.
  - **Sperrbildschirm:** „Anzeige“ (Ring zwischen Minimum und Maximum) und „Details“ (bis zu drei Zustände).
- **Apple Watch:** Eigene App (watchOS 10+), die Server und Anmeldung vom iPhone übernimmt und danach
  selbst mit Home Assistant spricht, auch ohne iPhone in der Nähe:
  - **Favoriten:** Auswahl und Reihenfolge auf dem iPhone (Einstellungen → Dieses Gerät → Apple Watch).
  - **Bedienen:** Tippen schaltet Geräte und führt Skripte und Szenen aus, Wischen öffnet die Details.
  - **Details:** Helligkeit, Geschwindigkeit, Position, Lautstärke und Zieltemperatur mit der Digital Crown,
    Heizmodi, Abdeckungen, Schlösser und Mediensteuerung.
  - **Durchsuchen:** Szenen und Skripte, Bereiche und Suche über alle Entitäten.
  - **Komplikationen:** Zustand einer Entität (rund, Ecke, Zeile, rechteckig; die Watch-Favoriten stehen im
    Zifferblatt-Editor zur Auswahl), die ersten drei Favoriten im Smart Stack und ein Symbol zum Öffnen der App.
    Ab watchOS 11 schalten die runde und die rechteckige Komplikation sowie die Favoriten per Tippen.
  - **Steuerelemente (watchOS 26):** Für Kontrollzentrum, Smart Stack und Aktionstaste: Gerät schalten
    (Licht, Schalter, Ventilator, Abdeckung) sowie Skript oder Szene ausführen.
- **Steuerelemente (iOS 18):** Für Kontrollzentrum, Sperrbildschirm und Aktionstaste: Licht, Schalter,
  Ventilator, Abdeckung, Skript oder Szene, Dashboard, Entität, App öffnen.
- **Home-Assistant-App (Mobile App):** Wie die offizielle App registriert sich Hausmeister als Gerät in Home
  Assistant (Einstellungen → Dieses Gerät → Home-Assistant-App):
  - **Sensoren:** Batteriestand und -zustand, Speicher, Verbindungsart, SSID/BSSID, letzter
    Aktualisierungsauslöser, auf Wunsch Ort (Adresse), Aktivität, Schritte, Strecke und Stockwerke. Gleiche
    `unique_id`s und Zustände wie die offizielle App, damit vorhandene Automationen passen.
  - **Standort:** Gerätetracker über deutliche Ortswechsel und die Zonen aus Home Assistant (Betreten und
    Verlassen), auch im Hintergrund.
  - **Benachrichtigungen:** `notify.mobile_app_<gerät>` mit Titel, Untertitel, Ton, Badge, Gruppen, `tag`,
    Unterbrechungsstufe, Bildern/Videos/Kamerabildern, Aktionen (auch Texteingabe, Ereignis
    `mobile_app_notification_action`) und Links (`url`, `entityId:`). Befehle `clear_notification`,
    `request_location_update`, `command_update_sensors`, `update_widgets`. Lokal über die WebSocket-Verbindung,
    bei geschlossener App über den [Push-Server](PushServer/README.md).
- **Live-Aktivitäten:** Jede Entität lässt sich aus ihren Details als Live-Aktivität auf Sperrbildschirm und
  Dynamic Island legen: Zustand, Fortschritt (Prozent, Position) und Countdown für Timer und
  Zeitstempel-Sensoren, mit Knöpfen zum Schalten/Ausführen und Aktualisieren. Auch per Kurzbefehl startbar.
  Mit dem optionalen [Push-Server](PushServer/README.md) bleiben sie auch bei geschlossener App aktuell.
- **Kurzbefehle und Siri:**
  - **Aktionen:** Gerät schalten, Helligkeit, Temperatur, Abdeckung, Schloss, Skript/Szene/Automation
    ausführen, Zustand abfragen, Template rendern, beliebige Aktion mit JSON-Daten, Ereignis auslösen,
    Kamerabild abrufen, Dashboard oder Entität öffnen, Live-Aktivität starten oder beenden.
  - **Siri:** Phrasen wie „Führe Gute Nacht mit Hausmeister aus“, auf Deutsch, Englisch und Französisch.
- **Verlauf mit Datumsauswahl:** In den Details, der Graph-Detailansicht, der Logbuch-Karte und der
  Energie-Zeitraumauswahl lässt sich ein Tag (auch nur ein Zeitfenster daran) oder ein Zeitraum mit Start
  und Ende wählen. Die Details zeigen dazu das Logbuch des gewählten Zeitraums.
- **Automationen, Szenen und Skripte ansehen:** Auslöser, Bedingungen und Aktionen in lesbaren Schritten
  und als YAML, Szenen mit ihren Entitäten und Zielzuständen. Nur ansehen, nicht bearbeiten; die
  vollständige Konfiguration liefert Home Assistant nur an Administratoren.
- **Entitäten durchsuchen, sortieren und filtern:** nach Name, Entitäts-ID, Bereich, Typ oder letzter Änderung;
  Filter für Status, Typ, Bereich, Gerät, Integration und Hauptentitäten. Ein Tippen öffnet dieselben Details wie im
  Dashboard: Steuerung, Verlauf, Logbuch und Attribute.
- **Kamera-Livestreams:** HLS im nativen Player, sonst der MJPEG-Stream von Home Assistant. Live in den
  Kamera-Details (mit Vollbild) und in Bildkarten mit `camera_view: live`.
- **Seitenleiste anpassen:** Dashboards ausblenden und neu anordnen. Standard sind Reihenfolge und
  ausgeblendete Dashboards aus dem Home-Assistant-Profil; Änderungen gelten nur in der App.
- **Kiosk-Modus für Wand-Tablets:** Bildschirm bleibt an, Vollbild ohne Seitenleiste, eigenes Kiosk-Dashboard,
  nach einer Weile ohne Berührung zurück dorthin, optional abgedunkelt mit Uhr (auch nur nachts). Nach einer
  Berührung erscheint oben rechts kurz ein Knopf: Dashboard wechseln oder Kiosk-Modus beenden (auf Wunsch mit
  Face ID).
- **App-Sperre:** Face ID, Touch ID oder Gerätecode beim Öffnen, sofort oder nach einer Wartezeit. Im
  App-Umschalter ist der Inhalt verdeckt.
- **Schnellaktionen:** Langes Drücken auf das App-Symbol öffnet bis zu vier Dashboards oder führt Skripte und
  Szenen aus; in den Einstellungen wählbar.
- **Spotlight:** Entitäten und Dashboards in der Systemsuche; ein Treffer öffnet Details oder Dashboard.
- **Über die App:** Version, Link zum Quellcode und zu den Issues, Datenschutzerklärung (offline lesbar).
- **iPad-Menüleiste und Tastenkürzel:** Ablage (neues Fenster ⌘N, neu laden ⌘R, Einstellungen ⌘,),
  Bearbeiten (Entitäten durchsuchen ⌘F), Darstellung (Dashboards ⌘1–⌘9, Ansichten ⌘[ / ⌘], Seitenleiste,
  Erscheinungsbild, Kiosk-Modus ⇧⌘K), Fenster (Dashboard in eigenem Fenster ⌥⌘1–⌥⌘9), Ausführen
  (Automationen ⇧⌘A, Szenen ⇧⌘S, Skripte ⇧⌘X, Entitäten ⇧⌘E, Shell ⇧⌘T) und Hilfe. Mehrere Fenster nebeneinander.
- **SSH-Shell:** Terminal zum Server, etwa zum Add-on „Terminal & SSH“ (Seitenleiste → Shell, ⇧⌘T).
  Anmeldung mit Passwort oder ohne Passwort per Schlüssel: Ed25519-Schlüssel in der App erzeugen und den
  öffentlichen Schlüssel kopieren, oder Ed25519-, ECDSA- und RSA-Schlüssel im OpenSSH-Format importieren (auch mit
  Passphrase; RSA meldet sich mit `rsa-sha2-512` an, bei älteren Servern mit `rsa-sha2-256`). Geheimnisse liegen im Schlüsselbund, Hostschlüssel werden beim ersten Verbinden bestätigt und
  danach geprüft. Eine Tastenleiste über der Tastatur ergänzt Ctrl und Alt (für die nächste Taste), Esc, Tab,
  Pfeile, Pos1/Ende, Bild auf/ab, Entf, F1–F12, häufige Sonderzeichen und Einfügen. Neun Farbthemes
  (Dunkel, Hell, Solarized, Dracula, Nord, Gruvbox, One Dark, Retro) oder automatisch, Schriftgröße wählbar.
- **iCloud-Abgleich (freiwillig):** Einstellungen, Anmeldung und SSH-Schlüssel einzeln einschaltbar (Einstellungen →
  iCloud). Token, Schlüssel und alles über dein Zuhause liegen Ende-zu-Ende verschlüsselt im iCloud-Schlüsselbund,
  nur Darstellung und Sortierung im normalen iCloud-Speicher. Ein neues Gerät bietet dein Zuhause beim Verbinden an.
- **YAML mit Syntaxfarben:** wie im Xcode-Editor (Standard-Theme hell und dunkel), mit Zeilennummern.

## Voraussetzungen

| | |
|---|---|
| App | iOS / iPadOS 17 oder neuer (Liquid Glass ab 26) |
| Entwicklung | Xcode 27, Swift 6 |
| Server | Home Assistant mit Lovelace-Dashboards; Anmeldung per OAuth (Benutzername und Passwort) oder Long-Lived Access Token |

Abhängigkeiten von Drittanbietern gibt es nur für die SSH-Shell (Swift Package Manager lädt sie beim ersten
Build): [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) als Terminal-Emulator und
[Citadel](https://github.com/orlandos-nl/Citadel) mit SwiftNIO SSH als SSH-Client.

## Loslegen

```sh
git clone https://github.com/Lmntrixpy/Hausmeister.git
cd Hausmeister
open Hausmeister.xcodeproj
```

Wähle das Schema **Hausmeister** und einen iPhone- oder iPad-Simulator und starte die App. Beim ersten Start gibst
du die externe und/oder lokale Adresse deines Servers ein und meldest dich an. Die Zugangsdaten liegen nur im
Schlüsselbund des Geräts, außer du schaltest den iCloud-Abgleich der Anmeldung ein. Abmelden widerruft den Token auf dem Server.

### Signing für echte Geräte

Team und Bundle-ID stehen nicht im Projekt, damit sie nicht im öffentlichen Repo landen. Das Projekt liest
`Config/Signing.xcconfig`, und die bindet die von git ignorierte `Config/Signing.local.xcconfig` ein:

```sh
cp Config/Signing.local.xcconfig.example Config/Signing.local.xcconfig
# DEVELOPMENT_TEAM und HAUSMEISTER_BUNDLE_ID eintragen
```

Die Widget-Erweiterung bekommt automatisch `<Bundle-ID>.Widgets`, beide teilen die App Group
`group.<Bundle-ID>`. Die Watch-App bekommt `<Bundle-ID>.watchkitapp`, ihre Komplikationen
`<Bundle-ID>.watchkitapp.Widgets`; beide teilen auf der Watch die App Group `group.<Bundle-ID>`. Xcode legt sie mit automatischem Signing selbst an.

Der iCloud-Abgleich der Darstellung braucht die Fähigkeit „iCloud“ (Key-Value-Speicher) für die App-ID; auch sie
ergänzt Xcode bei automatischem Signing.

Wähle das Team nicht im Signing-Tab von Xcode aus: Xcode schreibt es sonst wieder in `project.xcproj`. Für den
Simulator ist kein Team nötig.

Ein Pre-commit-Hook in `.githooks/` blockiert Commits, die Team oder Bundle-ID in die Projektdatei schreiben.
Einmal pro Klon aktivieren:

```sh
git config core.hooksPath .githooks
```

Für Adressen im lokalen Netz per `http://` erlaubt `Config/Info.plist` unverschlüsselte Verbindungen, weil die
Adresse erst zur Laufzeit feststeht.

## Tests

Die gesamte Logik (Netzwerk, Parser, Layout-Engine, Synchronisierung, Themes) liegt im lokalen Package
`Packages/HausmeisterKit` und lässt sich ohne Simulator testen:

```sh
cd Packages/HausmeisterKit
swift test
```

Optional testet `HATERMINAL_SSH_TEST=user@host:port:/pfad/zum/schluessel swift test --filter SSHIntegration`
die SSH-Shell gegen einen echten Server (am besten ein Wegwerf-`sshd` auf 127.0.0.1).

Optional prüft ein Test den Parser gegen den Export einer echten Instanz:
`HAUSMEISTER_FIXTURE=/pfad/zu/export.json swift test`. Solche Exporte enthalten private Daten und gehören nicht
ins Repository.

## Aufbau

```
Hausmeister/                 App: Komposition, Navigation, Einstellungen, Onboarding, Siri-Phrasen
HausmeisterWidgets/          Widget-Erweiterung: Widgets, Steuerelemente und Live-Aktivitäten
HausmeisterWatch/            Apple-Watch-App: Favoriten, Bereiche, Suche, Details mit Digital Crown
HausmeisterWatchWidgets/     Komplikationen und Smart-Stack-Widgets der Watch-App
HausmeisterNotifications/    Notification-Service-Erweiterung: Aktionen und Anhänge von Benachrichtigungen
NotificationSupport/         Benachrichtigungsinhalt, gemeinsam für App und Notification-Erweiterung
Shared/                      App Intents, App-Entitäten und Live-Aktivitäts-Modell, gehören zu App und Erweiterung
PushServer/                  Optionaler Push-Server (Python): Benachrichtigungen und Live-Aktivitäten bei geschlossener App
scripts/update-simulators.sh Baut die App und installiert sie auf allen gestarteten Simulatoren (Watch: die Watch-App)
Packages/HausmeisterKit/
  HACore/                 Authentifizierung, REST, WebSocket, Entity-Store, Themes, Versionen, Mobile-App-Protokoll
  HADashboard/            Dashboard-Modelle, toleranter Parser, Repository, Sync, Layout-Engine
  HARendering/            SwiftUI-Karten, Karten-Registry, Layouts, Custom-Card-Runtime, Designsystem
  HATerminal/             SSH-Shell: Verbindung, Schlüssel, Hostschlüssel, Themes, Terminal-Ansicht, Tastenleiste
  CBcryptPBKDF/           bcrypt_pbkdf aus OpenBSD, für Schlüssel mit Passphrase
docs/ARCHITECTURE.md      Architekturentscheidungen (ADRs)
TODO.md                   Ideen für spätere Versionen
```

Warum ein eigener WebSocket-Client statt HAKit, wie das Raster des Frontends nachgebildet ist und wie Custom
Cards eingebunden werden, steht in [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).

## Grenzen

- Alle Standardkarten, Zeilentypen, Abzeichen, Bild-Elemente und alle Tile-Features (Schieberegler, Modi, Knöpfe, Trend, Vorhersage) sind nativ. Unbekannte Kartentypen erscheinen als Hinweiskarte und brechen das
  Dashboard nicht.
- Automatisch erzeugte Dashboards werden nativ erzeugt: `original-states` (die Standard-Übersicht), `map`,
  `areas` (Bereiche), das Home-Panel mit Bereichs-Unteransichten, die Panels Beleuchtung, Raumklima,
  Sicherheit, Wartung und Energie sowie die Abschnitts-Strategien `common-controls`, `device` und `entities`.
  Strategien aus Erweiterungen (`custom:…`) zeigen einen Hinweis.
- Energie: „Quellen zusammenfassen“ in der Zeitraumauswahl wirkt auf Quellen-Tabelle, Solar-, Gas- und
  Wassergraph. Verbrauchsgraph und Sankey fassen Quellen immer zusammen; das Verteilungsdiagramm ist vereinfacht.
- Assist versteht nur Text, keine Sprache.
- Live-Aktivitäten aktualisiert die App, solange sie verbunden ist. Ist sie geschlossen, braucht es den
  eigenen Push-Server ([`PushServer/`](PushServer/README.md), mit eigenem APNs-Schlüssel); ohne ihn bleibt
  der letzte Stand stehen, bis die App läuft oder der Aktualisieren-Knopf gedrückt wird.
- SSH-Shell: Schlüssel im alten PEM-Format („BEGIN RSA PRIVATE KEY“) bitte mit `ssh-keygen -p -f datei`
  ins OpenSSH-Format umwandeln.
  Im Hintergrund trennt iOS die Verbindung nach kurzer Zeit.
- Eigene Frontend-Dialoge von Custom Cards in der WebView, abgesehen von der Detailansicht, werden nicht
  angezeigt.

## Datenschutz

Die App sammelt keine Daten. Sie verbindet sich nur mit deinem Home Assistant; Details stehen in der
[Datenschutzerklärung](PRIVACY.md), die auch in der App unter Einstellungen → Info zu finden ist.

## Lizenz

Noch keine Lizenz festgelegt. Ohne Lizenz gelten die Standard-Urheberrechte.
