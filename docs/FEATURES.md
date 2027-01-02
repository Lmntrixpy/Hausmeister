# Features

The full list of what Hausmeister can do. For a short overview, see the [README](../README.md#features).

- [Dashboards](#dashboards)
- [Cards](#cards)
- [Controls and details](#controls-and-details)
- [Automations, scenes and scripts](#automations-scenes-and-scripts)
- [Administration](#administration)
- [Assist and notifications](#assist-and-notifications)
- [Widgets, controls and Live Activities](#widgets-controls-and-live-activities)
- [Apple Watch](#apple-watch)
- [Shortcuts, Siri and system integration](#shortcuts-siri-and-system-integration)
- [Home Assistant App (mobile app integration)](#home-assistant-app-mobile-app-integration)
- [Kiosk mode and app lock](#kiosk-mode-and-app-lock)
- [iPad and keyboard](#ipad-and-keyboard)
- [SSH shell](#ssh-shell)
- [Appearance, languages and sync](#appearance-languages-and-sync)

## Dashboards

- **Loaded automatically:** all dashboards and views come from Home Assistant. Changes in the dashboard editor appear
  immediately, without a restart or flicker.
- **Layouts like the frontend's:** sections (12-column grid with `grid_options`, `column_span` and dense placement),
  masonry, panel and sidebar, plus visibility conditions, badges, headers and backgrounds.
- **Generated dashboards:** the default overview (`original-states`), `map`, `areas`, the Home panel with its area
  subviews, the lights, climate, security, maintenance and energy panels, and the section strategies `common-controls`,
  `device` and `entities` are generated natively.
- **Live updates:** `state_changed` updates only the affected card. The connection is restored automatically after
  interruptions.
- **Start dashboard:** the default dashboard set in Home Assistant, which you can override in the app.
- **Offline start:** the dashboard list and configurations are cached. States are deliberately not stored.
- **Custom sidebar:** hide and reorder dashboards. The default comes from your Home Assistant profile; changes only apply
  in the app.
- **Several homes:** sign in to several Home Assistant servers and switch between them at the top of the sidebar or in
  Settings → Home. Widgets, Shortcuts, Live Activities and the watch work with all of them, whichever one is open.
- **Find servers:** setup lists the Home Assistant servers on your network and fills in their addresses.
- **Protected access:** for servers behind mTLS or an access proxy such as Cloudflare Access. Choose a client certificate (.p12
  or .pfx) and enter HTTP headers during setup, or later in Settings → Home. Both apply to the app, widgets, Shortcuts and
  the watch. Behind a proxy that wants headers, custom cards only work if it sets a cookie after the first request.
- **Demo mode:** a simulated home with dashboards, devices and entities, entirely on the device and without a server.
  Start it from the welcome screen, during setup or in Settings → “Start demo mode”. You stay signed in to your own
  server; “End demo” takes you back to it.

## Cards

All standard cards, row types, badges, picture elements and tile features are native (sliders, modes, buttons, trend,
forecast and more).

- **Standard:** Tile, Button, Entities, Entity, Grid, Horizontal and Vertical Stack, Heading, Markdown (with templates),
  Sensor, Gauge, Thermostat, Weather Forecast, Calendar, Clock, Picture, Picture Entity, iframe, Glance, Light, Humidifier,
  History Graph, Statistics Graph, Statistic, Media Control, Alarm Panel, Area, Picture Glance, Picture Elements, Map,
  Logbook, To-do List (including Shopping List), Plant Status, Date, Toggle Group, Distribution, Alert, Updates, Shortcut,
  Conditional and Entity Filter.
- **Energy:** all energy cards (distribution, sources table, usage, solar, gas, water and device graphs, Sankey diagrams,
  gauges, grid balance, and date selection with comparison) and Home Assistant's energy panel with the views Overview,
  Electricity, Gas, Water and Now. With several grid connections, solar systems or batteries, “Combine sources” in the date
  selection switches between one value per type and one per source.
- **Home summary:** summaries for lights, climate, security, media, maintenance, energy, people and alerts, with the same
  rules and texts as in Home Assistant.
- **Admin cards:** repairs and discovered devices, for administrators only, with a native list that includes ignored
  repairs. Administrators also find these lists in the settings under “Administration”. Fixing and adding open the
  assistants in Home Assistant.
- **Timer list:** create, pause, extend and cancel the timers of a `timer_list`, live through
  `timer_list/item/subscribe`.
- **Popular custom cards, natively:** Mushroom, Bubble Card, Firemote and the Bambu Lab print status.
- **Other custom cards:** run in an isolated web view with the official frontend runtime and the real `hass` object.

## Controls and details

- **Real control:** switching, dimming, colours, temperature, media, scenes, scripts and automations, always through the
  matching Home Assistant services. Home Assistant provides the new state; the app simulates nothing.
- **Details:** tapping a card opens the entity's details, as in Home Assistant, with its history from 1 hour to 30 days,
  statistics with a min/max band for sensors with a `state_class`, and values when you touch the graph. History and
  statistics graphs open a large view of all their entities.
- **Editing values:** texts, dates and times (`text`, `input_text`, `date`, `time`, `datetime`, `input_datetime`) can be
  changed directly in the details.
- **Date selection:** choose a day, a time window within it, or a range with start and end in the details, the graph
  details, the logbook card and the energy date selection (whole days only). The details also show the logbook for the
  selected period.
- **Comparing and exporting history:** lay the previous period, a week earlier or any other start over the graph as a dashed
  line, and share the shown history as a CSV file.
- **Editing entities (administrators):** name, icon, area, labels, visibility and, for automations, scenes and scripts, the
  category, with the pencil in the details.
- **Browsing entities:** sort by name, entity ID, area, type or last change; filter by status, type, area, device,
  label, integration and primary entities. A tap opens the same details as on a dashboard: controls, history, logbook and
  attributes.
- **Camera live streams:** WebRTC with the lowest delay, otherwise HLS in the native player or Home Assistant's MJPEG
  stream. Live in the camera details (with full screen) and in picture cards with `camera_view: live`. WebRTC streams in
  the details have sound and, if the camera supports it, two-way audio through the microphone button. Home Assistant currently offers
  two-way audio as a preview feature that has to be turned on in its settings (Labs).

- **Favourites:** a page of entities you choose and sort yourself, independent of the dashboards and separate for each home.
  Add them on the page or with a swipe in the entity list.

## Calendars, to-do lists and media

What is available depends on what the integration supports.

- **Calendars:** add, change and delete events in the calendar card and the details, all-day and recurring ones too. For a
  series, choose between only this event and all following ones.
- **To-do lists:** due date and time, description, order, and deleting single items.
- **Media:** browse the media of a player and play from it, and group speakers.

## Automations, scenes and scripts

- **Running:** separate lists in the sidebar, grouped by area, searchable and filtered by label and category, showing when
  each was last run. Automations
  run their actions (without conditions, like “Run actions” in Home Assistant), scenes are activated, and running scripts
  can be stopped.
- **Scripts with input fields:** a form with matching controls (text, number, selection, entity, area, device, date, time).
  The Shortcuts action “Run Script with Input” takes values as JSON and asks for required ones that are missing.
- **Viewing:** triggers, conditions and actions as readable steps and as YAML; scenes with their entities and target
  states. Home Assistant only provides the full configuration to administrators.
- **YAML with syntax colours:** like in the Xcode editor (default light and dark themes), with line numbers.

Creating and editing stays in Home Assistant.

## Administration

Settings → Administration, only for administrators:

- **Updates:** versions, release notes, installing with progress (with a backup first, if the update supports it), skipping and
  checking for new ones.
- **Backups:** the existing backups, the state of the automatic ones, and creating one with progress. Restoring, downloading and
  deleting stay in Home Assistant.
- **Log:** the warnings and errors Home Assistant collected, with search, filter by level, details, sharing and clearing.
- **Restart:** checks the configuration first and shows when Home Assistant is running again.
- **Repairs and discovered devices:** see the admin cards above.

## Assist and notifications

- **Assist:** chat with the assistants from Home Assistant. Answers appear as they are generated, and the card action
  `assist` opens the chat.
- **Voice:** if the assistant has speech recognition, a microphone button takes a spoken question. It ends after a pause or
  with a tap, the answer is read out with the assistant's voice, and when Assist asks something back, the app listens again.
  Card actions with `start_listening` start right away.
- **Persistent notifications:** as a list in the sidebar and, while there are any, behind the bell on the dashboard.
  Dismiss them one by one or all at once.

Push notifications are part of the
[mobile app integration](#home-assistant-app-mobile-app-integration).

## Widgets, controls and Live Activities

- **Home Screen widgets:**
  - **Entities:** states; a tap switches devices and runs scripts and scenes.
  - **Scripts and scenes:** buttons to run them.
  - **Sensors:** readings in large type.
  - **Dashboards:** jump straight to a dashboard.
- **Lock Screen widgets:** “Gauge” (a ring between minimum and maximum) and “Details” (up to three states).
- **Controls (iOS 18):** for Control Center, the Lock Screen and the Action button: light, switch, fan, cover, script or
  scene, dashboard, entity, and opening the app.
- **Live Activities:** put any entity on the Lock Screen and in the Dynamic Island from its details, with its state,
  progress (percentage, position) and a countdown for timers and timestamp sensors, plus buttons to switch or run it and to
  refresh. They can also be started from Shortcuts. The optional [push server](../PushServer/README.md) keeps them up to
  date while the app is closed.

## Apple Watch

A separate app (watchOS 10+) that takes over the server and sign-in from the iPhone. After that it talks to Home Assistant
itself, even without the iPhone nearby.

- **Favourites:** selected and ordered on the iPhone (Settings → This device → Apple Watch).
- **Several homes:** the watch opens the home open on the iPhone; another one can be chosen on the watch itself.
- **Controls:** a tap switches devices and runs scripts and scenes, a swipe opens the details.
- **Details:** brightness, speed, position, volume and target temperature with the Digital Crown, heating modes, covers,
  locks and media controls.
- **Assist:** dictate or type a sentence and read the answer. Uses the preferred assistant.
- **Browsing:** scenes and scripts, areas, and search across all entities.
- **Complications:** the state of an entity (circular, corner, inline, rectangular; your watch favourites are offered in
  the watch face editor), the first three favourites in the Smart Stack, and an icon that opens the app. From watchOS 11,
  the circular and rectangular complications and the favourites can switch devices with a tap.
- **Controls (watchOS 26):** for Control Center, the Smart Stack and the Action button: switch a device (light, switch,
  fan, cover), or run a script or scene.

## Shortcuts, Siri and system integration

- **NFC tags:** scan and write Home Assistant's tags, create, rename and delete them, and report one as scanned to try out its
  automations. Tags work with the official apps and vice versa. With the Shortcuts action “Report tag as scanned” in an
  “NFC” automation, a tag works without opening the app.
- **Focus filter:** a start dashboard per Focus, also from another home, in iOS Settings → Focus.
- **CarPlay:** run scenes, scripts and buttons, and control garage doors, gates and locks, with live states. CarPlay asks before
  opening and unlocking. Settings → CarPlay chooses the entries. Needs
  [Apple's approval](../README.md#carplay) on a device.
- **Shortcuts actions:** switch a device, set brightness or temperature, control a cover or lock, run a script, scene or
  automation, get a state, ask Assist, render a template, perform any action with JSON data, fire an event, get a camera image, open a
  dashboard or entity, switch to another home (in the background, for example in an automation when you arrive), and start or end a Live Activity.
- **Siri:** phrases for running scripts and scenes, switching devices, opening dashboards, asking Assist and changing the home, in English, German and
  French.
- **Quick actions:** a long press on the app icon opens up to four dashboards or runs scripts and scenes, as chosen in the
  settings.
- **Spotlight:** entities and dashboards in system search. A result opens the details or the dashboard.

## Home Assistant App (mobile app integration)

Like the official app, Hausmeister registers as a device in Home Assistant (Settings → This device → Home Assistant App).

- **Sensors:** battery level and state, storage, connection type, SSID/BSSID, last update trigger and, if you choose,
  location (address), activity, steps, distance and floors. The `unique_id`s and states match the official app, so existing
  automations keep working.
- **Location:** a device tracker based on significant location changes and the zones from Home Assistant (entering and
  leaving), also in the background.
- **iBeacons:** a zone with the attribute `beacon` (`uuid`, optionally `major` and `minor`, set with `customize:`) is also
  detected through its beacon and fires `ios.zone_entered` and `ios.zone_exited`, like the official app.
- **Focus:** with Hausmeister's focus filter, the sensors `focus` and `focus_name` tell which Focus is on.
- **Notifications:** `notify.mobile_app_<device>` with title, subtitle, sound, badge, groups, `tag`, interruption level,
  images, videos and camera images, actions (including text input, event `mobile_app_notification_action`) and links
  (`url`, `entityId:`).
- **Several homes:** the device is registered in each home, and each one receives the sensors and location.
- **Commands:** `clear_notification`, `request_location_update`, `command_update_sensors` and `update_widgets`, plus the
  [kiosk commands](#kiosk-mode-and-app-lock).

Notifications arrive locally over the WebSocket connection, or through the [push server](../PushServer/README.md) when the
app is closed.

## Kiosk mode and app lock

- **Kiosk mode for wall tablets:** the screen stays on, full screen without a sidebar, with its own kiosk dashboard. After
  a while without touch, the app returns to it and can dim with a clock (optionally only at night). Touching the screen
  briefly shows a button at the top right to switch dashboards or end kiosk mode (with Face ID if you like).
- **Dimmed screen:** the dashboard with a clock, only dimmed, or black.
- **Wake on motion:** a presence entity (motion sensor, person, zone, …) or the front camera wakes the screen and keeps it
  awake while someone is there. The app still returns to the kiosk dashboard, which only depends on touches.
- **Remote control:** while kiosk mode is on screen, Home Assistant controls it with `notify.mobile_app_<device>`. The
  names match the official apps; the commands can be turned off in the kiosk settings.

  | `message` | `data` | Effect |
  |---|---|---|
  | `kiosk_set_brightness` | `level: 0…100` | Brightness of the screen |
  | `kiosk_show_screensaver`, `kiosk_hide_screensaver` | | Dim or wake the screen |
  | `kiosk_set_screensaver_mode` | `mode: clock`, `dim` or `blank` | What the dimmed screen shows |
  | `kiosk_set_screensaver_brightness` | `level: 0…100` | How bright the dimmed screen stays |
  | `command_webview` | `command: /lovelace/1` or `entityId:light.desk` | Open a dashboard, a view or an entity |
  | `kiosk_default` | | Back to the kiosk dashboard |
  | `kiosk_reload` | | Reload the dashboard |

  ```yaml
  action: notify.mobile_app_wall_tablet
  data:
    message: kiosk_set_brightness
    data:
      level: 30
  ```
- **App lock:** Face ID, Touch ID or the device passcode when opening the app, immediately or after a delay. The content is
  hidden in the app switcher.

## iPad and keyboard

The app has a sidebar, multi-column layouts and Dynamic Type on iPhone and iPad. On iPad, several windows can be open side
by side, and the menu bar offers these shortcuts:

| Shortcut | Action |
|---|---|
| ⌘N | New window |
| ⌘R | Reload dashboard |
| ⌘, | Settings |
| ⌘F | Search entities |
| ⌘1 – ⌘9 | Open dashboard |
| ⌥⌘1 – ⌥⌘9 | Open dashboard in its own window |
| ⌘[ / ⌘] | Previous / next view |
| ⇧⌘K | Kiosk mode |
| ⇧⌘A / ⇧⌘S / ⇧⌘X | Automations / scenes / scripts |
| ⇧⌘I | Assist |
| ⇧⌘B | Notifications |
| ⇧⌘E | Entities |
| ⇧⌘T | Shell |

## SSH shell

A terminal for your server, for example for the “Terminal & SSH” add-on.

- **Sign-in:** with a password or a key. Generate an Ed25519 key in the app and copy the public key, or import Ed25519,
  ECDSA and RSA keys in OpenSSH format, including those with a passphrase. RSA signs in with `rsa-sha2-512`, or
  `rsa-sha2-256` on older servers.
- **Security:** secrets are stored in the keychain. You confirm a host key on the first connection, and it is checked from
  then on.
- **Key bar:** adds Ctrl and Alt (for the next key), Esc, Tab, arrows, Home/End, Page Up/Down, Delete, F1–F12, common
  special characters and paste above the keyboard.
- **Display:** nine colour themes (Dark, Light, Solarized Dark and Light, Dracula, Nord, Gruvbox, One Dark, Retro) or
  automatic, and an adjustable font size.

## Appearance, languages and sync

- **Themes:** Home Assistant themes are applied, including themes per view.
- **Light and dark:** follows the system or is set in the app.
- **Accent colour:** from the theme, the iOS system colour or your own.
- **Liquid Glass:** in navigation and controls from iOS 26.
- **Languages:** English, German and French, following the system language. Texts from Home Assistant (states, repairs) come
  from the server in the same language.
- **iCloud sync (optional):** settings, sign-in and SSH keys can be turned on separately (Settings → iCloud). Tokens, keys
  and everything about your home are end-to-end encrypted in iCloud Keychain; only appearance and sorting are in regular
  iCloud storage. A new device offers your home when you connect it.
- **Version check:** the settings show whether your Home Assistant version is up to date.
- **About:** version, links to the source code and issues, and the privacy policy, readable offline.
