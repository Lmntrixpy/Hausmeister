# Hausmeister – Architektur

## Struktur

```
Hausmeister/                     App-Target (nur UI + Komposition)
  App/                        HausmeisterApp, AppModel (DI / Composition Root), RootView, NetworkMonitor
  Persistence/                ServerStore (nicht-geheime Serverkonfiguration, UserDefaults)
  Features/                   Onboarding, Main, Dashboard, Entities, Settings
Config/Info.plist             ATS-Ausnahmen (HTTP im LAN)
Packages/HausmeisterKit/         lokales Swift-6-Package, per `swift test` testbar
  HACore/                     JSON, Authentication, Networking, API (REST), WebSocket, Models, Entities, Session
  HADashboard/                Models, Parser, Repository, Synchronization,
                              LayoutEngine (CardSizing, GridAutoPlacement, SectionsViewMetrics, Masonry),
                              Conditions (Sichtbarkeit), Actions (tap/hold/toggle-Auflösung)
  HARendering/                SwiftUI: Context, Registry, Layout (GridTrackLayout), Views, Cards,
                              MoreInfo, DesignSystem
  HATerminal/                 SSH-Shell: Profil, Schlüssel, Known Hosts, Themes, SSHShellSession,
                              TerminalController + Tastenleiste (iOS)
  CBcryptPBKDF/               bcrypt_pbkdf (OpenBSD) für Schlüssel mit Passphrase
```

HADashboard enthält die gesamte Layout- und Aktionslogik ohne SwiftUI. Sie ist auf macOS per `swift test`
prüfbar. HARendering setzt sie nur in Views um.

## Entscheidungen

**ADR-1 – Eigener WebSocket-Client statt HAKit.** HAKit 0.4.19 arbeitet mit Callbacks und PromiseKit,
hat weder `Sendable` noch async/await und zieht PromiseKit in den Package-Graph. Unter Swift 6 (strict
concurrency) bräuchte es `@preconcurrency`/`@unchecked`-Wrapper. Der eigene `HAWebSocketConnection`-Actor
(~400 Zeilen, `URLSessionWebSocketTask`) ist vollständig getestet und deckt ab: Auth-Handshake, ID-Korrelation,
`coalesce_messages`, Subscriptions mit Replay nach Reconnect, Backoff, Heartbeat, Timeouts.

**ADR-2 – Nativer OAuth-Login-Flow.** Statt einer Weboberfläche läuft der Login-Flow von HA
(`/auth/providers`, `/auth/login_flow`, PKCE S256) nativ, danach `/auth/token` (Code → Access/Refresh Token).
Die `client_id` liegt auf dem Origin des Servers (`<origin>/hausmeister-ios/`). HA akzeptiert das laut
`indieauth.verify_redirect_uri`, ohne eine externe Seite abzurufen, weil die `redirect_uri` denselben Host
hat. Das Web-Frontend macht es genauso. MFA-Schritte und andere Provider werden über das generische
`data_schema` gerendert. Alternativ wird ein Long-Lived Access Token unterstützt.
Tokens liegen im Keychain (`AfterFirstUnlockThisDeviceOnly`). Refreshes werden zusammengefasst; `invalid_grant`
löscht die Credentials und löst die erneute Anmeldung aus. Netzwerkfehler melden den Nutzer nicht ab.

**ADR-3 – Lokale/externe Adresse.** `ServerURLResolver` prüft `/api/` (200/401 = HA erreichbar) mit kurzem
Timeout, bevorzugt die lokale Adresse und cacht die Wahl. Bei Verbindungsfehlern, Netzwerkwechsel und App-Aktivierung wird neu geprüft.

**ADR-4 – Entity Store mit Beobachtung pro Entity.** Jede Entity ist ein eigenes `@Observable`-Objekt.
`state_changed` invalidiert nur Views, die genau diese Entity lesen. Ein Snapshot (`get_states`) nach dem
Reconnect weist nur geänderte Zustände zu. Zustände werden nie lokal simuliert.

**ADR-5 – Dashboard-Erkennung wie im Frontend.** Dashboards = `get_panels` mit `component_name == "lovelace"`
und gesetztem `config.mode`, ergänzt um `lovelace/dashboards/list`. `url_path` wird unverändert an
`lovelace/config` übergeben. Fallbacks für `config_not_found` beim Standard-Dashboard: erst `url_path: null`, dann
die Strategie `original-states`.

**ADR-6 – Toleranter Parser, stabile IDs.** Rohes JSON bleibt in jedem Modell erhalten (`raw`), unbekannte
Properties gehen nicht verloren, fehlerhafte Elemente werden übersprungen. Regeln aus dem Frontend:
`getViewType`, `ensureBadgeConfig`, `layout_options` → `grid_options` (×3). IDs: Views über `path` (sonst Index),
Sections über ihre Position, Cards/Badges über einen Content-Hash (FNV-1a) plus Vorkommenszähler.

**ADR-7 – Dashboard-Sync.** `lovelace_updated` (gefiltert nach `url_path`, 300 ms Debounce) lädt nur geöffnete
Dashboards neu. `panels_updated` aktualisiert die Liste, ein Reconnect beides. Geparst wird außerhalb des
MainActors; ist die Konfiguration identisch, ändert sich kein Observable-State (kein Flackern). Die letzte
Konfiguration wird für den Offline-Start gecacht.

**ADR-8 – Layout Engine portiert die CSS-Regeln des Frontends.** Sections-View: Spaltenzahl
`floor((Breite − Gap) / (320 + Gap))`, begrenzt auf `max_columns` und die Summe der `column_span`, Gap 32 bzw.
8 pt ≤ 600 pt. Grid-Section: 12 × `column_span` Spalten, Zeilenhöhe 56, Gap 8. Kartengrößen = `getGridOptions`
des Kartentyps, schlüsselweise überschrieben durch `grid_options` und auf min/max geklemmt. Die Platzierung
bildet CSS-Grid-Auto-Placement nach (sparse oder `dense`) und rendert über ein eigenes `Layout`
(`GridTrackLayout`): feste Zeilen haben feste Höhe, `auto`-Zeilen messen ihren Inhalt. Masonry verteilt wie
`hui-masonry-view` (erste Spalte mit Größe < 5, sonst die kleinste).

**ADR-9 – Card Registry + Kontext.** `CardRegistry` ordnet `type` einer View zu. Unbekannte Typen und Custom
Cards bekommen eine native Fallback-Karte. Jede Karte liest über `EntityStore.entry(id)` nur ihre eigene
Entity. `DashboardContext` führt Aktionen aus: Bestätigung, toggle wie `toggleEntity` (bevorzugt
`<domain>.toggle`, wenn `get_services` ihn meldet), navigate, url, perform-action, more-info. Ein Toggle wird
bis zum `state_changed` höchstens 4 s als „ausstehend“ angezeigt. Das ist nur eine optische Rückmeldung, kein
simulierter Zustand.

**ADR-10 – Texte vom Server.** Zustände werden mit `frontend/get_translations` (`entity_component`) übersetzt,
Markdown-Templates live über die `render_template`-Subscription gerendert, mit den Variablen `config` und `user`
wie im Frontend. Sichtbarkeitsbedingungen (state, numeric_state, screen, user, view_columns, time, and/or/not)
werden nativ ausgewertet. Unbekannte Bedingungen gelten wie im Frontend als erfüllt.

**ADR-11 – Mushroom und Bubble Card nativ.** Beide Custom-Card-Familien sind so verbreitet, dass sie nativ
gerendert werden statt in der WebView aus Phase 5. Ihre Regeln stehen testbar in HADashboard:
- Grid-Größen nach `getGridOptions` der Originale (`CustomCardSizing`).
- Media-Steuerung nach Mushrooms `computeMediaControls` (`MediaPlayerControls`).
- Slider-Zuordnung von Bubble Card, also Entity-Wert ↔ Prozent ↔ Service Call (`BubbleSliderModel`).
- Pop-ups (`BubblePopups`).

Auch die Standardaktionen entsprechen den Originalen: Mushroom Light/Fan/Cover/Climate tap = toggle, Bubble
`switch` = toggle auf dem Hintergrund und more-info auf dem Icon. Bubble-Pop-ups werden nicht inline gezeigt,
sondern bei `navigate` auf `#hash` als natives Sheet geöffnet. Mushroom-Templates (Template, Title, Chips)
rendert HA über `render_template`. Unbekannte `custom:`-Karten bleiben beim Fallback.

