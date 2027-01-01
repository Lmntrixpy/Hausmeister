# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Hausmeister is a native SwiftUI client for Home Assistant (iOS/iPadOS 17+, watchOS 10+; Xcode 27, Swift 6). It renders the user's existing Lovelace dashboards natively instead of wrapping the web frontend.

## Commands

```sh
# Package tests: no simulator needed, fast. Most logic is covered here.
cd Packages/HausmeisterKit
swift test
swift test --filter HACoreTests.EntityListQueryTests              # one suite
swift test --filter HATerminalTests.KnownHostsTests/remembersAndForgetsKeys   # one test

# Build the app (includes the extensions and the watch app), from the repo root
xcodebuild -project Hausmeister.xcodeproj -scheme Hausmeister -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/simulators -quiet build

# Build, then install and relaunch on every booted simulator
scripts/update-simulators.sh

# Push server (Python 3.12)
cd PushServer
python3 -m venv .venv && .venv/bin/pip install -r requirements-dev.txt
.venv/bin/python -m pytest
.venv/bin/python -m pytest tests/test_apns.py -k <name>

# Once per clone: hook that blocks signing values in the project file
git config core.hooksPath .githooks
```

There is no linter. Tests against real data only run with `HAUSMEISTER_FIXTURE` or `HATERMINAL_SSH_TEST` set (see `CONTRIBUTING.md`).

## Architecture

`docs/ARCHITECTURE.md` holds the decision records (ADR-1 to ADR-42) and subsystem notes. Read the relevant one before changing a subsystem, and update it when a decision changes.

**Layers** (`Packages/HausmeisterKit/Sources`):
`HACore` (auth, REST, WebSocket, entity store, widget catalogue, demo server) ← `HADashboard` (parser, strategies, layout engine, actions; no SwiftUI) ← `HARendering` (SwiftUI cards). `HATerminal` (SSH shell) only depends on `HACore`. Put logic in the lowest layer possible so `swift test` can reach it; the app and extension targets are composition and UI.

**From dashboard to screen:** `DashboardRepository` loads the Lovelace config and expands strategies (generated dashboards) into an ordinary config → `DashboardParser` turns it into models with stable IDs, keeping the raw JSON → the layout engine computes sizes and placement → `CardRegistry` maps `type` to a view. `DashboardContext` is the environment object through which cards read entities and run actions. `custom:` cards without a native version run in a web view with the server's real frontend.

**State:** every entity is its own `@Observable` object in `EntityStore`, so `state_changed` only redraws views that read that entity. Don't read many entities in a large view's `body`. States are never simulated locally or cached; Home Assistant is the only source, and offline shows “—”.

**Frontend parity:** layout rules, strategies, tile features, energy math and card sizes are ports of the Home Assistant frontend (TypeScript). When behaviour is unclear, the frontend's code is the reference, not intuition.

**App:** `AppModel` is the composition root. It knows all signed-in homes (`HAServerStore`) but owns a `Session` only for the open one. Anything stored outside the app (widgets, Shortcuts, links, notifications) names its home with `HAScopedID` or `?home=`; see ADR-42. Demo mode swaps the server for the in-process `DemoServer`, reached through the fake host `demo.hausmeister.invalid`, so the whole app runs unchanged on top of it. It is the easiest way to try UI changes without a server.

**Extensions have no WebSocket.** Widgets and the watch app read names, icons and state texts from a catalogue the app writes (`HAWidgetCatalog`) and fetch values over REST. App and widgets share the server and credentials through the App Group and keychain; the watch gets its copy through WatchConnectivity. `Shared/` is compiled into both the app and the widget extension.

**Push server:** `PushServer/hausmeister_push/content.py` and `Shared/LiveActivity/EntityActivityAttributes.swift` must send the same attributes; a Python test compares them.

## Conventions and pitfalls

- **UI texts:** the keys in `Hausmeister/Localizable.xcstrings` are the German texts, with `de`, `en` and `fr` values. This one catalogue also serves the package. SwiftUI literals resolve automatically, but plain `String`s need `String(localized:)`, otherwise they stay German in every language. Code comments and docs are in English.
- **Privacy policy:** `PRIVACY.md` and `Hausmeister/Features/Settings/PrivacyPolicyView.swift` describe the same policy. Change both.
- **Signing:** never put `DEVELOPMENT_TEAM` or `PRODUCT_BUNDLE_IDENTIFIER` in `project.xcproj`. They belong in the git-ignored `Config/Signing.local.xcconfig`.
- **Public repository:** use example values in tests and docs (`192.168.1.10`), never real addresses, entity names or dashboard exports.
- **Project file:** `project.xcproj` is Xcode 27's new JSON format. Use `xcrun xcodeproj` for structural changes; see the "Xcode project" section in `docs/ARCHITECTURE.md`. `MARKETING_VERSION` is set per target, so change all five together.
- **`JSONValue` is `ExpressibleByNilLiteral`:** `nil` in a `JSONValue` expression becomes `.null`, not "no value".
- **Concurrency:** several targets default to `MainActor` isolation. Pure static helpers in `View` types must be `nonisolated`, or tests fail at run time. Types with `@Parameter` conform via `: nonisolated AppIntent`.
- **Assist commands** use `runOnce`, not a subscription: subscriptions are replayed after a reconnect, which would run a command twice.
- **SSH dependencies** (Citadel, SwiftTerm) are pinned to exact versions on purpose; the reasons are in `docs/ARCHITECTURE.md`.
- **Licensing:** the project is PolyForm Noncommercial. Add ported or vendored code to `THIRD_PARTY_NOTICES.md` and check that its license allows it (GPL code can't be used).
