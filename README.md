<div align="center">

<img src="Hausmeister/Assets.xcassets/WelcomeIcon.imageset/WelcomeIcon-light.png" width="128" alt="Hausmeister app icon">

# Hausmeister

**Your Home Assistant dashboards as a real iOS app.**

![Platforms: iOS and iPadOS 17+, watchOS 10+](https://img.shields.io/badge/platforms-iOS%2017%2B%20%7C%20iPadOS%2017%2B%20%7C%20watchOS%2010%2B-blue)
![Swift 6](https://img.shields.io/badge/Swift-6-orange)
[![License: PolyForm Noncommercial 1.0.0](https://img.shields.io/badge/license-PolyForm%20Noncommercial%201.0.0-lightgrey)](LICENSE)

**[Join the beta on TestFlight](https://testflight.apple.com/join/UYSugZXW)**

</div>

Hausmeister is a native client for [Home Assistant](https://www.home-assistant.io) on iPhone, iPad and Apple Watch.
It loads your existing Lovelace dashboards live and renders them in SwiftUI. Layout, order and card sizes come from
your dashboard configuration; the controls are native iOS components, not a wrapped web page.

> [!NOTE]
> Hausmeister is an unofficial community project. It is not affiliated with Home Assistant, the Open Home Foundation
> or Nabu Casa.

<p align="center">
  <img src="docs/images/iphone-home-dark.png" width="24%" alt="Home dashboard on iPhone in dark mode">
  <img src="docs/images/iphone-rooms.png" width="24%" alt="Living room view with light and blind controls">
  <img src="docs/images/iphone-energy.png" width="24%" alt="Energy dashboard with distribution and sources">
  <img src="docs/images/iphone-custom-cards-dark.png" width="24%" alt="Mushroom and Bubble cards drawn natively">
</p>
<p align="center">
  <img src="docs/images/ipad-energy.png" width="70%" alt="Energy dashboard on iPad with graphs in two columns">
</p>
<p align="center"><sub>Screenshots from the built-in demo mode.</sub></p>

## Contents

- [Features](#features)
- [Requirements](#requirements)
- [Getting started](#getting-started)
- [Running on a real device](#running-on-a-real-device)
- [Push server](#push-server)
- [Tests](#tests)
- [Project structure](#project-structure)
- [Known limitations](#known-limitations)
- [Contributing](#contributing)
- [Privacy](#privacy)
- [License](#license)

## Features

- **Your dashboards, live.** All dashboards and views are loaded from Home Assistant. Edits in the dashboard editor
  appear immediately, and only the cards whose state changed are redrawn.
- **Layouts like the frontend's.** Sections, masonry, panel and sidebar views, with visibility conditions, badges,
  headers, backgrounds and themes.
- **Native cards.** The standard Home Assistant cards, all energy cards and all tile features, plus Mushroom, Bubble
  Card, Firemote and the Bambu Lab print status. Other custom cards run in an isolated web view.
- **Details and history.** Controls, history graphs, statistics and logbook for your entities, for any time range, with
  comparison and CSV export.
- **For administrators.** Edit entities, install updates, create backups, read the log and restart Home Assistant.
- **Automations, scenes and scripts.** Browse, run and inspect them, as readable steps or as YAML.
- **Assist and notifications.** Chat with or talk to your Home Assistant assistants, and persistent notifications in the app.
- **Apple Watch app.** Talks to your server on its own, with favourites, Digital Crown controls, complications and
  watchOS 26 controls.
- **Widgets, controls and Live Activities.** For the Home Screen, Lock Screen, Control Center, Action button and Dynamic
  Island.
- **Shortcuts, Siri and Spotlight.**
- **CarPlay, NFC tags and focus filters.** CarPlay needs [Apple's approval](#carplay) on a device.
- **Mobile app integration.** Registers as a device with sensors, location, iBeacon zones and `notify.mobile_app_*`
  notifications, like the official app.
- **Camera live streams (WebRTC, two-way audio), kiosk mode for wall tablets, app lock and an SSH shell.**
- **Optional iCloud sync** for settings, sign-in and SSH keys.
- **Several homes.** Sign in to more than one Home Assistant server and switch between them.
- **Demo mode.** A simulated home that runs entirely on the device, so you can try the app without a server.

The app is available in English, German and French. See [docs/FEATURES.md](docs/FEATURES.md) for the full list.

## Requirements

| | |
|---|---|
| iPhone and iPad | iOS / iPadOS 17 or later (Liquid Glass from 26) |
| Apple Watch | watchOS 10 or later |
| Server | Home Assistant; sign in with user name and password or a long-lived access token |
| Development | Xcode 27, Swift 6 |

## Getting started

The easiest way is to install the beta through [TestFlight](https://testflight.apple.com/join/UYSugZXW).

Or build the app yourself with Xcode:

```sh
git clone https://github.com/Lmntrixpy/Hausmeister.git
cd Hausmeister
open Hausmeister.xcodeproj
```

1. Select the **Hausmeister** scheme and an iPhone or iPad simulator, then run the app. Xcode downloads the Swift
   packages on the first build. The simulator doesn't need a development team.
2. Pick your server from the ones found on your network, or enter its external and/or local address, and sign in. You can
   also start the demo mode to look around first.

Credentials are stored in the device's keychain only, unless you turn on iCloud sync for the sign-in. Signing out
revokes the token on the server.

## Running on a real device

The team and bundle ID are deliberately not part of the project, so that they don't end up in the public repository.
Put your own values in a local file that git ignores:

```sh
cp Config/Signing.local.xcconfig.example Config/Signing.local.xcconfig
# Set DEVELOPMENT_TEAM and HAUSMEISTER_BUNDLE_ID in the new file
```

> [!IMPORTANT]
> Don't pick the team in Xcode's Signing tab: Xcode would write it into `project.xcproj`. If you plan to commit, enable
> the pre-commit hook that blocks this, once per clone: `git config core.hooksPath .githooks`

With automatic signing, Xcode creates the remaining identifiers and capabilities itself. These include:

| Identifier | Used by |
|---|---|
| `<bundle ID>` | iPhone and iPad app |
| `<bundle ID>.Widgets` | Widget extension |
| `<bundle ID>.watchkitapp` | Watch app |
| `<bundle ID>.watchkitapp.Widgets` | Watch complications |
| `group.<bundle ID>` | App Group shared by the app and its extensions |

### CarPlay

CarPlay works in the simulator. On a device it needs an entitlement that Apple approves per developer account (category
“driving task”, [request it here](https://developer.apple.com/contact/carplay/)). With the approval, add this line to
`Config/Signing.local.xcconfig`:

```
HAUSMEISTER_ENTITLEMENTS = Config/Hausmeister-CarPlay.entitlements
```

### Other capabilities

NFC tags need the NFC Tag Reading capability. Syncing the appearance settings also needs the iCloud capability
(key-value storage) for the app ID.

`Config/Info.plist` allows unencrypted connections, because servers on a local network are often reached over `http://`
and their address is only known at run time.

## Push server

Notifications and Live Activities work without any extra setup while the app is connected. To keep them working when
the app is closed, you can run the small push server in [`PushServer/`](PushServer/README.md). It needs your own APNs
key, and therefore an Apple Developer account.

## Tests

The networking, parsing, layout, sync and theme logic lives in the local package `Packages/HausmeisterKit` and can be
tested without a simulator:

```sh
cd Packages/HausmeisterKit
swift test
```

The push server has [its own tests](PushServer/README.md#tests). Optional tests against a real server or a real
dashboard export are described in [CONTRIBUTING.md](CONTRIBUTING.md#optional-tests).

## Project structure

```
Hausmeister/                 App: composition, navigation, settings, onboarding, Siri phrases
HausmeisterWidgets/          Widget extension: widgets, controls and Live Activities
HausmeisterWatch/            Apple Watch app
HausmeisterWatchWidgets/     Watch complications, Smart Stack widgets and controls
HausmeisterNotifications/    Notification service extension: actions and attachments
NotificationSupport/         Notification content, shared by the app and the notification extension
Shared/                      App Intents, app entities and the Live Activity model
Packages/HausmeisterKit/     Local Swift package with the actual logic
  HACore/                    Authentication, REST, WebSocket, entity store, themes, mobile app protocol
  HADashboard/               Dashboard models, parser, repository, sync, strategies, layout engine
  HARendering/               SwiftUI cards, card registry, layouts, custom card runtime, design system
  HATerminal/                SSH shell: connection, keys, host keys, themes, terminal view
  CBcryptPBKDF/              bcrypt_pbkdf from OpenBSD, for keys with a passphrase
PushServer/                  Optional push server (Python)
Config/                      Info.plists, entitlements and signing configuration
scripts/                     Development scripts
docs/                        Feature list and architecture
```

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) explains the design decisions, such as why the app has its own WebSocket
client, how the frontend's grid is reproduced and how custom cards are embedded.

## Known limitations

- Unknown card types and dashboard strategies from extensions (`custom:…`) appear as a notice. The rest of the
  dashboard still works.
- Custom cards in the web view can't show their own frontend dialogs, apart from the entity details.
- Assist only listens while its chat is open; there is no wake word.
- Automations, scenes and scripts can be viewed and run, but not edited. This is intentional.
- Backups can be created but not restored, downloaded or deleted in the app.
- While the app is closed, Live Activities only update through the push server. Without it, they keep their last state
  until the app runs again or you tap the refresh button.
- iOS ends SSH connections shortly after the app moves to the background. Keys in the old PEM format
  (`BEGIN RSA PRIVATE KEY`) have to be converted first with `ssh-keygen -p -f <file>`.

Ideas for future versions are collected in [TODO.md](TODO.md).

## Contributing

Bug reports and ideas are welcome as [issues](https://github.com/Lmntrixpy/Hausmeister/issues). If you want to work on
the code, please read [CONTRIBUTING.md](CONTRIBUTING.md) first.

## Privacy

The app collects no data about you. It talks to your own Home Assistant server and to the few services listed in the
[privacy policy](PRIVACY.md), which is also available in the app under Settings → About.

## License

Copyright © 2026–2027 [Lmntrixpy](https://github.com/Lmntrixpy)

Hausmeister is licensed under the [PolyForm Noncommercial License 1.0.0](LICENSE). In short:

- You may use, change and redistribute the app, including your own modified versions, for noncommercial purposes.
- Every copy you pass on must include the license (or a link to it) and the `Required Notice` line that names the original
  author.
- Commercial use is not permitted.

This summary is not a substitute for the [license text](LICENSE). Because commercial use is excluded, Hausmeister is
source-available rather than open source in the sense of the OSI definition.

Third-party code and libraries keep their own licenses, see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

“Home Assistant” is a trademark of the Open Home Foundation.