**ADR-12 – Geordnete WebSocket-Writes.** HA verlangt pro Verbindung streng steigende Message-IDs und lehnt
sonst mit `id_reuse` ab. Ausgehende Nachrichten laufen deshalb über eine Write-Kette pro Verbindung: Jede
Nachricht wartet auf die vorherige. Ein Regressionstest mit verzögertem Mock-Socket deckt das ab.

**ADR-13 – Erscheinungsbild.** Alle Farben sind semantische Systemfarben, Light und Dark Mode funktionieren
also automatisch. In den Einstellungen lässt sich zusätzlich System, Hell oder Dunkel wählen
(`AppearancePreference`, `@AppStorage`). Die Wahl gilt über `preferredColorScheme` für das ganze Fenster,
Sheets eingeschlossen.

**ADR-14 – Registries und Kartendaten.** Beim Resync lädt der Client zusätzlich
`config/entity_registry/list_for_display`, `config/device_registry/list` und `config/area_registry/list`
(alle ohne Admin-Rechte nutzbar, am echten Server geprüft) in `HARegistry`. Damit funktionieren:
- **Namenslisten:** `name: [{type: text}, {type: device}]` (`EntityNaming`), in allen Karten.
- **Anzeigegenauigkeit:** `dp` aus der Registry wird wie im Frontend auf numerische Zustände angewendet.
- **Geräte-Karten:** Die Bambu-Karte findet die Druckerentitäten über Geräte-ID und `translation_key`.

Weitere Daten laden die Karten selbst und nur, solange sie sichtbar sind:
- **Sensor-Graph:** `history/history_during_period` (komprimiertes Format), alle 5 Minuten neu; der letzte
  Punkt folgt dem Live-Zustand.
- **Wetter:** Abo `weather/subscribe_forecast`.
- **Kalender:** REST `/api/calendars/<id>` (es gibt dafür keinen WebSocket-Befehl), alle 15 Minuten.
- **Bilder:** `entity_picture` enthält ein Zugriffstoken in der URL (`/api/camera_proxy/…?token=`), wird
  daher ohne Header geladen; Kameras alle 10 s wie im Frontend.

**ADR-15 – Weitere Karten nativ.** Gauge (Schweregrade alt/neu, Nadel), Thermostat (Ring mit Ziehen,
±-Tasten mit Verzögerung, Modus-Menü), Sensor/Entity, Wetter, Uhr, Kalender (Agenda statt Monatsraster),
Picture und Picture-Entity sind nativ. Für `custom:firemote-card` gibt es eine native Fernbedienung: Tasten
gehen über `androidtv.adb_command` mit den Tastennamen der Integration (Firemotes „strong“-Modus, ohne
gerätespezifische Eingabepfade), Ein/Aus und Play/Pause über `media_player`. `custom:ha-bambulab-print_status-card`
ist eine native Statuskarte (Fortschritt, Restzeit, Schichten, Temperaturen, Licht, Strom), keine Nachbildung
der Druckergrafik.

**ADR-16 – Custom Cards über die offizielle Frontend-Runtime.** Custom Cards ohne native Version (und auf
Wunsch alle, Einstellung „Original-Darstellung“) laufen in je einer `WKWebView`, die das echte Frontend des
Servers lädt (`/profile/general`: für alle Nutzer erreichbar, rendert kein Dashboard). Wir bauen kein eigenes
`hass` nach:
- **Anmeldung:** über das External-Auth-Protokoll der offiziellen Apps (`webkit.messageHandlers.getExternalAuth`
  → `window.externalAuthSetToken(true, {access_token, expires_in})`). Die WebView bekommt nur Access-Tokens,
  nie das Refresh-Token; `revokeExternalAuth` wird abgelehnt. Antworten nur an den Hauptframe des Servers.
- **Karte:** Ein Skript (`CustomCardRuntimeScript`) blendet `<home-assistant>` aus, lädt `lovelace/resources`
  wie `loadLovelaceResources`, erzeugt die Karte mit `loadCardHelpers().createCardElement` und gibt jedes neue
  `hass`-Objekt weiter. Service Calls der Karte laufen über die eigene Verbindung des Frontends.
- **Bridge zu Swift:** Größe, `getGridOptions()` (fließt in die Section-Layout-Engine), `hass-more-info`
  (native Detailansicht), `hass-action` (nativ ausgeführt nach der Regel von `handle-action.ts`) und
  `navigate()` (`location-changed`, wird vor dem Frontend-Router abgefangen). Links auf andere Seiten werden
  nativ navigiert oder im Browser geöffnet.
- **Ressourcen:** Jede WebView ist ein komplettes Frontend mit eigener WebSocket-Verbindung.
  `CustomCardRuntimePool` begrenzt die Zahl (6); ausgeblendete Karten geben ihre WebView zuerst ab. Bei
  Absturz des Web-Prozesses wird neu geladen.
- **Grenzen:** Dialoge, die eine Karte über `show-dialog` öffnet (außer More-Info), werden nicht angezeigt,
  weil die Frontend-Oberfläche ausgeblendet ist.

**ADR-17 – Themes.** Der Client lädt `frontend/get_themes` (neu bei `themes_updated`) und abonniert die
Theme-Wahl des Nutzers (`frontend/subscribe_user_data`, Key `theme`). `HAResolvedTheme.resolve` übernimmt die
Regeln aus `themes-mixin.ts` und `apply_themes_on_element.ts`:
- **Auswahl:** gewähltes Theme, sonst `default_dark_theme` im Dunkelmodus, sonst `default_theme`.
- **Modus:** Themes mit nur einem Modus erzwingen ihn.
- **Variablen:** Mode-Variablen überschreiben die Basis. Primär- und Akzentfarbe des Nutzers gelten nur, wenn
  das Theme sie nicht selbst setzt.
- **Pro View:** `theme:` der View tauscht nur die Variablen, der Modus bleibt der des Haupt-Themes.

Hell/Dunkel bestimmt die Darstellungseinstellung der App (statt „auto“ im Frontend). `ThemePalette` übersetzt
die Variablen (mit `var()`-Auflösung und CSS-Farben) in native Werte: Tint (`primary-color`), Hintergrund,
Kartenfarbe und -radius, Textfarben, `--<name>-color` für `color:`-Optionen, `--state-<domain>-…-color` für
Zustände und `success/warning/error/info-color` für Gauges. Was ein Theme nicht setzt, bleibt nativ. Das
Standard-Theme sieht also aus wie eine normale iOS-App. Custom Cards in der WebView bekommen das Theme vom
Frontend selbst.

**ADR-18 – Erweiterte Layouts.**
- **Hintergründe:** `background` von View oder Dashboard (CSS-String oder Objekt) und
  `--lovelace-background` werden nativ gezeichnet (Bild mit Größe, Ausrichtung und Deckkraft, oder Farbe).
- **Panel-View:** nutzt die volle Bildschirmhöhe.
- **iframe:** Die Strategie `iframe` wird wie im Frontend im Parser zu einer Panel-View mit `iframe`-Karte
  erweitert (Dashboard- und View-Ebene). Die `iframe`-Karte ist neben Custom Cards die einzige WebView: Ihr
  Inhalt ist eine fremde Webseite, nativ gibt es dort nichts zu rendern. Nur http(s), `aspect_ratio` wie im
  Frontend, neue Fenster öffnen im Browser.
- **Nicht nativ:** Andere Strategien (`original-states`, `areas`, `home`, …) erzeugt das Frontend mit
  Registry-Logik; sie bleiben vorerst beim Hinweis.

**ADR-22 – Restliche Standardkarten.**
- **Größen:** Die Standardgrößen im Raster stammen aus `getGridOptions()` der jeweiligen Frontend-Karte
  (`CardSizing`). Die Conditional-Karte übernimmt die Größe ihrer inneren Karte.
- **Conditional und Entity Filter:** `CardVisibility` wertet `conditions` bzw. `state_filter` aus, damit
  ausgeblendete Karten wie im Frontend aus dem Raster verschwinden statt eine leere Zelle zu lassen. Die
  innere Karte des Entity Filters entsteht zur Laufzeit über `DashboardParser.card(from:parent:)` mit
  stabilen IDs.
