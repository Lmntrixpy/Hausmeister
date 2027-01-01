# Roadmap

Ideas for future versions, roughly sorted by usefulness. Effort is an estimate: **small** (one view or one service),
**medium** (several views or a new protocol), **large** (a new subsystem).

Deliberately not planned: creating or editing automations, scenes and scripts. That stays in Home Assistant.

## Controls

- [ ] **Scripts with input fields** (medium): scripts with `fields` are currently blocked when a field is required.
      Build a form from the selectors (text, number, select, entity, area, time), for Shortcuts too.
- [ ] **Media browser and speaker groups** (medium): `media_player/browse_media`, `play_media`, `media_player.join` and
      `unjoin` in the details.
- [ ] **Calendar editing** (medium): create, change and delete events (`calendar/event/create`, `update`, `delete`),
      including recurring ones.
- [ ] **Full to-do editing** (small): due date, description and order, depending on the list's `supported_features`.
- [ ] **Favourites page** (small): a page of selected entities, independent of dashboards. The selection UI for the watch
      favourites can be reused.

## Assist

- [ ] **Voice input and output** (medium): audio through `assist_pipeline/run` starting at stage `stt`, with the answer
      as TTS.
- [ ] **Assist in Siri and Shortcuts** (small): an “Ask Assist” action that takes text and returns the answer.
- [ ] **Assist on Apple Watch** (medium): dictation, with the answer as text.

## Connection

- [x] **Multiple homes** (large): sign in to several servers and switch between them. Widgets, watch, push and iCloud sync
      currently know only one server of your own; switching to the demo server is a start.
- [ ] **Find servers on the network** (small): Bonjour (`_home-assistant._tcp`) during setup.
- [ ] **Client certificates and custom headers** (medium): for servers behind mTLS or an access proxy. Affects REST,
      WebSocket, images, web view, widgets and watch.

## Cameras and kiosk

- [ ] **WebRTC cameras** (large): low latency through `camera/webrtc/offer`, then two-way audio. Needs a WebRTC library.
- [ ] **Remote kiosk control** (small): notification commands for brightness, switching dashboards, reloading and the
      screen saver.
- [ ] **Wake the kiosk on motion** (medium): through a presence entity or the front camera.

## Data and administration

- [ ] **Export and compare history** (small): share as CSV, overlay two time ranges.
- [ ] **System page for administrators** (medium): logs, backups, restart and updates with progress.
- [ ] **Edit entities** (medium): name, icon, area, labels and visibility (`config/entity_registry/update`).
- [ ] **Filter by labels and categories** (small): in the entity list and for automations, scenes and scripts.
- [ ] **Split energy by source** (medium): make “Combine sources” optional for the usage graph and the Sankey diagram too;
      both always combine sources today.
- [ ] **Distribution diagram like the frontend's** (medium): currently simplified.

## System

- [ ] **NFC tags** (medium): read and write, `tag_scanned` event.
- [ ] **Presence through iBeacons** (medium): zones with a beacon, like in the official app.
- [ ] **Focus filters** (small): a start dashboard per Focus, and Focus as a sensor.
- [ ] **CarPlay** (large): scenes, garage doors and locks. Needs approval from Apple.