- **Daten nur bei Bedarf:** Statistik (`recorder/statistics_during_period`,
  `recorder/statistic_during_period`), Logbuch (`logbook/get_events`) und To-do-Einträge
  (`todo/item/list`) werden in einer `.task` der sichtbaren Karte geladen. Alle Befehle brauchen keine
  Admin-Rechte. Logbuch und To-do laden neu, wenn sich der Zustand ihrer Entitäten ändert.
- **Charts:** Swift Charts statt ECharts. History-Graph: Linien je Einheit, Zeitleiste für nicht numerische
  Entitäten. Statistics-Graph: Mittelwert mit Min/Max-Band, `change` als Balken.
- **Bereichskarte:** Mitglieder über Entity- oder Geräte-Bereich aus der Registry, ohne Konfigurations-
  und Diagnose-Entitäten (`ec`) und versteckte (`hb`).
- **Gauge (ADR-22):** Der Bogen wird in `DialGeometry` so in die Zelle eingepasst, dass Strich, Nadel und
  Beschriftung nie über den Rand ragen.

**ADR-23 – Energie-Karten, Energie-Panel und Timer-Liste.**
- **Grundlage:** Frontend-Release 20261125.7 (passend zu Core 2026.12), nicht `main`: `main` nutzt bereits
  ein neues `sources`-Format der Präferenzen. `EnergyPreferences` liest das Release-Format
  (`energy_sources`, `device_consumption*`) und flacht das alte Netzformat (`flow_from`/`flow_to`) ab.
- **Rechnung in HACore:** `EnergySums`, `EnergyFlows`, `EnergyConsumption` und `EnergyGauges` sind 1:1
  portiert aus `src/data/energy.ts` (`getSummedData`, `computeConsumptionData`, Prioritäten beim Ableiten
  der Batterie- und Solarflüsse). Getestet ohne Server.
- **Collection:** Wie `getEnergyDataCollection` teilen sich alle Karten mit demselben `collection_key`
  eine `EnergyCollection` im `DashboardContext`: ein Zeitraum, ein Abruf. Statistiken über
  `recorder/statistics_during_period` (Energie als `change` in kWh, Leistung als `mean` in kW), Vergleich,
  CO₂ über `energy/fossil_energy_consumption`, Prognose über `energy/solar_forecast`. Standardzeitraum ist
  heute, in der ersten Stunde gestern; Aktualisierung stündlich zur Minute 20.
- **Energie-Panel:** `get_panels` liefert das Panel `energy`. `EnergyStrategy` erzeugt daraus mit dem
  Kartenkatalog aus `energy-cards.ts` die Ansichten. Die Zeitraumauswahl steht oben statt in einer
  Fußzeile, die Gauges stehen im Raster statt in einer Seitenleiste.
- **Sankey:** Eigenes Spalten-Layout (`SankeyGraph.layout`) mit Canvas, ab Breite < 500 senkrecht.
  Schwellwert und `max_devices` wie im Frontend, `included_in_stat` als Kinder, „Nicht erfasst" als Rest.
- **Timer-Liste:** `timer_list/item/subscribe` liefert erst alle Timer, dann Änderungen. Countdown lokal
  aus `finishes_at` per `TimelineView`; Aktionen über die `timer_list`-Dienste. Ohne Testgerät nicht live
  geprüft.

**ADR-24 – Detailansichten mit Verlauf.**
- **Wie im Frontend (`ha-more-info-history`):** Entitäten mit `state_class` nutzen Langzeitstatistiken
  (24 Std. in 5 Minuten, 7 Tage stündlich, 30 Tage täglich; Mittelwert mit Min/Max-Band), andere den
  Zustandsverlauf (`history/history_during_period`). Eine Stunde nutzt immer den Verlauf, weil er feiner ist.
  Nicht numerische Entitäten erscheinen als Zeitleiste. Szenen, Skripte, Buttons u. Ä. haben keinen Verlauf.
- **Erweiterung gegenüber HA:** Zeitraumwahl, Blättern und eine Werteanzeige beim Berühren
  (`chartXSelection`). Die Detailansicht zeigt im Frontend nur 24 Stunden.
- **Graph-Karten:** `history-graph` und `statistics-graph` öffnen `GraphDetailSheet` mit allen Entitäten der
  Karte, der passenden Zeitspanne (`hours_to_show` / `days_to_show`) und Links in die Details. Bei nur einer
  Entität eines Verlaufsgraphen öffnen sich direkt deren Details.

**ADR-25 – Home-Summary-Karte.**
- **Logik in HACore (`HomeSummary`):** Portiert aus `hui-home-summary-card.ts` und den Filtern der
  Bereichs-Panels (`light`, `security`, `maintenance`) samt `generateEntityFilter`: Domain, Geräteklasse,
  Entitätskategorie (`ec` aus `list_for_display`), versteckte Entitäten (`hb`), Lichtgruppen werden nicht
  doppelt gezählt, Batterien ≤ 20 % ohne Ladesensor, Raumklima aus `temperature_entity_id` der Bereiche.
- **Texte:** Die deutschen Frontend-Übersetzungen `ui.card.home-summary.*` sind fest hinterlegt, weil
  sie nicht zu den Backend-Übersetzungen gehören, die die App lädt.
- **Energie:** Eigene Collection `energy_home_dashboard`, fest auf heute, wie im Frontend.

**ADR-26 – Admin-Karten.**
- **Daten:** Reparaturen über `repairs/list_issues`, neu geladen (500 ms entprellt) bei
  `repairs_issue_registry_updated`, ohne ignorierte. Entdeckte Geräte über `config_entries/flow/subscribe`
  (nur Admins, sonst `unauthorized`), gefiltert auf `DISCOVERY_SOURCES`. Titel aus den Backend-Übersetzungen
  der Kategorien `issues` und `title`.
- **Sichtbarkeit:** Wie im Frontend nur für Administratoren, mit `hide_empty` nur solange es Einträge gibt.
  Ein gemeinsames `AdminStatus` im `DashboardContext` hält die Abos, damit `CardVisibility` ausgeblendete
  Karten aus dem Raster nimmt.
- **Einstellungen:** Admins sehen dort den Abschnitt „Verwaltung“ mit denselben Listen, unabhängig davon,
  ob ein Dashboard die Karten nutzt (wie die Zähler an „Einstellungen“ in der HA-Seitenleiste).
- **Tippen:** Ohne eigene `tap_action` öffnet die Karte eine native Liste. Reparaturen beheben und Geräte
  einrichten sind Datenfluss-Assistenten des Frontends; die Liste verlinkt dorthin.

**ADR-27 – App-Icon.**
- **Format:** `Hausmeister/AppIcon.icon` aus Icon Composer (iOS 26+): zwei SVG-Ebenen (Haus, Kacheln) auf einem
  Verlauf. Das System rendert daraus Liquid Glass sowie die Varianten Dunkel, Klar und Getönt.
- **Motiv:** Eigenes Motiv statt des Home-Assistant-Logos (Marke der Open Home Foundation): ein Haus mit
  einem Raster aus Dashboard-Kacheln, eine davon „eingeschaltet“. Ohne Text, zentriert, nach den
  Human Interface Guidelines für App-Icons.
- **Prüfen:** `ictool Hausmeister/AppIcon.icon --export-image …` (in Icon Composer enthalten) rendert alle
  Varianten ohne Xcode.

**ADR-28 – Automationen, Szenen und Skripte ausführen.**
- **Nur Ausführen:** Die App erstellt und bearbeitet nichts; Konfiguration bleibt in Home Assistant.
- **Dienste wie im Frontend:** `automation.trigger` mit `skip_condition: true` („Aktionen ausführen“),
  `scene.turn_on`, `script.turn_on` und zum Abbrechen `script.turn_off`. Ob ein Skript laufen darf, folgt
  `canRun` (Modus, `current`, `max`).
- **Pflichtfelder:** Skripte mit `required`-Feldern in `get_services` führt das Frontend erst nach dem
  Ausfüllen aus. Die App hat dafür kein Formular und sperrt den Knopf mit Hinweis.
- **Sprache:** Siehe ADR-29.

**ADR-29 – Sprachen und Willkommensbildschirm.**
- **Sprachen:** Deutsch, Englisch und Französisch, nach der Systemsprache (`CFBundleLocalizations`).
  Andere Sprachen fallen auf Englisch zurück (`DEVELOPMENT_LANGUAGE = en`).
- **Ein String Catalog:** `Hausmeister/Localizable.xcstrings` im App-Target, Schlüssel sind die deutschen
  Texte. SwiftUI-Literale in den Package-Views lösen aus `Bundle.main` auf; `String`-Texte im Package
  nutzen `String(localized:)`, das ebenfalls `Bundle.main` liest. So gibt es nur eine Übersetzungsdatei.
- **Mengen:** Einzahl und Mehrzahl stehen als ganze Sätze im Code („1 Problem“ / „%lld Probleme“), weil
  Französisch andere Wortstellungen braucht als Deutsch.
- **Texte aus Home Assistant:** Zustände, Reparaturen und Integrationsnamen kommen in der App-Sprache vom
  Server (`frontend/get_translations` mit `Bundle.main.preferredLocalizations`).
- **Gespeicherte Werte sind sprachunabhängig:** Akzentfarben werden über eine feste ID gespeichert
  (`system:purple`), alte deutsche Namen werden weiter gelesen.
- **Willkommensbildschirm:** Erscheint einmal vor der ersten Einrichtung (`Hausmeister.welcomeSeen`),
  mit App-Icon und drei Punkten nach dem Muster der Apple-Onboarding-Bildschirme.

**ADR-30 – Automatisch erzeugte Dashboards (Strategien).**
- **Vorbild:** `expandLovelaceConfigStrategies` im Frontend. Dashboard-, View- und Section-Strategien werden
  nacheinander aufgelöst und jeweils als `{...basis, ...erzeugt}` zusammengeführt. Das Ergebnis ist eine
  normale Lovelace-Konfiguration, die durch denselben Parser und dieselben Karten läuft wie ein
  gespeichertes Dashboard.
- **Portiert:** `original-states` (`generate-lovelace-config.ts`), `map`, `areas` mit `areas-overview` und
  `area`, dazu `generateEntityFilter` und die `supportsXCardFeature`-Prüfungen als `CardFeatureSupport`.
  Iframe- und Energie-Strategie bleiben wie bisher im Parser bzw. Repository.
- **Wann neu erzeugt wird:** `StrategyExpansionKey` aus gespeicherter Konfiguration, Registries
  (Entitäten, Geräte, Bereiche, Etagen), der Menge der Entitäts-IDs und der Sprache. Zustandsänderungen
  allein erzeugen nichts neu, wie im Frontend; Live-Werte kommen über die Karten. Das alte Ergebnis bleibt
  sichtbar, bis das neue fertig ist.
- **Neue Daten:** Etagen-Registry (`config/floor_registry/list`), Entitäts-Labels und die
  `title`-Übersetzungen für Domainnamen („Licht“, „Sensor“), nach denen das Frontend sortiert.
- **Neue Karten dafür:** `empty-state`, `starting`, `recovery-mode`, `error`, `entity-button` (Alias von
  `button`) und Kopf-/Fußzeilen der Entities-Karte (`buttons`, `graph`, `picture`).

**ADR-31 – Tile-Features.**
- **Umfang:** Alle 57 Feature-Typen des Frontends (`create-card-feature-element.ts`) für Tile-, Bereichs-,
  Thermostat- und Luftbefeuchter-Karte. Welche Features eine Entität bekommt, entscheidet
  `CardFeatureSupport` nach denselben Regeln wie die `supportsXCardFeature`-Funktionen.
- **Wenige Bausteine:** Knopfgruppe, Modus-Auswahl (Knöpfe oder Menü), Schieberegler, Stepper mit
  verzögertem Senden und Daten-Features (Trend, Balken, Vorhersage). Die zwölf Modus-Features sind nur
  Tabelleneinträge (`ModeFeatureSpec`: Optionsliste, aktueller Wert, Dienst).
- **Anordnung:** `FeatureLayout` portiert `computeCardFeatureLayout`: `inline` setzt das erste Feature
  neben den Inhalt und den Rest in bis zu zwei Spalten darunter. Die Kartenhöhe im Raster folgt daraus
  wie im Frontend.
- **Favoriten:** Positionen, Lichtfarben und Timer-Vorgaben stehen in den Optionen des erweiterten
  Registry-Eintrags (`config/entity_registry/get`, ohne Admin-Rechte). Er wird pro Entität einmal geladen.
- **Bereichs-Steuerung:** liest nur die Entitäten des Bereichs, damit eine Bereichskarte nicht bei
  jeder Zustandsänderung im Haus neu gezeichnet wird. Schalten wie `toggleGroupEntities`: ist eine an,
  gehen alle aus; fahrende Abdeckungen werden gestoppt.
- **Alarmcode:** Wird nur abgefragt, wenn die Zentrale einen verlangt, und nie gespeichert.

**ADR-32 – Eingebaute Panels und Home-Strategie.**
- **Panels als Dashboards:** `home`, `light`, `climate`, `security` und `maintenance` aus `get_panels`
  erscheinen als `DashboardSummary.Mode.panel`. Das Repository baut ihre Konfiguration wie die
  `ha-panel-*`-Komponenten des Frontends: Licht, Raumklima und Wartung sind je eine View-Strategie, Sicherheit
  und Home lesen ihre Einstellungen (Warnungen, Favoriten, Kurzbefehle) aus
  `frontend/get_system_data` (`security`, `home`).
- **Portiert:** `home` mit `home-overview`, `home-area`, `home-media-players`, `home-other-devices`; die
  View-Strategien `light`, `climate`, `security`, `maintenance`; die Abschnitts-Strategien
  `common-controls` (Vorschläge über `usage_prediction/common_control`), `device` und `entities`.
- **Navigation:** Pfade ohne führenden Schrägstrich (`areas-living_room`) sind wie im Frontend relativ zum
  aktuellen Dashboard; Query-Parameter (`?historyBack=1`) werden ignoriert. Unteransichten bekommen einen
  Zurück-Knopf (`back_path`, sonst die Ansicht, aus der sie geöffnet wurden).
- **Bewusst weggelassen:** Knöpfe, die Frontend-Dialoge öffnen (Gerät hinzufügen, Bereich zuordnen). Die
  App richtet keine Geräte ein; Links in die HA-Einstellungen bleiben erhalten.
- **Stolperfalle:** `JSONValue` ist `ExpressibleByNilLiteral`. Ein `nil` in einem Ausdruck vom Typ
  `JSONValue` wird zu `.null`, nicht zu „kein Wert“. Generierte Listen filtern `.null` deshalb heraus.

**ADR-33 – Zeilen, Abzeichen und Bild-Elemente.**
- **Zeilen der Entities-Karte:** wie `create-row-element.ts`. Neben Schalter, Knopf und Schloss gibt es jetzt
  Thermostat (Modus, Ziel, aktuell), Zahl (Schieberegler bei `mode: slider` oder `auto` mit höchstens
  256 Schritten, sonst Eingabefeld), Auswahl, Text, Datum/Uhrzeit (nativer Picker), Timer (Countdown),
  Ventil und Abdeckung, Mediaplayer, Wetter, Ereignis und Zeitstempel-Sensoren. Sonderzeilen: `attribute`,
  `text`, `buttons`, `button`/`call-service`, `conditional`. `type: x-entity` erzwingt das Verhalten
  der Domain `x`. `cast` bleibt leer wie im Frontend ohne Cast-fähigen Browser.
- **Abzeichen:** `entity` und das alte `state-label`, `alert` (Farbe und Pulsieren im Alarmzustand),
  `shortcut`, `entity-filter` (ein Abzeichen je passender Entität, sonst nichts) sowie `power-total`,
  `gas-total` und `water-total` aus den Raten der Energiequellen. Alle teilen eine Kapsel (`BadgeCapsule`).
- **Bild-Elemente:** `conditional` blendet seine Elemente nach den Bedingungen ein.
- **Swift 6:** Statische Hilfsfunktionen in `View`-Typen sind MainActor-isoliert. Reine Berechnungen
  sind deshalb `nonisolated`, sonst schlägt die Laufzeitprüfung in Tests fehl.

**ADR-34 – Widgets, Steuerelemente und Kurzbefehle.**
- **Vorbild:** die offizielle HA-App (`Sources/Extensions/Widgets`, `Sources/Extensions/AppIntents`).
  Übernommen: Entitäten-, Skript-, Sensor-, Seiten-, Anzeige- und Details-Widgets; Steuerelemente für Licht,
  Schalter, Ventilator, Abdeckung, Skript/Szene, Seite, Entität und App; Kurzbefehle für Schalten,
  Helligkeit, Temperatur, Abdeckung, Schloss, Ausführen, Zustand, Template, Aktion, Ereignis, Kamerabild und
  Seite öffnen. Nicht übernommen: Assist (Sprachpipeline), Live Activities, Standort- und Sensor-Updates
  (brauchen die `mobile_app`-Integration, die diese App nicht registriert) sowie die Bereichs-, Energie-,
  Kalender- und To-do-Widgets.
- **Ein Ziel, zwei Prozesse:** Das Widget-Target `HausmeisterWidgets` ist ein eigener Prozess. App und
  Erweiterung teilen die App Group `group.<Bundle-ID>`: Server in deren UserDefaults (`HAServerStore`),
  Zugangsdaten mit der App Group als Keychain-Zugriffsgruppe (`KeychainStore`). Ältere Einträge
  (Standard-UserDefaults, Standard-Keychain-Gruppe) werden beim ersten Lesen verschoben, niemand muss sich
  neu anmelden. Ohne Entitlement (`swift test`, unsignierte Builds) fällt alles auf den Prozess zurück.
- **Katalog statt Live-Store:** Die Erweiterung hat keine WebSocket-Verbindung. Die App schreibt nach jedem
  Resync, Registry-, Übersetzungs- oder Dashboard-Wechsel einen Katalog in die App Group (`HAWidgetCatalog`):
  Namen, Icons, Bereiche, Genauigkeit, Dashboards und die Zustandstexte, aber keine Zustände. Auswahllisten
  in Kurzbefehlen und Widget-Einstellungen sind damit sofort und offline da. Werte holen Widgets immer per
  REST, nur für ihre eigenen Entitäten (`/api/states/<id>`). Offline zeigen sie „—“, nie einen alten Wert.
- **Aktualisierung:** Zeitleiste alle 15 Minuten, nach jeder Aktion (600 ms Wartezeit wie
  `ControlRefreshDelay` der offiziellen App) und wenn die App in den Hintergrund geht oder den Katalog neu
  schreibt.
- **Code-Ablage:** Intents und App-Entitäten liegen in `Shared/`, einem synchronisierten Ordner, der zu App
  und Erweiterung gehört. Kurzbefehle laufen in der App, Widget-Knöpfe und Steuerelemente in der Erweiterung,
  „Öffnen“-Intents (`openAppWhenRun`) in der App über `DeepLinkRouter`. Widget-Taps nutzen
  `hausmeister://`-Links (`HADeepLink`). Die Siri-Phrasen stehen in `AppShortcuts.xcstrings`.
- **Ein Typ pro Auswahl:** Licht, Schalter, Abdeckung usw. sind eigene App-Entitäten. So zeigt jede Auswahl
  nur Passendes, wie in der offiziellen App.
- **Swift 6 mit MainActor als Standard:** Typen mit `@Parameter` werden über `: nonisolated AppIntent`
  angebunden (nicht `nonisolated struct`, das lässt der Property-Wrapper nicht zu). Alle anderen Intent-,
  Entitäts- und Provider-Typen sind `nonisolated struct`.
- **Service-Calls** baut `IntentActions` (HADashboard), getestet. `ToggleResolver` bleibt die Quelle für
  das Umschalten.

**ADR-35 – Kiosk-Modus, App-Sperre, Schnellaktionen, Spotlight.**
- **Gerät statt Server:** Kiosk und App-Sperre gelten pro Gerät (Standard-UserDefaults), Schnellaktionen pro
  Server. Die Regeln (Leerlauf, Nacht 22–6 Uhr, Wartezeit der Sperre, Auswahl der Schnellaktionen,
  Spotlight-Einträge) liegen testbar in `HACore/AppSupport`.
- **Kiosk:** Berührungen erkennt ein `UIGestureRecognizer` am Fenster, der nie selbst erkennt
  (`cancelsTouchesInView = false`, sofort `.failed`). So zählen auch Scrollen und Sheets, ohne Gesten zu
  stören. Ein Timer prüft alle 5 s. „Zurück zum Start“ erhöht `homeToken`; die Dashboard-Ansicht hängt an
  dieser ID und wird neu aufgebaut (erste Ansicht, Popups zu). Abdunkeln ist ein schwarzes Overlay mit Uhr
  statt `UIScreen.brightness`, damit nach einem Absturz keine falsche Helligkeit bleibt; die weckende
  Berührung löst nichts aus. Vollbild über `.detailOnly`, versteckte Navigationsleiste,
  `statusBarHidden` und `persistentSystemOverlays(.hidden)`; der Ansichtsumschalter liegt im Inhalt und
  bleibt. Beim Einschalten springt die App sofort zum Start-Dashboard, sonst säße man in den Einstellungen
  ohne Navigation fest.
- **Authentifizierung:** `deviceOwnerAuthentication` (Biometrie mit Gerätecode als Rückfall). Ohne Gerätecode
  gibt es nichts zu prüfen; dann gelingt Entsperren immer, sonst sperrte man sich aus. Einschalten der
  App-Sperre verlangt eine erfolgreiche Prüfung. Widgets, Steuerelemente und Kurzbefehle bleiben bewusst ohne
  Sperre, wie bei der offiziellen App.
- **Schnellaktionen:** `UIApplicationShortcutItem` über einen Scene-Delegate (SwiftUI hat dafür keine
  API). „Ausführen“ läuft nur intern über `DeepLinkRouter.pendingRun`, nie über das URL-Schema, damit keine
  Webseite oder fremde App über einen Link Skripte starten kann. Standard sind die ersten vier Dashboards.
- **Spotlight:** `CSSearchableItem` (läuft ab iOS 17, anders als `IndexedEntity`) mit dem
  `hausmeister://`-Link als ID, neu indiziert, wenn sich der Katalog ändert. Treffer öffnen Details statt
  etwas auszuführen, ein Suchtreffer soll nichts schalten. Abschaltbar; Abmelden leert den Index.

**ADR-36 – Kamera-Livestreams und Seitenleiste.**
- **Stream-Auswahl wie `ha-camera-stream`:** `camera/capabilities` liefert die Stream-Typen. Bei `hls`
  holt `camera/stream` die Playlist (Token in der URL) für `AVPlayer`. Sonst, auch bei reinen
  WebRTC-Kameras, der MJPEG-Proxy `/api/camera_proxy_stream/<id>?token=<access_token>`, den jede Kamera
  kann. WebRTC selbst bräuchte eine Fremdbibliothek.
- **MJPEG:** Home Assistant kündigt im Header eine andere Boundary an, als es schreibt, und
  durchgereichte Kameras haben eigene Formate. Der Parser sucht deshalb JPEG-Startmarker, nimmt
  `Content-Length` aus dem Teil-Header, wenn vorhanden, und sonst den Endmarker. Pro Datenpaket zählt
  nur das neueste Bild; dekodiert wird außerhalb des Main Actors (`byPreparingForDisplay`).
- **Lebensdauer:** Streams laufen nur, solange die Ansicht sichtbar und die App aktiv ist. Nach
  Abbrüchen gibt es einen neuen Versuch mit dem aktuellen Token (er wechselt alle 5 Minuten); nach drei
  Fehlschlägen zeigt die Ansicht wieder Standbilder alle 10 s.
- **Wo live:** Kamera-Details immer (mit Vollbild), Bildkarten nur mit `camera_view: live`; der
  Standard `auto` bleibt wie im Frontend bei Standbildern.
- **Seitenleiste:** `computePanels`/`panelSorter` aus `ha-sidebar.ts` nachgebaut. Standard sind
  `panelOrder` und `hiddenPanels` aus `frontend/get_user_data` (Schlüssel `sidebar`), dazu
  `show_in_sidebar` und `default_visible` der Panels. Das Standard-Panel bleibt sichtbar. Eine
  Anpassung in der App ersetzt beides und wird pro Server lokal gespeichert, nicht nach Home Assistant
  zurückgeschrieben: die App soll die Web-Seitenleiste nicht verändern. Dashboards, die später dazukommen,
  folgen den Regeln von Home Assistant. Eingebaute Panels (Übersicht, Beleuchtung, …) halten sich jetzt
  ebenfalls an `show_in_sidebar`.

**ADR-37 – Datumsauswahl für Verläufe, Automationen und Szenen ansehen.**
- **`HistoryWindow`:** Statt fester Bereiche mit Endzeit gibt es ein Zeitfenster mit Start und Ende, das
  entweder eine Vorgabe ist (1 Std. … 30 Tage) oder aus dem Datumsdialog kommt. Für einen frei gewählten
  Zeitraum wählt die App die Statistik-Auflösung nach der Länge (unter 3 Std. Zustandsverlauf, dann
  5 Minuten, Stunde, Tag, ab gut einem Jahr Monat), damit auch lange Zeiträume schnell laden.
  „Früher“/„Später“ verschieben um die eigene Länge, nie über jetzt hinaus.
- **Wo:** Details (mit neuem Logbuch-Abschnitt für denselben Zeitraum), Graph-Detail, Logbuch-Karte
  (Kalender-Knopf öffnet ein Logbuch mit Zeitraumwahl) und Energie-Zeitraum (nur ganze Tage, da
  Energiestatistiken stündlich sind).
- **Automationen/Skripte:** `automation/config` und `script/config`, Szenen über
  `GET /api/config/scene/config/<id>`. Alle drei verlangen in Home Assistant Admin-Rechte; die App fragt
  sie nur für Admins an. Andere Nutzer sehen, was im Zustand steht: Modus, letzte Ausführung, bei Szenen
  die Mitglieder aus dem Attribut `entity_id`. Bearbeiten gibt es bewusst nicht.
- **Lesbare Schritte:** `HAConfigDescriber` (HACore, testbar) formuliert die verbreiteten Auslöser-,
  Bedingungs- und Aktionstypen als Satz mit Namen statt IDs, verschachtelte Blöcke (`choose`, `if`,
  `repeat`, `parallel`, `and`/`or`/`not`) als eingerückte Gruppen. Unbekannte Typen zeigen ihren Namen;
  die YAML-Ansicht (`HAYAML`) zeigt immer die vollständige Konfiguration. Das Frontend formuliert noch
  feiner (`describeTrigger`, `describeAction`); das nachzubauen hieße, seine Übersetzungslogik zu kopieren.
- **Namen wie im Frontend:** Der Editor speichert Entitäten in Geräte-Schritten und Zielen oft als
  Registry-ID; die App löst sie für Admins über `config/entity_registry/list` auf. Zustände erscheinen wie
  in HA übersetzt („Zuhause“ statt `home`), Geräte-Schritte in Worten mit Schwellwert, gelöschte Geräte als
  „Unbekanntes Gerät“. Geprüft an 26 echten Automationen und Skripten.
- **YAML:** auswählbar, mit Kopieren-Knopf (Zwischenablage, Haptik) und Teilen.

### Entitätenliste

- **`EntityListQuery` (HACore, testbar):** Suche, Filter und Sortierung. Nach Bereich oder Typ sortiert entstehen
  Abschnitte, „Ohne Bereich“ steht immer am Ende.
- **Nicht im `body` berechnet:** Sonst würde jeder `state_changed` die ganze Liste neu aufbauen. Ein `task` rechnet
  bei geänderter Abfrage, Registry oder ID-Menge neu; nur wenn das Ergebnis von Zuständen abhängt (Status-Filter,
  „Zuletzt geändert“), zusätzlich alle 3 s. Die Werte in den Zeilen bleiben live.
- **Status:** „Aktiv“ folgt `stateActive` des Frontends, ohne Domains, die nie „aus“ sind (Sensoren, Auswahl, …).
- **Details:** `EntityDetailsPage` zeigt `MoreInfoContent` als Seite statt als Sheet.

### Assist und Benachrichtigungen

- **Assist** läuft über `assist_pipeline/run` (Start- und Endstufe `intent`), ohne Pipelines über
  `conversation/process`. `HAAssistReply` setzt die Ereignisse zu einer Antwort zusammen; `AssistChat` hält das
  Gespräch für die Sitzung.
- **Kein Wiederholen nach Verbindungsabbruch:** Abonnements sendet die WebSocket-Verbindung nach einem Abbruch
  erneut. Bei Assist hieße das, einen Befehl doppelt auszuführen. Dafür gibt es `runOnce`: Der Stream endet mit
  einem Fehler und wird nie erneut gesendet.
- **Benachrichtigungen** kommen über `persistent_notification/subscribe`. Nach jedem (Wieder-)Verbinden liefert
  Home Assistant den ganzen Stand (`current`). Verwerfen ist ein Dienst und gilt für alle Benutzer.

### Demo-Modus (`HACore/Demo`)

- `DemoServer` ist ein Home Assistant im Prozess. `URLSessionHTTPTransport` und die WebSocket-Factory leiten den
  Host `demo.hausmeister.invalid` dorthin; Client, Dashboards und Karten laufen unverändert darüber.
- Zustände liegen in `demo-state.json` in der App Group, damit Widgets und Kurzbefehle dasselbe Zuhause sehen.
  Jeder Start und jedes Ende setzt sie zurück.
- `HAServerStore.setDemoActive` schaltet `load()` auf die Demo um. Eigener Server und Schlüsselbund bleiben
  unberührt (`loadHome()`), `AppModel.startDemo()`/`endDemo()` wechseln die Sitzung.
- Widgets ohne Auswahl oder mit Entitäten des eigenen Zuhauses zeigen in der Demo Beispiele (`DemoExamples`). Der
  Katalog des eigenen Servers liegt solange in `widget-catalog-home.json`.
- Die Watch rechnet ihre eigene Kopie der Demo: Schalten auf der Uhr ändert die Demo auf dem iPhone nicht.
- Namen stehen als `‹en|de|fr›` im JSON (`DemoLanguage`).

### SSH-Shell (HATerminal)

- **Bibliotheken:** Citadel 0.11.1 (SSH-Client auf SwiftNIO SSH) und SwiftTerm 1.10.1 (Terminal-Emulator mit
  UIKit-View), beide exakt gepinnt. Citadel ab 0.12 bezieht swift-nio-ssh aus einem fremden Fork, SwiftTerm ab
  1.11 bringt Build-Plugins mit, die in Xcode eine Freigabe verlangen.
- **Schlüssel:** Ed25519 (in der App erzeugt oder importiert), ECDSA P-256/384/521 und RSA (importiert, private
  Werte selbst aus dem OpenSSH-Format gelesen).
- **RSA mit SHA-2:** Citadel signiert RSA nur als `ssh-rsa` (SHA-1), das OpenSSH seit 8.8 ablehnt.
  `RSASHA2PrivateKey<Hash>` ist deshalb ein eigener `NIOSSHPrivateKeyProtocol`-Schlüssel: PKCS #1 v1.5 über
  SHA-512 oder SHA-256 mit `_CryptoExtras`, Algorithmus `rsa-sha2-512` bzw. `rsa-sha2-256` (RFC 8332). Citadel
  bietet eine eigene Anmeldemethode nur einmal pro Verbindung an; lehnt der Server SHA-512 ab (etwa Dropbear),
  verbindet sich `SSHShellSession` deshalb neu und versucht SHA-256. swift-nio-ssh schreibt das Präfix eines
  eigenen Schlüssels aber auch in den Schlüssel-Blob, der `ssh-rsa` heißen muss; `RSASHA2PublicKey.write(to:)`
  überschreibt das gerade geschriebene Präfix und meldet die korrigierte Länge zurück. Ein Test prüft den Blob
  gegen den öffentlichen Schlüssel aus der Schlüsseldatei; beim Update von swift-nio-ssh erneut prüfen.
- **Passphrasen:** Citadel akzeptiert nur weniger als 18 bcrypt-Runden, aktuelles `ssh-keygen` schreibt mehr.
  Deshalb entschlüsselt `SSHKeyDecryption` selbst (bcrypt_pbkdf aus dem Target `CBcryptPBKDF`, AES-CTR/CBC
  über CommonCrypto) und gibt Citadel einen unverschlüsselten Schlüssel; die Passphrase bleibt im Schlüsselbund.
- **Hostschlüssel:** Trust on first use. Unbekannte und geänderte Schlüssel fragt `SSHShellSession` per
  Fingerabdruck (SHA256, wie OpenSSH) beim Benutzer an, bestätigte liegen in `SSHKnownHosts`.
- **Lebensdauer:** `TerminalController` gehört zur Server-Session in `AppModel`, damit Verbindung und
  Scrollback das Verlassen des Bildschirms überstehen. Ein- und Ausgabe laufen über einen einzigen
  AsyncStream, damit Tastendrücke in Reihenfolge ankommen.

### iCloud-Abgleich (CloudSync)

- **Zwei Speicher:** Der iCloud-Schlüsselbund (`kSecAttrSynchronizable`) ist auch ohne erweiterten Datenschutz
  Ende-zu-Ende verschlüsselt. Dort liegen Token, SSH-Geheimnisse und alles, was das Zuhause beschreibt (Adressen,
  Hostschlüssel, Dashboards). `NSUbiquitousKeyValueStore` ist das nicht, und Apple rät dort von persönlichen Daten
  ab; er bekommt nur Darstellung und Sortierung.
- **Kopie statt Umzug:** Die gerätegebundenen Einträge (`KeychainStore`, `ThisDeviceOnly`) bleiben, Widgets und
  Hintergrund lesen weiter nur sie. Die iCloud-Kopie hat einen eigenen Service und ist nur entsperrt lesbar.
- **Dreiwege-Vergleich (`CloudSyncEngine`):** Gerät, iCloud und zuletzt gemeinsamer Stand. Löschen schreibt einen
  Grabstein; ein fehlender Eintrag löscht nie etwas. Nach Neuinstallation oder Wiederherstellung passt der Marker
  nicht mehr, und der gemeinsame Stand wird verworfen. Bei Einstellungen gewinnt iCloud, bei Anmeldung und
  SSH-Geheimnissen entscheidet der Benutzer.
- **Anmeldung:** Geteilt wird das Refresh-Token ohne Access-Token (wie bei der Watch). Ein abgelehntes Token löscht
  die Kopie in iCloud nicht (die Ablehnung kann von einem fremden Server im selben Adressbereich kommen). Abmelden
  fragt, ob nur dieses Gerät oder alle gemeint sind; nur dann wird widerrufen.
- **Ein Zuhause, mehrere IDs:** Gleiche externe Adresse gilt als derselbe Server, lokale Adressen nicht.

## Xcode-Projekt (Format `project.xcproj`, Xcode 27)

Die lokale Package-Abhängigkeit ist so eingetragen (nicht dokumentiert, durch Ausprobieren ermittelt):
```
"packages": [ { "kind": "local", "path": "Packages/HausmeisterKit" } ],
target: "dependencies": [ { "kind": "package", "product-name": "HACore" } ],
        "package-product-members": [ { "build-phase": { "build-phase": "frameworks" }, "product-name": "HACore" } ]
```
`xcprojformatter` verwirft unbekannte Schlüssel ohne Fehlermeldung.

Eine xcconfig als Basis einer Konfiguration heißt im neuen Format `specialized-configurations` und die
Datei muss im Gruppenbaum stehen. Das Widget-Target ist ebenfalls mit `xcrun xcodeproj` angelegt (`target add … --product-type
app-extension`, `group add --filesystem-path`, `group include`, `pkg link`, `target phase add-copy
--destination plugins` und `group include HausmeisterWidgets.appex --group Products --phase 4`). Achtung bei
`setting set-multi`: Nach `--` gilt alles als Wert, auch `--target`. Am einfachsten setzt man das mit dem mitgelieferten Werkzeug
`xcrun xcodeproj` (`group add`, `group add-file`, `config set … --target Hausmeister`):
```
"specialized-configurations": [ { "name": "Debug", "file": "Config/Signing.xcconfig" }, … ]
```
Target-Einstellungen gehen der xcconfig vor. Deshalb stehen `DEVELOPMENT_TEAM` und
`PRODUCT_BUNDLE_IDENTIFIER` nicht im Target, sondern in `Config/Signing.xcconfig`. Die bindet mit
`#include?` die ignorierte `Signing.local.xcconfig` ein; fehlt sie, baut das Projekt ohne Team.

## Tests

`cd Packages/HausmeisterKit && swift test`: 57 Tests (Parser, Stable IDs, Diff, Repository/Sync, WebSocket
inkl. Reconnect/Replay, Auth/Refresh, REST, Entity Store).

**ADR-19 – Start-Dashboard und Offline-Start.**
- **Reihenfolge beim Start:** Auswahl in der App (pro Server, Einstellungen oder langes Drücken in der
  Seitenleiste), sonst das Standard-Panel aus Home Assistant (`frontend/get_user_data`, danach
  `frontend/get_system_data`, jeweils Key `core`, Feld `default_panel`, wie `getDefaultPanelUrlPath`), sonst
  `lovelace`, sonst das erste Dashboard. Gelöschte oder nicht native Panels (z. B. HAs neues `home`) werden
  übersprungen.
- **Gespeicherte Liste:** Die Dashboard-Liste (Panels, Dashboard-Liste und Standard-Panel) wird neben den
  Konfigurationen gespeichert. Ohne Verbindung startet die App sofort mit Seitenleiste und Start-Dashboard aus
  dem Cache und markiert es als „Offline-Kopie“. Ein Dashboard wird nur dann abgewählt, wenn die Liste vom
  Server bestätigt ist.
- **Keine Zustände im Cache:** Entitätszustände werden bewusst nicht gespeichert, Home Assistant bleibt die
  einzige Quelle. Offline zeigen Karten deshalb „—“.

**ADR-20 – Große Dashboards.** Section-Raster werden in Bänder zerlegt, also Reihen, die keine Section
überspannt (`GridAutoPlacement.bands`). Jedes Band ist ein eigenes Raster in einem `LazyVStack`, die Anordnung
bleibt identisch mit dem CSS-Grid. Masonry-Spalten sind ebenfalls lazy. Gebaut wird nur, was sichtbar ist;
Entity-Updates treffen weiterhin nur die betroffene Karte (ADR zur Entity-Synchronisierung).

**ADR-21 – Liquid Glass, Akzentfarbe, Versionsprüfung.**
- **Liquid Glass (iOS 26+):** Glas nur auf der Navigations- und Bedienebene, wie in den Human Interface
  Guidelines verlangt: Ansichtsumschalter, Verbindungs- und Fehler-Kapseln, „Offline-Kopie“. Karten sind
  Inhalt und bleiben ohne Glas, also kein Glas auf Glas. Navigationsleisten, Seitenleiste und Sheets bekommen
  das Systemglas automatisch. `Glass.swift` kapselt `glassEffect`/`GlassEffectContainer` mit Fallback auf
  Materialien für iOS 17–25. Das einzige auffällige Element ist der Ansichtsumschalter: Die ausgewählte Ansicht
  ist in der Akzentfarbe getönt, mit automatisch schwarzer oder weißer Schrift.
- **Akzentfarbe:** Drei Quellen. „Home Assistant“ ist der Standard: `--primary-color` des Themes, ohne Theme
  HAs eigenes `#009ac7`, View-Themes färben ihre View. „System“ ist iOS-Blau. „Eigene“ bietet die
  Systemfarben, die sich an Dunkelmodus und erhöhten Kontrast anpassen, plus einen Farbwähler. Die Farbe
  wirkt als App-Tint und über `\.accentOverride` in den Dashboards. Zustandsfarben von Geräten bleiben
  unberührt.
- **Versionsprüfung:**
  - **Quellen:** Zuerst `update.home_assistant_core_update`, falls vorhanden (Supervisor-Installationen).
    Sonst das Manifest, das HAs `version`-Integration auch nutzt: `version.home-assistant.io/stable.json`,
    `homeassistant.default`, anonym abgerufen.
  - **Vergleich:** Nach PEP 440 für HA-Versionen, also dev < beta < Release.

**ADR-38 – iPad-Menüleiste, mehrere Fenster, YAML-Syntaxfarben.**
- **Menüs:** `HausmeisterCommands` (SwiftUI `Commands`) füllt die Standardmenüs und ergänzt „Ausführen“.
  Die Befehle wirken auf das aktive Fenster: `MainView` und `DashboardScreen` veröffentlichen ihre Aktionen
  per `focusedSceneValue`; ohne Anmeldung sind die Befehle deaktiviert.
- **Kürzel:** ⌘1–⌘9 wählen die ersten neun Dashboards der Seitenleiste (in deren Reihenfolge), ⌥⌘1–⌥⌘9
  öffnen sie in einem eigenen Fenster. Jedes Kürzel kommt nur in einem Menü vor.
- **Fenster:** `UIApplicationSupportsMultipleScenes`; eine zweite `WindowGroup(for: DashboardWindow.self)`
  startet mit dem gewünschten Dashboard. Alle Fenster teilen sich Sitzung, Verbindung und Entitäten.
- **YAML-Farben:** `HAYAMLHighlighter` (HACore, getestet) zerlegt genau das YAML, das `HAYAML` schreibt
  (Schlüssel, Strings, Zahlen, Schlüsselwörter, Jinja-Vorlagen, Block-Strings). Die Farben sind die des
  Xcode-Standard-Themes hell/dunkel. Block-Strings rückt der Emitter jetzt korrekt unter ihrem Schlüssel ein.

**ADR – Live-Aktivitäten mit eigenem Push-Server.** Die App aktualisiert Live-Aktivitäten aus dem
WebSocket, solange sie läuft. Für die Zeit danach gibt es `PushServer/`, einen kleinen eigenständigen
Dienst (Python, aiohttp, HTTP/2 zu APNs), statt einer Home-Assistant-Integration: er braucht keinen
Neustart von Home Assistant und lässt sich unabhängig testen und betreiben. Die App registriert pro
Aktivität deren APNs-Token; authentifiziert wird mit dem Home-Assistant-Zugriffstoken der App, das der
Server bei Home Assistant prüft, sodass es kein zweites Geheimnis gibt. Der Inhalt der Aktivität ist der
Roh-Zustand (Zustand, wenige Attribute, letzte Änderung) und wird erst in der Widget-Erweiterung mit
Übersetzungen und Symbolen der App formuliert. So senden App und Server dasselbe JSON, und der Server muss
weder Übersetzungen noch Symbol-Zuordnungen kennen. Ein Test im Server prüft, dass beide Attributlisten
übereinstimmen.

**ADR – Mobile-App-Integration wie die offizielle App.** Hausmeister registriert sich über
`/api/mobile_app/registrations` und spricht danach über den Webhook des Geräts (ohne Zugriffstoken, mit
Nabu-Casa-Cloudhook als Ausweichweg). Protokoll, Sensor-Format und das Lesen von Benachrichtigungen
(`HAMobileApp`, `HANotification`) liegen in HACore und sind per `swift test` geprüft; die App liefert nur
Gerätedaten (`DeviceSensors`, `LocationTracker`) und die Darstellung. Sensor-`unique_id`s und Zustände
folgen der offiziellen App, damit bestehende Automationen weiterlaufen. Verschlüsselung der Webhook-Daten
(`supports_encryption`) wird nicht genutzt: die Verbindung zum eigenen Server ist ohnehin TLS oder LAN.
Benachrichtigungen kommen über zwei Wege: „local push“ über den WebSocket (mit Empfangsbestätigung, sonst
weicht Home Assistant auf Push aus) und `push_url` beim eigenen Push-Server, weil das Relay der offiziellen
App an deren APNs-Zertifikate gebunden ist. Aktionen brauchen unter iOS registrierte Kategorien; die
Notification-Service-Erweiterung legt pro Aktionssatz eine an, bevor die Mitteilung erscheint.

**ADR – Apple-Watch-App.**
- **Eigenständig nach der Einrichtung:** Die Watch-App (`HausmeisterWatch`, watchOS 10+, eigenes Target im
  iPhone-App-Bundle unter `Watch/`) spricht selbst per REST mit Home Assistant (`HAExtensionSession`, wie die
  Widgets). WebSockets sind unter watchOS außerhalb von Audio-Apps nicht erlaubt. Zustände werden alle 10 s
  (Details: 5 s) für die sichtbaren Entitäten geholt, solange die App aktiv ist; offline zeigt sie „—“.
- **Einrichtung vom iPhone (`WatchSync` ↔ `WatchModel`, WatchConnectivity):** Der Application Context
  (`HAWatchContext`, HACore, getestet) enthält Server, Zugangsdaten und Favoriten. Wie bei der offiziellen App
  bekommt die Watch eine Kopie des Refresh-Tokens; Home-Assistant-Refresh-Tokens rotieren nicht, beide Geräte
  erneuern unabhängig. Das Access-Token wird weggelassen, sonst änderte sich der Kontext alle 30 Minuten. Die
  Watch behält ihre eigenen Tokens, solange das Refresh-Token gleich bleibt. Ohne Server im Kontext
  (Abmelden) löscht die Watch alles.
- **Katalog:** Namen, Symbole, Bereiche und Zustandstexte kommen aus dem Widget-Katalog (`HAWidgetCatalog`),
  als Datei übertragen, wenn sich sein Hash ändert. Fehlgeschlagene Übertragungen werden wiederholt.
- **Rückfrage der Watch:** Direkt nach der Installation meldet `isWatchAppInstalled` auf dem iPhone oft noch
  `false` (im Simulator dauerhaft, wenn die Apps mit `simctl` installiert werden); dann verweigert iOS Kontext
  und Dateien. Die Watch fragt deshalb per `sendMessage` nach und bekommt den Kontext in der Antwort, ohne
  Katalog zusätzlich LZFSE-komprimiert, sofern er in eine Nachricht passt (60 KB). Sie fragt bei jedem Öffnen,
  damit sie auch einen Serverwechsel (Demo-Modus) bemerkt; Daten des alten Servers löscht sie dann.
- **Bedienung:** Tippen schaltet (Regel der Widgets) oder führt aus; Schlösser öffnen auf der Uhr nur über
  den Knopf in den Details. Regler folgen der Digital Crown und senden 0,6 s nach der letzten Drehung. Welche
  Regler es gibt, entscheidet `CardFeatureSupport` wie bei den Tile-Features.
- **Favoriten** werden auf dem iPhone pro Server gewählt und sortiert (Einstellungen → Apple Watch).
- **Komplikationen (`HausmeisterWatchWidgets`):** WidgetKit-Erweiterung der Watch-App. Server, Zugangsdaten
  (Keychain-Gruppe), Katalog und Favoriten liegen dafür ab 1.7 in der App Group der Watch; was 1.6 im
  Standardspeicher abgelegt hatte, verschieben `HAServerStore`, `KeychainStore` und `WatchModel` beim ersten
  Lesen. Werte holt die Erweiterung selbst per REST, alle 15 Minuten und nach jeder Aktion in der App.
  watchOS bietet konfigurierbare Komplikationen im Zifferblatt-Editor als fertige Auswahl an
  (`recommendations()`): eine je Favorit, neu berechnet, wenn sich Favoriten oder Katalog ändern. Tippen
  öffnet über `hausmeister://entity/<id>` die Details.
- **Schalten aus Komplikationen (watchOS 11+):** Rund und rechteckig sind `Button(intent:)` mit
  `ComplicationActionIntent` (läuft in der Erweiterung, wartet 600 ms auf den neuen Zustand, danach lädt
  WidgetKit neu). Es gilt die Tipp-Regel der Watch-App, Schlösser öffnen nur die Details. Das
  Favoriten-Widget ist eine `AccessoryWidgetGroup` mit drei Knöpfen. Ecke und Zeile bleiben Links. Unter
  watchOS 10 sind alle Komplikationen Links. Im Smart Stack schalten die Knöpfe zuverlässig; auf
  Zifferblättern öffnet watchOS je nach Version stattdessen die App (`widgetURL` bleibt deshalb gesetzt).
- **Steuerelemente (watchOS 26):** In derselben Erweiterung, als zweites `WidgetBundle`, das ein Starter
  nur ab watchOS 26 lädt (wie `WidgetLauncher` auf dem iPhone). „Gerät schalten“ ist ein
  `ControlWidgetToggle` mit Zielzustand (`IntentActions.turn`), „Skript oder Szene“ ein `ControlWidgetButton`.
  Die Auswahl bieten nur passende Domains an, Favoriten zuerst; Schlösser fehlen wie überall auf der Uhr.
  Eigene, kleine Typen statt der iPhone-Steuerelemente: Deren gemeinsamer Code (`Shared/Intents`) hängt an
  `ControlCenter` ab iOS 18 und an Typen, die es unter watchOS nicht gibt.
