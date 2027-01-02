# Architecture

How Hausmeister is built, and why. The first part gives an overview; the architecture decision records (ADRs) explain
individual decisions in the order they were made. Later ADRs sometimes extend earlier ones; this is noted where it
matters.

- [Overview](#overview)
- [Decisions](#decisions)
  - [Foundations (ADR-1 to ADR-10)](#foundations)
  - [Cards, themes and layouts (ADR-11 to ADR-26)](#cards-themes-and-layouts)
  - [App, strategies and system integration (ADR-27 to ADR-38)](#app-strategies-and-system-integration)
  - [Live Activities, mobile app and Apple Watch (ADR-39 to ADR-42)](#live-activities-mobile-app-and-apple-watch)
- [Subsystems](#subsystems)
- [Xcode project](#xcode-project)
- [Tests](#tests)

## Overview

```
Hausmeister/                     App target (UI and composition only)
  App/                           HausmeisterApp, AppModel (DI / composition root), RootView, NetworkMonitor
  Persistence/                   Stores for the app's settings
  Features/                      Onboarding, Main, Dashboard, Entities, Settings, Terminal, …
Config/                          Info.plists (ATS exceptions for HTTP on the LAN), entitlements, signing
Packages/HausmeisterKit/         Local Swift 6 package, testable with `swift test`
  HACore/                        JSON, Authentication, Networking, API (REST), WebSocket, Models, Entities, Session, …
  HADashboard/                   Models, Parser, Repository, Synchronization, Strategies,
                                 LayoutEngine (CardSizing, GridAutoPlacement, SectionsViewMetrics, Masonry),
                                 Conditions (visibility), Actions (tap/hold/toggle resolution)
  HARendering/                   SwiftUI: Context, Registry, Layout (GridTrackLayout), Views, Cards,
                                 MoreInfo, DesignSystem, …
  HATerminal/                    SSH shell: profile, keys, known hosts, themes, SSHShellSession,
                                 TerminalController and key bar (iOS)
  CBcryptPBKDF/                  bcrypt_pbkdf (OpenBSD) for keys with a passphrase
```

HADashboard contains all layout and action logic without SwiftUI, so it can be tested on macOS with `swift test`.
HARendering only turns it into views. The [README](../README.md#project-structure) lists the other targets.

## Decisions

### Foundations

#### ADR-1: Own WebSocket client instead of HAKit

HAKit 0.4.19 works with callbacks and PromiseKit, has neither `Sendable` nor async/await, and pulls PromiseKit into the
package graph. Under Swift 6 (strict concurrency) it would need `@preconcurrency`/`@unchecked` wrappers. Our own
`HAWebSocketConnection` actor (~400 lines, `URLSessionWebSocketTask`) is fully tested and covers the auth handshake, ID
correlation, `coalesce_messages`, subscriptions with replay after a reconnect, backoff, heartbeat and timeouts.

#### ADR-2: Native OAuth login flow

Instead of a web interface, HA's login flow (`/auth/providers`, `/auth/login_flow`, PKCE S256) runs natively, followed by
`/auth/token` (code → access/refresh token). The `client_id` is on the server's own origin (`<origin>/hausmeister-ios/`).
According to `indieauth.verify_redirect_uri`, HA accepts this without fetching an external page, because the
`redirect_uri` has the same host. The web frontend does the same. MFA steps and other providers are rendered from the
generic `data_schema`. A long-lived access token is supported as an alternative.

Tokens are stored in the keychain (`AfterFirstUnlockThisDeviceOnly`). Refreshes are coalesced; `invalid_grant` deletes
the credentials and triggers a new sign-in. Network errors don't sign the user out.

#### ADR-3: Local and external address

`ServerURLResolver` checks `/api/` (200/401 = HA is reachable) with a short timeout, prefers the local address and caches
the choice. It checks again after connection errors, network changes and when the app becomes active.

Setup finds servers through Bonjour (`ServerDiscovery`, `_home-assistant._tcp`). Both addresses come from the TXT record of
Home Assistant's `zeroconf` integration, so the service itself is never resolved; a server announcing no address is left
out. Choosing one only fills in the fields: anyone on the network can announce a server, and the user should see the address
before entering a password.

#### ADR-4: Entity store with per-entity observation

Every entity is its own `@Observable` object. `state_changed` only invalidates views that read exactly this entity. A
snapshot (`get_states`) after a reconnect only assigns states that changed. States are never simulated locally.

#### ADR-5: Dashboard discovery like the frontend

Dashboards are the `get_panels` entries with `component_name == "lovelace"` and a `config.mode`, supplemented by
`lovelace/dashboards/list`. `url_path` is passed to `lovelace/config` unchanged. Fallbacks for `config_not_found` on the
default dashboard: first `url_path: null`, then the `original-states` strategy.

#### ADR-6: Lenient parser, stable IDs

The raw JSON is kept in every model (`raw`), unknown properties aren't lost, and invalid elements are skipped. Rules taken
from the frontend: `getViewType`, `ensureBadgeConfig`, `layout_options` → `grid_options` (×3). IDs: views by `path`
(otherwise index), sections by position, cards and badges by a content hash (FNV-1a) plus an occurrence counter.

#### ADR-7: Dashboard sync

`lovelace_updated` (filtered by `url_path`, 300 ms debounce) only reloads open dashboards. `panels_updated` updates the
list, a reconnect does both. Parsing happens off the main actor; if the configuration is identical, no observable state
changes, so nothing flickers. The last configuration is cached for the offline start.

#### ADR-8: The layout engine ports the frontend's CSS rules

- **Sections view:** the number of columns is `floor((width − gap) / (320 + gap))`, limited by `max_columns` and the sum
  of all `column_span`s. The gap is 32 pt, or 8 pt at widths ≤ 600 pt.
- **Grid section:** 12 × `column_span` columns, row height 56, gap 8. Card sizes are the card type's `getGridOptions`,
  overridden key by key by `grid_options` and clamped to min/max.
- **Placement:** reproduces CSS grid auto-placement (sparse or `dense`) and renders through a custom `Layout`
  (`GridTrackLayout`): fixed rows have a fixed height, `auto` rows measure their content.
- **Masonry:** distributes cards like `hui-masonry-view` (the first column with a size < 5, otherwise the smallest).

#### ADR-9: Card registry and context

`CardRegistry` maps a `type` to a view. Unknown types and custom cards get a native fallback card (custom cards: see
ADR-11 and ADR-16). Each card reads only its own entity through `EntityStore.entry(id)`.

`DashboardContext` performs actions: confirmation, toggle like `toggleEntity` (preferring `<domain>.toggle` if
`get_services` reports it), navigate, url, perform-action, more-info. A toggle is shown as “pending” until the
`state_changed` arrives, for 4 s at most. This is only visual feedback, not a simulated state.

#### ADR-10: Texts from the server

States are translated with `frontend/get_translations` (`entity_component`). Markdown templates are rendered live through
the `render_template` subscription, with the variables `config` and `user` as in the frontend. Visibility conditions
(state, numeric_state, screen, user, view_columns, time, and/or/not) are evaluated natively. Unknown conditions count as
met, as in the frontend.

### Cards, themes and layouts

#### ADR-11: Native Mushroom and Bubble Card

Both custom card families are so common that they are rendered natively instead of in the web view (ADR-16). Their rules
are testable in HADashboard:

- Grid sizes follow `getGridOptions` of the originals (`CustomCardSizing`).
- Media controls follow Mushroom's `computeMediaControls` (`MediaPlayerControls`).
- Bubble Card's slider mapping, i.e. entity value ↔ percentage ↔ service call (`BubbleSliderModel`).
- Pop-ups (`BubblePopups`).

The default actions match the originals too: for Mushroom Light/Fan/Cover/Climate, tap = toggle; for a Bubble `switch`,
toggle on the background and more-info on the icon. Bubble pop-ups aren't shown inline but open as a native sheet on
`navigate` to `#hash`. Mushroom templates (Template, Title, Chips) are rendered by HA through `render_template`.

#### ADR-12: Ordered WebSocket writes

HA requires strictly increasing message IDs per connection and otherwise rejects messages with `id_reuse`. Outgoing
messages therefore go through one write chain per connection, where each message waits for the previous one. A regression
test with a delayed mock socket covers this.

#### ADR-13: Appearance

All colours are semantic system colours, so light and dark mode work automatically. The settings also offer System, Light
or Dark (`AppearancePreference`, `@AppStorage`). The choice applies to the whole window, including sheets, through
`preferredColorScheme`.

#### ADR-14: Registries and card data

On resync, the client also loads `config/entity_registry/list_for_display`, `config/device_registry/list` and
`config/area_registry/list` into `HARegistry`. All three work without admin rights (checked against a real server). They
enable:

- **Name lists:** `name: [{type: text}, {type: device}]` (`EntityNaming`), in all cards.
- **Display precision:** `dp` from the registry is applied to numeric states, as in the frontend.
- **Device cards:** the Bambu card finds the printer's entities by device ID and `translation_key`.

Cards load further data themselves, and only while they are visible:

- **Sensor graph:** `history/history_during_period` (compressed format), reloaded every 5 minutes; the last point follows
  the live state.
- **Weather:** the `weather/subscribe_forecast` subscription.
- **Calendar:** REST `/api/calendars/<id>` (there is no WebSocket command for it), every 15 minutes.
- **Images:** `entity_picture` contains an access token in the URL (`/api/camera_proxy/…?token=`), so it is loaded without
  a header; cameras every 10 s, as in the frontend.

#### ADR-15: More native cards

Gauge (old and new severity levels, needle), Thermostat (draggable ring, ± buttons with a delay, mode menu),
Sensor/Entity, Weather, Clock, Calendar (agenda instead of a month grid), Picture and Picture Entity are native.

`custom:firemote-card` gets a native remote control: keys are sent through `androidtv.adb_command` with the integration's
key names (Firemote's “strong” mode, without device-specific input paths), power and play/pause through `media_player`.
`custom:ha-bambulab-print_status-card` is a native status card (progress, remaining time, layers, temperatures, light,
power), not a reproduction of the printer graphic.

#### ADR-16: Custom cards through the official frontend runtime

Custom cards without a native version (or all of them, with the “Original rendering” setting) each run in a `WKWebView`
that loads the server's real frontend (`/profile/general`: accessible to all users and doesn't render a dashboard). We
don't build our own `hass`:

- **Sign-in:** through the official apps' external auth protocol (`webkit.messageHandlers.getExternalAuth` →
  `window.externalAuthSetToken(true, {access_token, expires_in})`). The web view only receives access tokens, never the
  refresh token; `revokeExternalAuth` is rejected. Only the server's main frame gets answers.
- **Card:** a script (`CustomCardRuntimeScript`) hides `<home-assistant>`, loads `lovelace/resources` like
  `loadLovelaceResources`, creates the card with `loadCardHelpers().createCardElement` and passes on every new `hass`
  object. The card's service calls use the frontend's own connection.
- **Bridge to Swift:** size, `getGridOptions()` (feeds into the section layout engine), `hass-more-info` (native details),
  `hass-action` (performed natively, following `handle-action.ts`) and `navigate()` (`location-changed`, intercepted before
  the frontend router). Links to other pages are navigated natively or opened in the browser.
- **Resources:** each web view is a complete frontend with its own WebSocket connection. `CustomCardRuntimePool` limits
  their number (6); hidden cards give up their web view first. If the web process crashes, it is reloaded.
- **Limits:** dialogs that a card opens through `show-dialog` (except more-info) aren't shown, because the frontend's
  interface is hidden.

#### ADR-17: Themes

The client loads `frontend/get_themes` (again on `themes_updated`) and subscribes to the user's theme choice
(`frontend/subscribe_user_data`, key `theme`). `HAResolvedTheme.resolve` follows the rules in `themes-mixin.ts` and
`apply_themes_on_element.ts`:

- **Selection:** the chosen theme, otherwise `default_dark_theme` in dark mode, otherwise `default_theme`.
- **Mode:** themes with only one mode enforce it.
- **Variables:** mode variables override the base. The user's primary and accent colours only apply if the theme doesn't
  set them itself.
- **Per view:** a view's `theme:` only replaces the variables; the mode stays that of the main theme.

Light or dark is decided by the app's appearance setting (instead of “auto” in the frontend). `ThemePalette` translates the
variables (resolving `var()` and CSS colours) into native values: tint (`primary-color`), background, card colour and
radius, text colours, `--<name>-color` for `color:` options, `--state-<domain>-…-color` for states and
`success/warning/error/info-color` for gauges. Whatever a theme doesn't set stays native, so the default theme looks like a
regular iOS app. Custom cards in the web view get the theme from the frontend itself.

#### ADR-18: Extended layouts

- **Backgrounds:** the `background` of a view or dashboard (CSS string or object) and `--lovelace-background` are drawn
  natively (an image with size, alignment and opacity, or a colour).
- **Panel view:** uses the full screen height.
- **iframe:** as in the frontend, the parser expands the `iframe` strategy into a panel view with an `iframe` card (at
  dashboard and view level). Besides custom cards, the `iframe` card is the only web view: its content is an external web
  page, so there is nothing to render natively. Only http(s), `aspect_ratio` as in the frontend, new windows open in the
  browser.
- **Other strategies:** originally only shown as a notice; most are native since ADR-30 and ADR-32.

#### ADR-19: Start dashboard and offline start

- **Order at launch:** the choice in the app (per server, in the settings or with a long press in the sidebar), otherwise
  the default panel from Home Assistant (`frontend/get_user_data`, then `frontend/get_system_data`, each with key `core`,
  field `default_panel`, like `getDefaultPanelUrlPath`), otherwise `lovelace`, otherwise the first dashboard. Deleted panels
  and those the app can't show natively are skipped.
- **Stored list:** the dashboard list (panels, dashboard list and default panel) is stored alongside the configurations.
  Without a connection, the app starts immediately with the sidebar and start dashboard from the cache and marks it as
  “Offline copy”. A dashboard is only deselected once the server has confirmed the list.
- **No states in the cache:** entity states are deliberately not stored; Home Assistant remains the only source. Cards
  therefore show “—” offline.

#### ADR-20: Large dashboards

Section grids are split into bands, i.e. rows that no section spans (`GridAutoPlacement.bands`). Each band is its own grid
in a `LazyVStack`; the arrangement stays identical to the CSS grid. Masonry columns are lazy too. Only what is visible gets
built, and entity updates still only affect the card concerned (ADR-4).

#### ADR-21: Liquid Glass, accent colour, version check

- **Liquid Glass (iOS 26+):** glass is only used for navigation and controls, as the Human Interface Guidelines require:
  view switcher, connection and error capsules, “Offline copy”. Cards are content and have no glass, so there is no glass
  on glass. Navigation bars, sidebar and sheets get the system glass automatically. `Glass.swift` wraps
  `glassEffect`/`GlassEffectContainer` with a fallback to materials for iOS 17–25. The only prominent element is the view
  switcher: the selected view is tinted in the accent colour, with black or white text chosen automatically.
- **Accent colour:** three sources. “Home Assistant” is the default: the theme's `--primary-color`, or HA's own `#009ac7`
  without a theme; view themes colour their view. “System” is iOS blue. “Custom” offers the system colours, which adapt to
  dark mode and increased contrast, plus a colour picker. The colour works as the app tint and through `\.accentOverride` in
  the dashboards. State colours of devices are unaffected.
- **Version check, sources:** first `update.home_assistant_core_update`, if available (Supervisor installations). Otherwise
  the manifest that HA's `version` integration uses as well: `version.home-assistant.io/stable.json`,
  `homeassistant.default`, fetched anonymously.
- **Version check, comparison:** follows PEP 440 for HA versions, i.e. dev < beta < release.

#### ADR-22: Remaining standard cards

- **Sizes:** the default sizes in the grid come from `getGridOptions()` of the respective frontend card (`CardSizing`). The
  Conditional card takes the size of its inner card.
- **Conditional and Entity Filter:** `CardVisibility` evaluates `conditions` and `state_filter`, so that hidden cards
  disappear from the grid as in the frontend instead of leaving an empty cell. The Entity Filter's inner card is created at
  run time through `DashboardParser.card(from:parent:)` with stable IDs.
- **Data only when needed:** statistics (`recorder/statistics_during_period`, `recorder/statistic_during_period`), logbook
  (`logbook/get_events`) and to-do items (`todo/item/list`) are loaded in a `.task` of the visible card. None of these
  commands need admin rights. Logbook and to-do reload when the state of their entities changes.
- **Charts:** Swift Charts instead of ECharts. History Graph: lines per unit, a timeline for non-numeric entities.
  Statistics Graph: mean with a min/max band, `change` as bars.
- **Area card:** members by entity or device area from the registry, without configuration and diagnostic entities (`ec`)
  and hidden ones (`hb`).
- **Gauge:** `DialGeometry` fits the arc into the cell so that stroke, needle and label never extend past the edge.

#### ADR-23: Energy cards, energy panel and timer list

- **Basis:** frontend release 20261125.7 (matching Core 2026.12), not `main`, which already uses a new `sources` format for
  the preferences. `EnergyPreferences` reads the release format (`energy_sources`, `device_consumption*`) and flattens the
  old grid format (`flow_from`/`flow_to`).
- **Calculations in HACore:** `EnergySums`, `EnergyFlows`, `EnergyConsumption` and `EnergyGauges` are ported 1:1 from
  `src/data/energy.ts` (`getSummedData`, `computeConsumptionData`, priorities when deriving the battery and solar flows).
  They are tested without a server.
- **Collection:** as with `getEnergyDataCollection`, all cards with the same `collection_key` share one `EnergyCollection`
  in the `DashboardContext`: one period, one request. Statistics come from `recorder/statistics_during_period` (energy as
  `change` in kWh, power as `mean` in kW), including the comparison, CO₂ from `energy/fossil_energy_consumption` and the
  forecast from `energy/solar_forecast`. The default period is today, or yesterday during the first hour of the day; it
  updates every hour at minute 20.
- **Energy panel:** `get_panels` provides the `energy` panel. `EnergyStrategy` generates its views with the card catalogue
  from `energy-cards.ts`. The date selection is at the top instead of in a footer, and the gauges are in the grid instead of
  in a sidebar.
- **Sankey:** a custom column layout (`SankeyGraph.layout`) with Canvas, vertical below a width of 500. Threshold and
  `max_devices` as in the frontend, `included_in_stat` as children, “Untracked” as the remainder.
- **One or several sources:** `EnergyUsageSeries` (usage graph), `EnergyFlowGraph` (Sankey) and `EnergyDistribution` are
  built in HACore. The usage graph splits hour by hour; where several grid connections charge a battery at once, nobody knows
  whose energy reached the home, so that hour is shown as a total. The Sankey splits each flow by the sources' shares. A
  card's `combine_sources` wins over the switch in the date selection. Without either, the Sankey cards combine and the
  graphs don't; once a switch is on the dashboard, its position (off) applies to all.
- **Distribution diagram:** `EnergyDistributionLayout` places circles and lines for a width (tested), one `Canvas` draws the
  lines and the moving dots. Dots rest with “Reduce Motion”. The battery level only shows while the period includes now.
- **Timer list:** `timer_list/item/subscribe` first delivers all timers, then changes. The countdown is calculated locally
  from `finishes_at` with `TimelineView`; actions use the `timer_list` services. Not checked live, for lack of a test
  device.

#### ADR-24: Details with history

- **Like the frontend (`ha-more-info-history`):** entities with a `state_class` use long-term statistics (24 h in 5-minute
  steps, 7 days hourly, 30 days daily; mean with a min/max band), others the state history
  (`history/history_during_period`). One hour always uses the history, because it is finer. Non-numeric entities appear as a
  timeline. Scenes, scripts, buttons and the like have no history.
- **Beyond HA:** selecting a period, paging, and showing values on touch (`chartXSelection`). The frontend's details only
  show 24 hours. ADR-37 adds free date selection.
- **Comparison and export:** `HistoryComparison` is kept relative to the window, so paging moves both. The other span is loaded
  with the same resolution and moved onto the time axis. Whole days stay whole days when the clocks change. The CSV has the
  columns of the frontend's export (`entity_id,state,last_changed`), plus minimum and maximum for statistics; it is only
  written when shared, and the next export replaces it.
- **Graph cards:** `history-graph` and `statistics-graph` open `GraphDetailSheet` with all of the card's entities, the
  matching time span (`hours_to_show` / `days_to_show`) and links to the details. A history graph with a single entity opens
  that entity's details directly.

#### ADR-25: Home summary card

- **Logic in HACore (`HomeSummary`):** ported from `hui-home-summary-card.ts` and the filters of the area panels (`light`,
  `security`, `maintenance`) including `generateEntityFilter`: domain, device class, entity category (`ec` from
  `list_for_display`), hidden entities (`hb`). Light groups aren't counted twice, batteries count at ≤ 20 % without a
  charging sensor, and climate comes from the areas' `temperature_entity_id`.
- **Texts:** the frontend translations `ui.card.home-summary.*` are built in, because they aren't part of the backend
  translations the app loads.
- **Energy:** its own collection `energy_home_dashboard`, fixed to today, as in the frontend.

#### ADR-26: Admin cards

- **Data:** repairs through `repairs/list_issues`, reloaded (500 ms debounce) on `repairs_issue_registry_updated`, without
  ignored ones. Discovered devices through `config_entries/flow/subscribe` (admins only, otherwise `unauthorized`), filtered
  by `DISCOVERY_SOURCES`. Titles come from the backend translations of the categories `issues` and `title`.
- **Visibility:** as in the frontend, for administrators only, and with `hide_empty` only while there are entries. A shared
  `AdminStatus` in the `DashboardContext` holds the subscriptions, so that `CardVisibility` can remove hidden cards from the
  grid.
- **Settings:** administrators see an “Administration” section with the same lists, regardless of whether a dashboard uses
  the cards (like the counters on “Settings” in HA's sidebar).
- **Tapping:** without its own `tap_action`, the card opens a native list. Fixing repairs and setting up devices are data
  flow assistants in the frontend; the list links to them.

### App, strategies and system integration

#### ADR-27: App icon

- **Format:** `Hausmeister/AppIcon.icon` from Icon Composer (iOS 26+): two SVG layers (house, tiles) on a gradient. From
  this, the system renders Liquid Glass and the Dark, Clear and Tinted variants.
- **Design:** an original design instead of the Home Assistant logo (a trademark of the Open Home Foundation): a house with
  a grid of dashboard tiles, one of them “switched on”. No text, centred, following the Human Interface Guidelines for app
  icons.
- **Checking:** `ictool Hausmeister/AppIcon.icon --export-image …` (included with Icon Composer) renders all variants
  without Xcode.

#### ADR-28: Running automations, scenes and scripts

- **Run only:** the app creates and edits nothing; configuration stays in Home Assistant.
- **Services as in the frontend:** `automation.trigger` with `skip_condition: true` (“Run actions”), `scene.turn_on`,
  `script.turn_on`, and `script.turn_off` to cancel. Whether a script may run follows `canRun` (mode, `current`, `max`).
- **Required fields:** the frontend only runs scripts with `required` fields in `get_services` after they are filled in. The
  app shows the same form (ADR-43); run buttons outside the details open it. Widgets, controls and the watch can't ask and
  still call the script without input.

#### ADR-29: Languages and welcome screen

- **Languages:** German, English and French, following the system language (`CFBundleLocalizations`). Other languages fall
  back to English (`DEVELOPMENT_LANGUAGE = en`).
- **One string catalog:** `Hausmeister/Localizable.xcstrings` in the app target; the keys are the German texts. SwiftUI
  literals in the package's views resolve from `Bundle.main`; `String` texts in the package use `String(localized:)`, which
  reads `Bundle.main` as well. This way there is only one translation file.
- **Quantities:** singular and plural are written as whole sentences in the code (“1 Problem” / “%lld Probleme”), because
  French needs a different word order than German.
- **Texts from Home Assistant:** states, repairs and integration names come from the server in the app's language
  (`frontend/get_translations` with `Bundle.main.preferredLocalizations`).
- **Stored values are language-independent:** accent colours are stored by a fixed ID (`system:purple`); old German names can
  still be read.
- **Welcome screen:** appears once before the first setup (`Hausmeister.welcomeSeen`), with the app icon and three points in
  the style of Apple's onboarding screens.

#### ADR-30: Generated dashboards (strategies)

- **Model:** `expandLovelaceConfigStrategies` in the frontend. Dashboard, view and section strategies are resolved one after
  the other and merged as `{...base, ...generated}`. The result is a normal Lovelace configuration that goes through the
  same parser and cards as a stored dashboard.
- **Ported:** `original-states` (`generate-lovelace-config.ts`), `map`, `areas` with `areas-overview` and `area`, plus
  `generateEntityFilter` and the `supportsXCardFeature` checks as `CardFeatureSupport`. The iframe and energy strategies
  stay in the parser and repository respectively.
- **When it is regenerated:** `StrategyExpansionKey` consists of the stored configuration, the registries (entities,
  devices, areas, floors), the set of entity IDs and the language. State changes alone don't regenerate anything, as in the
  frontend; live values come from the cards. The old result stays visible until the new one is ready.
- **New data:** the floor registry (`config/floor_registry/list`), entity labels and the `title` translations for domain
  names (“Light”, “Sensor”), which the frontend sorts by.
- **New cards for this:** `empty-state`, `starting`, `recovery-mode`, `error`, `entity-button` (an alias of `button`), and
  headers and footers of the Entities card (`buttons`, `graph`, `picture`).

#### ADR-31: Tile features

- **Scope:** all 57 feature types of the frontend (`create-card-feature-element.ts`) for the Tile, Area, Thermostat and
  Humidifier cards. `CardFeatureSupport` decides which features an entity gets, by the same rules as the
  `supportsXCardFeature` functions.
- **Few building blocks:** button group, mode selection (buttons or menu), slider, stepper with delayed sending, and data
  features (trend, bars, forecast). The twelve mode features are just table entries (`ModeFeatureSpec`: list of options,
  current value, service).
- **Arrangement:** `FeatureLayout` ports `computeCardFeatureLayout`: `inline` puts the first feature next to the content and
  the rest in up to two columns below. The card's height in the grid follows from this, as in the frontend.
- **Favourites:** positions, light colours and timer presets are in the options of the extended registry entry
  (`config/entity_registry/get`, no admin rights needed). It is loaded once per entity.
- **Area controls:** read only the area's entities, so that an area card isn't redrawn on every state change in the house.
  They switch like `toggleGroupEntities`: if one is on, all are turned off; moving covers are stopped.
- **Alarm code:** only requested if the panel requires one, and never stored.

#### ADR-32: Built-in panels and the home strategy

- **Panels as dashboards:** `home`, `light`, `climate`, `security` and `maintenance` from `get_panels` appear as
  `DashboardSummary.Mode.panel`. The repository builds their configuration like the frontend's `ha-panel-*` components:
  lights, climate and maintenance are one view strategy each; security and home read their settings (alerts, favourites,
  shortcuts) from `frontend/get_system_data` (`security`, `home`).
- **Ported:** `home` with `home-overview`, `home-area`, `home-media-players` and `home-other-devices`; the view strategies
  `light`, `climate`, `security` and `maintenance`; the section strategies `common-controls` (suggestions through
  `usage_prediction/common_control`), `device` and `entities`.
- **Navigation:** as in the frontend, paths without a leading slash (`areas-living_room`) are relative to the current
  dashboard; query parameters (`?historyBack=1`) are ignored. Subviews get a back button (`back_path`, otherwise the view
  they were opened from).
- **Deliberately left out:** buttons that open frontend dialogs (add device, assign area). The app doesn't set up devices;
  links to HA's settings are kept.
- **Pitfall:** `JSONValue` is `ExpressibleByNilLiteral`. A `nil` in an expression of type `JSONValue` becomes `.null`, not
  “no value”. Generated lists therefore filter out `.null`.

#### ADR-33: Rows, badges and picture elements

- **Rows of the Entities card:** like `create-row-element.ts`. Besides switch, button and lock, there are now thermostat
  (mode, target, current), number (slider with `mode: slider`, or with `auto` and at most 256 steps, otherwise an input
  field), select, text, date/time (native picker), timer (countdown), valve and cover, media player, weather, event and
  timestamp sensors. Special rows: `attribute`, `text`, `buttons`, `button`/`call-service`, `conditional`. `type: x-entity`
  forces the behaviour of domain `x`. `cast` stays empty, as in the frontend without a Cast-capable browser.
- **Badges:** `entity` and the old `state-label`, `alert` (colour and pulsing in the alert state), `shortcut`,
  `entity-filter` (one badge per matching entity, otherwise nothing), and `power-total`, `gas-total` and `water-total` from
  the rates of the energy sources. All share one capsule (`BadgeCapsule`).
- **Picture elements:** `conditional` shows its elements depending on the conditions.
- **Swift 6:** static helper functions in `View` types are isolated to the main actor. Pure calculations are therefore
  `nonisolated`; otherwise the run-time check fails in tests.

#### ADR-34: Widgets, controls and Shortcuts

- **Model:** the official HA app (`Sources/Extensions/Widgets`, `Sources/Extensions/AppIntents`). Adopted: entity, script,
  sensor, page, gauge and details widgets; controls for light, switch, fan, cover, script/scene, page, entity and app;
  Shortcuts for switching, brightness, temperature, cover, lock, running, state, template, action, event, camera image and
  opening a page. Not adopted: Assist (voice pipeline) and the area, energy, calendar and to-do widgets. Live Activities and
  location and sensor updates were left out at first and followed with ADR-39 and ADR-40.
- **One goal, two processes:** the widget target `HausmeisterWidgets` is its own process. App and extension share the App
  Group `group.<bundle ID>`: the server in its UserDefaults (`HAServerStore`), the credentials with the App Group as the
  keychain access group (`KeychainStore`). Older entries (standard UserDefaults, default keychain group) are moved on first
  read, so nobody has to sign in again. Without the entitlement (`swift test`, unsigned builds), everything falls back to
  the process itself.
- **Catalogue instead of a live store:** the extension has no WebSocket connection. After every resync and every change to
  the registries, translations or dashboards, the app writes a catalogue to the App Group (`HAWidgetCatalog`): names, icons,
  areas, precision, dashboards and state texts, but no states. Selection lists in Shortcuts and widget settings are
  therefore available immediately and offline. Widgets always fetch values over REST, only for their own entities
  (`/api/states/<id>`). Offline they show “—”, never an old value.
- **Updates:** a timeline every 15 minutes, after each action (600 ms delay, like the official app's `ControlRefreshDelay`),
  and when the app moves to the background or rewrites the catalogue.
- **Where the code lives:** intents and app entities are in `Shared/`, a synchronised folder that belongs to app and
  extension. Shortcuts run in the app, widget buttons and controls in the extension, and “open” intents (`openAppWhenRun`)
  in the app through `DeepLinkRouter`. Widget taps use `hausmeister://` links (`HADeepLink`). The Siri phrases are in
  `AppShortcuts.xcstrings`.
- **One type per selection:** light, switch, cover and so on are separate app entities. This way each selection only shows
  what fits, as in the official app.
- **Swift 6 with MainActor as the default:** types with `@Parameter` conform through `: nonisolated AppIntent` (not
  `nonisolated struct`, which the property wrapper doesn't allow). All other intent, entity and provider types are
  `nonisolated struct`.
- **Service calls** are built by `IntentActions` (HADashboard, tested). `ToggleResolver` remains the source for toggling.

#### ADR-35: Kiosk mode, app lock, quick actions, Spotlight

- **Device instead of server:** kiosk and app lock apply per device (standard UserDefaults), quick actions per server. The
  rules (idle time, night 22:00–06:00, lock delay, choice of quick actions, Spotlight entries) are testable in
  `HACore/AppSupport`.
- **Kiosk, touches:** a `UIGestureRecognizer` on the window notices touches but never recognises a gesture itself
  (`cancelsTouchesInView = false`, `.failed` immediately). This way scrolling and sheets count too, without interfering with
  gestures. A timer checks every 5 s. Returning to the start increments `homeToken`; the dashboard view depends on this ID
  and is rebuilt (first view, pop-ups closed).
- **Kiosk, dimming:** a black overlay with a clock instead of `UIScreen.brightness`, so that a crash doesn't leave the wrong
  brightness behind; the touch that wakes the screen triggers nothing.
  The only exception is the command `kiosk_set_brightness`, where the user asks for exactly that.
- **Kiosk, motion:** the presence entity (`KioskPresenceObserver`, stored as `HAScopedID`) and the front camera
  (`KioskMotionCamera`) only affect dimming. Returning to the start dashboard depends on touches alone; otherwise it would
  never happen in a busy room. `MotionDetector` (HACore) compares a 32×24 grid of brightness values and subtracts the median
  change, so that a lamp or the automatic exposure doesn't count as motion. The camera only runs when the screen can dim.
- **Kiosk, commands:** `HAKioskCommand` uses the names of the official apps (`kiosk_…` from iOS, `command_webview` from
  Android), so automations work with both. They only apply while kiosk mode is active and in the foreground. Everything with
  the prefix `kiosk_` counts as a command, also in the push server, so an unknown or incomplete one never appears as a
  notification. `kiosk_set_volume` and `kiosk_show_camera` are among the unknown ones.
- **Kiosk, full screen:** through `.detailOnly`, a hidden navigation bar, `statusBarHidden` and
  `persistentSystemOverlays(.hidden)`; the view switcher is part of the content and stays. When kiosk mode is turned on, the
  app jumps straight to the start dashboard; otherwise you would be stuck in the settings without navigation.
- **Authentication:** `deviceOwnerAuthentication` (biometrics with the passcode as a fallback). Without a passcode there is
  nothing to check; unlocking then always succeeds, otherwise you would lock yourself out. Turning on the app lock requires a
  successful check. Widgets, controls and Shortcuts are deliberately not locked, as in the official app.
- **Quick actions:** `UIApplicationShortcutItem` through a scene delegate (SwiftUI has no API for this). Running something
  only works internally through `DeepLinkRouter.pendingRun`, never through the URL scheme, so that no web page or other app
  can start scripts with a link. The default is the first four dashboards.
- **Spotlight:** `CSSearchableItem` (works from iOS 17, unlike `IndexedEntity`) with the `hausmeister://` link as its ID,
  reindexed when the catalogue changes. Results open details instead of running something; a search result shouldn't switch
  anything. Can be turned off; signing out clears the index.

#### ADR-36: Camera live streams and sidebar

- **Stream selection like `ha-camera-stream`:** `camera/capabilities` provides the stream types. WebRTC is preferred
  whenever it plays. If the camera also offers `hls`, `camera/stream` gets the playlist (token in the URL) for `AVPlayer`,
  which shows the picture until WebRTC plays and takes over if it fails. Otherwise the app uses the MJPEG proxy
  `/api/camera_proxy_stream/<id>?token=<access_token>`, which every camera supports.
- **WebRTC library:** iOS has no API for it, so the app includes Google's library as a binary framework
  (`stasel/WebRTC`, pinned exactly; only `HARendering` links it, so extensions and the watch stay small). A web view would
  also have WebRTC, but every live card would then be a web page.
- **WebRTC, signalling:** `HAWebRTC` (HACore) wraps `camera/webrtc/get_client_config`, `offer` and `candidate`. The offer
  uses `runOnce`: it belongs to one peer connection and must not be replayed after a reconnect. Ending the stream
  unsubscribes, which closes the session in Home Assistant. `WebRTCPlayer` handles all events of a connection in one loop;
  timeouts and retries follow `ha-web-rtc-player`. Its tests run against a second peer in the same process.
- **WebRTC, sound:** streams start muted. The library's audio device always opens the microphone too, so iOS would ask for
  it just to watch. `WebRTCPlaybackDevice` therefore only plays, and only once a player is unmuted.
- **WebRTC, two-way audio:** switching the microphone on or off starts a new connection, as in the frontend, because not
  every backend can renegotiate. This also really releases the microphone. The button only appears if
  the capabilities say `two_way_audio`. If the camera's answer still refuses sound (`HAWebRTCAnswer`), the picture continues
  without the microphone. Closing the camera or leaving
  the app always switches the microphone off.
- **MJPEG:** Home Assistant announces a different boundary in the header than it writes, and proxied cameras have their own
  formats. The parser therefore looks for JPEG start markers, uses `Content-Length` from the part header if present, and
  otherwise the end marker. Only the newest image in each data packet counts; decoding happens off the main actor
  (`byPreparingForDisplay`).
- **Lifetime:** streams only run while the view is visible and the app is active. After an interruption, the app tries again
  with the current token (it changes every 5 minutes); after three failures, the view goes back to still images every 10 s.
- **Where it is live:** always in the camera details (with full screen), in picture cards only with `camera_view: live`; the
  default `auto` keeps still images, as in the frontend.
- **Sidebar:** reimplements `computePanels`/`panelSorter` from `ha-sidebar.ts`. The defaults are `panelOrder` and
  `hiddenPanels` from `frontend/get_user_data` (key `sidebar`), plus the panels' `show_in_sidebar` and `default_visible`. The
  default panel stays visible. A customisation in the app replaces both and is stored locally per server, not written back to
  Home Assistant: the app shouldn't change the web sidebar. Dashboards added later follow Home Assistant's rules. Built-in
  panels (Overview, Lights, …) now respect `show_in_sidebar` as well.

#### ADR-37: Date selection for history, viewing automations and scenes

- **`HistoryWindow`:** instead of fixed ranges with an end time, there is a time window with a start and an end, which is
  either a preset (1 h … 30 days) or comes from the date dialog. For a freely chosen period, the app picks the statistics
  resolution by length (state history under 3 h, then 5 minutes, hour, day, and month from a good year), so that long periods
  load quickly too. “Earlier”/“Later” move by the window's own length, never past now.
- **Where:** details (with a new logbook section for the same period), graph details, logbook card (the calendar button opens
  a logbook with date selection) and the energy period (whole days only, since energy statistics are hourly).
- **Automations and scripts:** `automation/config` and `script/config`, scenes through
  `GET /api/config/scene/config/<id>`. All three require admin rights in Home Assistant; the app only requests them for
  admins. Other users see what is in the state: mode, last run, and for scenes the members from the `entity_id` attribute.
  Editing is deliberately not offered.
- **Readable steps:** `HAConfigDescriber` (HACore, testable) phrases the common trigger, condition and action types as
  sentences with names instead of IDs, and nested blocks (`choose`, `if`, `repeat`, `parallel`, `and`/`or`/`not`) as indented
  groups. Unknown types show their name; the YAML view (`HAYAML`) always shows the full configuration. The frontend's wording
  is more refined (`describeTrigger`, `describeAction`); reproducing it would mean copying its translation logic.
- **Names as in the frontend:** the editor often stores entities in device steps and targets as a registry ID; for admins,
  the app resolves them through `config/entity_registry/list`. States appear translated as in HA (“Home” instead of `home`),
  device steps in words with their threshold, deleted devices as “Unknown device”. Checked against 26 real automations and
  scripts.
- **YAML:** selectable, with a copy button (clipboard, haptics) and sharing.

#### ADR-38: iPad menu bar, multiple windows, YAML syntax colours

- **Menus:** `HausmeisterCommands` (SwiftUI `Commands`) fills the standard menus and adds “Run”. The commands act on the
  active window: `MainView` and `DashboardScreen` publish their actions through `focusedSceneValue`; the commands are
  disabled while signed out.
- **Shortcuts:** ⌘1–⌘9 select the first nine dashboards of the sidebar (in its order), ⌥⌘1–⌥⌘9 open them in their own window.
  Each shortcut only appears in one menu.
- **Windows:** `UIApplicationSupportsMultipleScenes`; a second `WindowGroup(for: DashboardWindow.self)` starts with the
  requested dashboard. All windows share the session, connection and entities.
- **YAML colours:** `HAYAMLHighlighter` (HACore, tested) tokenises exactly the YAML that `HAYAML` writes (keys, strings,
  numbers, keywords, Jinja templates, block strings). The colours are those of Xcode's default light and dark themes. The
  emitter now indents block strings correctly under their key.

### Live Activities, mobile app and Apple Watch

#### ADR-39: Live Activities with a separate push server

The app updates Live Activities from the WebSocket while it is running. For the time after that there is `PushServer/`, a
small standalone service (Python, aiohttp, HTTP/2 to APNs), instead of a Home Assistant integration: it needs no restart of
Home Assistant and can be tested and run independently.

The app registers the APNs token of each activity. Authentication uses the app's Home Assistant access token, which the
server verifies with Home Assistant, so there is no second secret. The activity's content is the raw state (state, a few
attributes, last change) and is only turned into text in the widget extension, with the app's translations and icons. This
way app and server send the same JSON, and the server doesn't need to know translations or icon mappings. A test in the
server checks that both attribute lists match.

#### ADR-40: Mobile app integration like the official app

Hausmeister registers through `/api/mobile_app/registrations` and then talks to the device's webhook (without an access
token, with the Nabu Casa cloudhook as a fallback). The protocol, the sensor format and the reading of notifications
(`HAMobileApp`, `HANotification`) are in HACore and tested with `swift test`; the app only supplies device data
(`DeviceSensors`, `LocationTracker`) and presentation. Sensor `unique_id`s and states follow the official app, so that
existing automations keep working. Encryption of the webhook data (`supports_encryption`) isn't used: the connection to your
own server is TLS or LAN anyway.

Notifications arrive in two ways: “local push” over the WebSocket (with confirmation of receipt, otherwise Home Assistant
falls back to push) and `push_url` at your own push server, because the official app's relay is tied to its APNs
certificates. On iOS, actions need registered categories; the notification service extension creates one per set of actions
before the notification appears.

#### ADR-41: Apple Watch app

- **Independent after setup:** the watch app (`HausmeisterWatch`, watchOS 10+, its own target in the iPhone app bundle under
  `Watch/`) talks to Home Assistant itself over REST (`HAExtensionSession`, like the widgets). watchOS doesn't allow
  WebSockets outside of audio apps. States are fetched every 10 s (details: 5 s) for the visible entities while the app is
  active; offline it shows “—”.
- **Setup from the iPhone (`WatchSync` ↔ `WatchModel`, WatchConnectivity):** the application context (`HAWatchContext`,
  HACore, tested) contains all homes with server, credentials and favourites (ADR-42). As with the official app, the watch gets a copy of the
  refresh token; Home Assistant refresh tokens don't rotate, and both devices refresh independently. The access token is left
  out, otherwise the context would change every 30 minutes. The watch keeps its own tokens as long as the refresh token stays
  the same. If the context has no server (signed out), the watch deletes everything.
- **Catalogue:** names, icons, areas and state texts come from the widget catalogue (`HAWidgetCatalog`), transferred as a
  file when its hash changes. Failed transfers are repeated.
- **Requests from the watch:** right after installation, `isWatchAppInstalled` on the iPhone often still reports `false`
  (permanently in the simulator, if the apps are installed with `simctl`); iOS then refuses context and files. The watch
  therefore asks through `sendMessage` and gets the context in the reply. If the watch has no catalogue yet, the reply also
  includes it, LZFSE-compressed, provided it fits into a message (60 KB). The watch asks every time it is opened, so that it
  also notices changed homes or the demo mode; it then deletes the data of homes that are gone.
- **Controls:** a tap switches (same rule as the widgets) or runs; locks only open on the watch through the button in the
  details. Controls follow the Digital Crown and send 0.6 s after the last turn. `CardFeatureSupport` decides which controls
  are available, as with the tile features.
- **Favourites** are selected and ordered per server on the iPhone (Settings → Apple Watch).
- **Complications (`HausmeisterWatchWidgets`):** the watch app's WidgetKit extension. For this, server, credentials (keychain
  group), catalogue and favourites have been in the watch's App Group since 1.7; whatever 1.6 had put in standard storage is
  moved by `HAServerStore`, `KeychainStore` and `WatchModel` on first read. The extension fetches values itself over REST,
  every 15 minutes and after each action in the app. In the watch face editor, watchOS offers configurable complications as a
  ready-made selection (`recommendations()`): one per favourite, recalculated when favourites or catalogue change. A tap opens
  the details through `hausmeister://entity/<id>?home=<home>`.
- **Switching from complications (watchOS 11+):** circular and rectangular are `Button(intent:)` with
  `ComplicationActionIntent` (runs in the extension, waits 600 ms for the new state, then WidgetKit reloads). The watch app's
  tap rule applies; locks only open the details. The favourites widget is an `AccessoryWidgetGroup` with three buttons. Corner
  and inline remain links. On watchOS 10, all complications are links. In the Smart Stack the buttons switch reliably; on
  watch faces, depending on the version, watchOS opens the app instead (which is why `widgetURL` stays set).
- **Controls (watchOS 26):** in the same extension, as a second `WidgetBundle` that a launcher only loads from watchOS 26
  (like `WidgetLauncher` on the iPhone). “Switch device” is a `ControlWidgetToggle` with a target state
  (`IntentActions.turn`), “Script or scene” a `ControlWidgetButton`. The selection only offers matching domains, favourites
  first; locks are left out. These are separate, small types instead of the iPhone controls, whose shared code
  (`Shared/Intents`) depends on `ControlCenter` from iOS 18 and on types that don't exist on watchOS.

#### ADR-42: Several homes

- **One open home:** `HAServerStore` keeps the list of signed-in homes and the open one. Only the open home has a `Session`
  and a WebSocket; switching stops one and starts the other. Dashboards, sidebar, quick actions, Spotlight and favourites
  belong to the open home. The single server stored up to 2.6 becomes the first home on first read.
- **Everything outside the app names its home:** widgets, controls, Shortcuts, complications and Live Activities store an
  `HAScopedID` (`light.desk@<home ID>`). IDs without a home come from before 2.7 and mean the first home. If the home is gone,
  the result is “signed out”, never the entity of the same name in another home.
- **Links:** `hausmeister://…?home=<ID>`. `RootView` switches first, then the new session's `MainView` takes the request from
  `DeepLinkRouter`.
- **Catalogues:** one file per home (`widget-catalog-<ID>.json`). Only the open home's catalogue is refreshed; the others keep
  their last version.
- **Mobile app:** the device is registered in every home, and sensors and location go to all of them. Local push only runs for
  the open home; the others need their push server. Notifications carry the home ID (`push_url?home=<ID>`, copied by the push
  server), so that actions and attachments go to the right server.
- **Push server:** one per home, because each instance is tied to one Home Assistant. Address and tokens are stored per home.
- **Apple Watch:** the context contains all homes. The watch follows the iPhone when that switches homes; otherwise it keeps
  the home chosen on the watch.
- **iCloud:** all homes are synced. Homes from iCloud that aren't on this device are offered when adding one.
- **Switching from Shortcuts:** `SwitchHomeIntent` runs in the app process without opening the app and uses `AppModel.open`,
  like the switcher in the sidebar. A home that was removed is an error, never replaced by another one.
- **Signing in again** to a removed home reuses its ID (a hash of the address is kept), so configured widgets keep working.
- **Known limit:** if two homes use the same local address, for example `192.168.1.10`, the app may reach the wrong server
  first, which rejects the token. Giving at least one of them only its external address avoids this.

#### ADR-43: Editing content (script input, media, calendars, to-do lists) and favourites

- **What the server supports decides:** every button follows `supported_features`, with the same bits as the frontend.
- **Script input:** `HAScriptField` parses the fields and their selectors from `get_services`; selectors without a control of
  their own are a text field that also takes JSON. The script is started with `script.turn_on` and `variables`, because the
  service `script.<name>` only answers when the script has finished. Shortcuts use the same parsing over REST
  (`/api/services`) and ask for the required fields that are missing. The widget catalogue knows neither device classes nor
  integrations, so entities are only narrowed down by domain there.
- **Calendars:** times are sent as the server's local time without an offset, as the frontend does; the end of an all-day
  event is exclusive. `HARecurrenceRule` only accepts rules the editor can show completely; anything else is kept as text and
  sent back unchanged. Home Assistant keeps the rule if an update has none, so a series can't be turned into a single event.
  Changing “only this event” never sends a rule.
- **To-do lists:** an update only contains what changed and what the list can store; `null` clears a field.
- **Speaker groups:** the selection is applied as one `join` and then one `unjoin` per removed speaker. Candidates are players
  of the same integration.
- **Pictures in the media browser:** paths on the server need the access token and are loaded through `HARESTClient`; other
  addresses are loaded without it, so the token never leaves for another server.
- **Favourites page:** `FavoritesView` builds an ordinary sections view from the entity IDs, so cards, layout and actions are
  those of a dashboard. The list is stored per home and is separate from the watch favourites.

#### ADR-44: System page and editing entities

- **Administrators only:** the commands need admin rights. The app hides what the user can't do; the server decides.
- **Entity registry:** `config/entity_registry/update` only gets the fields that changed, so an edit made elsewhere in the
  meantime isn't undone. `hidden_by` can only be set to `user` or cleared. Entities without a unique ID have no entry and no
  edit button. The registries are reloaded on their `*_registry_updated` events (500 ms debounce).
- **Labels and categories:** labels come with the registry for display. Categories don't; the lists of automations, scenes and
  scripts fetch them with `config/entity_registry/get_entries`.
- **Long commands:** `update.install` and restarting only answer when it is over, or never, because the server goes away. A
  timeout or a lost connection counts as started; the progress comes from the update entity, and the end of a restart from a
  new connection and `state: RUNNING` in `get_config`.
- **Restart:** only after `check_config` and a confirmation.
- **Backups:** `backup/subscribe_events` tells the progress. “Only on the server” is not encrypted, because the app would have
  to show and keep a password otherwise. Restoring and deleting are left out on purpose: too much to lose on a small screen.
- **No `.task` for lists pushed by the sidebar:** on an iPhone, such a list disappears once right after it appeared, which
  cancels the task for good. `RunnableListView` loads its categories in `onChange(initial:)` instead.
- **Demo:** `DemoSystem` simulates all of it, including going offline for a few seconds on a restart.

#### ADR-45: NFC tags, beacons, focus and CarPlay

- **Tags** carry the official apps' link (`https://www.home-assistant.io/tag/<id>`), so they work with all apps. A scan goes
  through the `scan_tag` webhook: Home Assistant fires `tag_scanned` with this device. iOS gives that link only to the
  official app when a tag is read in the background. Hausmeister therefore has an action for the “NFC” automation in
  Shortcuts. There is no `hausmeister://` link for scanning, because any web page could run automations with it.
- **Beacons** are a zone attribute (`beacon`: `uuid`, `major`, `minor`), set with `customize:`, as for the official app.
  `LocationTracker` watches the beacon next to the zone's position. iOS allows 20 regions in total; beacons come first.
  In range, the zone's center is reported as the location, with the zone's name. A GPS fix nearby doesn't override it, one
  far away does (`HAZone.isPlausible`), in case the exit was missed. On leaving, a fresh fix decides, because being out of range
  says nothing about the position. Passive zones only fire the events `ios.zone_entered` and `ios.zone_exited`.
- **Regions** are named by `HAZoneRegionID`. Beacons in range are stored, because iOS repeats the state whenever it starts
  the app, and repeating the event would run automations twice.
- **Focus** comes only from the focus filter, which iOS runs when a focus starts and, with empty values, when it ends. So
  it needs no permission and no extension, but only knows focuses that have the filter. iOS doesn't tell the name; the user
  enters it. The sensors `focus` and `focus_name` first appear when the filter has run, since “off” would be a guess before.
- **Start dashboard:** kiosk, then focus, then the one chosen in the app, then Home Assistant's. A dashboard of another home
  opens that home, and the end of the focus returns to the previous one unless someone chose a home in between.
- **CarPlay** is a scene of its own (`CarPlaySceneDelegate`) on the app's session. `HACarPlay` decides what is listed
  and what a tap does, with the state at the moment of the tap. Opening and unlocking asks first; an unknown state does nothing.
  The category is “driving task”.
- **CarPlay templates need a completion block** in every `CPInterfaceController` call: without one, CarPlay raises an
  exception for each failure, such as an alert over another alert.
- **Entitlements:** signing with CarPlay fails without Apple's approval. `HAUSMEISTER_ENTITLEMENTS` in
  `Config/Signing.xcconfig` picks the file; the simulator always gets the one with CarPlay. Info.plist repeats the value, so the
  settings only offer CarPlay when the app has it. A test keeps both files equal.

#### ADR-46: Client certificates and headers for an access proxy

- **Applied in the transports:** `HAServerAccess` (client certificate, headers) is stored per home in the keychain next to the
  credentials. `HAServerAccessRegistry` is asked with the address of each request by `URLSessionHTTPTransport`, the WebSocket
  factory, `MJPEGStream`, `RemoteImage` and the web views. Nothing in between knows about it. New code that talks to Home
  Assistant must use these transports, not `URLSession.shared`.
- **Only to the home:** scheme, host and port must match one of the home's addresses, and headers need HTTPS. On a redirect to
  another origin, the headers and the token are removed, because proxies redirect refused requests to their login page.
- **Certificates** are kept as the PKCS #12 file with its password and read again in each process. Certificates from an iOS
  profile are in a keychain group of Apple's that other apps can't read. The app never decides about the server's own
  certificate; a private CA has to be trusted in iOS.
- **Sessions:** open connections keep their certificate, so a change replaces the `URLSession`. The old one isn't invalidated,
  since starting a task on an invalidated session crashes.
- **During setup** nothing is stored yet; the registry gets a draft, which comes before the stored homes.
  `ServerURLResolver.probe` tells a proxy's answer from Home Assistant's, so the error can say what to do.
- **Keeping the sign-in:** a proxy also answers `/auth/token` with 400 or 403, for example when a certificate has expired.
  `TokenEndpoint` only takes that as a rejected token if the body has Home Assistant's `error`.
- **Web views:** WebKit asks for the certificate for every request, but only the first one can carry headers. Custom cards
  therefore need a proxy that sets a cookie in return.
- **Cameras:** `AVPlayer` can't do either through public API. For a protected address the app skips HLS and uses WebRTC or MJPEG.
- **Watch and iCloud:** the watch gets both in its context. In iCloud they belong to the sign-in, which is useless without them.

## Subsystems

### Entity list

- **`EntityListQuery` (HACore, testable):** search, filters and sorting. Sorting by area or type creates sections; “No area”
  always comes last.
- **Not calculated in `body`:** otherwise every `state_changed` would rebuild the whole list. A `task` recalculates when the
  query, registry or set of IDs changes, and additionally every 3 s only if the result depends on states (status filter,
  “Last changed”). The values in the rows stay live.
- **Status:** “Active” follows the frontend's `stateActive`, without domains that are never “off” (sensors, selects, …).
- **Details:** `EntityDetailsPage` shows `MoreInfoContent` as a page instead of a sheet.

### Assist and notifications

- **Assist** runs through `assist_pipeline/run` (start and end stage `intent`), or `conversation/process` if there are no
  pipelines. `HAAssistReply` assembles the events into an answer; `AssistChat` keeps the conversation for the session.
- **No repeat after a lost connection:** the WebSocket connection resends subscriptions after an interruption. For Assist,
  that would mean running a command twice. `runOnce` exists for this: the stream ends with an error and is never sent again.
- **Voice** is the same command from stage `stt` to `tts` (or `intent` without a speech engine). `run-start` names a handler;
  audio (16 kHz, 16 bit, mono) follows as binary frames with the handler's number in front, and the number alone ends it.
  What is said before that waits in the stream. Home Assistant detects the pause at the end (`stt-vad-end`).
- **Reading out:** the file from `tts-end` is downloaded and played, not streamed from `run-start` like in the frontend:
  it starts a little later, but also works with servers and audio formats that AVPlayer can't stream. After
  `continue_conversation` the app listens again, only if the answer was heard to the end.
- **Microphone:** `AssistAudioEngine` (behind `HAAssistAudio`, so `AssistChat` is tested without hardware) records only while
  the chat is visible; leaving it or the app going to the background stops recording and reading out.
- **Shortcuts and watch** have no WebSocket and use `POST /api/conversation/process`, which doesn't know pipelines. The
  preferred pipeline's agent and language are therefore in the catalogue. Its option “prefer handling commands locally” has no
  effect there: the agent answers everything itself.
- **Notifications** come through `persistent_notification/subscribe`. After every connection or reconnection, Home Assistant
  delivers the complete state (`current`). Dismissing is a service and applies to all users.

### Demo mode

Code: `HACore/Demo`

- `DemoServer` is a Home Assistant inside the process. `URLSessionHTTPTransport` and the WebSocket factory redirect the host
  `demo.hausmeister.invalid` to it; client, dashboards and cards run on top of it unchanged.
- States are stored in `demo-state.json` in the App Group, so that widgets and Shortcuts see the same home. They are reset
  every time the demo starts or ends.
- `HAServerStore.setDemoActive` switches `load()` to the demo. Your own server and the keychain stay untouched
  (`loadHome()`); `AppModel.startDemo()`/`endDemo()` switch the session.
- During the demo, widgets without a selection or with entities from your own home show examples (`DemoExamples`). Your own
  homes' catalogues stay untouched, because each home has its own file.
- The watch runs its own copy of the demo: switching on the watch doesn't change the demo on the iPhone.
- Names are written as `‹en|de|fr›` in the JSON (`DemoLanguage`).
- The calendar (`DemoCalendar`) expands real recurrence rules and can be edited like a local calendar. Scripts replace a value
  that consists of `{{ name }}` with their input; there are no other templates.

### SSH shell

Code: `HATerminal`

- **Libraries:** Citadel 0.11.1 (SSH client based on SwiftNIO SSH) and SwiftTerm 1.10.1 (terminal emulator with a UIKit
  view), both pinned exactly. From 0.12, Citadel gets swift-nio-ssh from a third-party fork; from 1.11, SwiftTerm includes
  build plugins that need approval in Xcode.
- **Keys:** Ed25519 (generated in the app or imported), ECDSA P-256/384/521 and RSA (imported; the private values are read
  from the OpenSSH format by our own code).
- **RSA with SHA-2:** Citadel only signs RSA as `ssh-rsa` (SHA-1), which OpenSSH has rejected since 8.8.
  `RSASHA2PrivateKey<Hash>` is therefore our own `NIOSSHPrivateKeyProtocol` key: PKCS #1 v1.5 over SHA-512 or SHA-256 with
  `_CryptoExtras`, algorithm `rsa-sha2-512` or `rsa-sha2-256` (RFC 8332). Citadel offers a custom authentication method only
  once per connection; if the server rejects SHA-512 (Dropbear, for example), `SSHShellSession` reconnects and tries SHA-256.
- **RSA key blob:** swift-nio-ssh also writes a custom key's prefix into the key blob, where it must be `ssh-rsa`.
  `RSASHA2PublicKey.write(to:)` overwrites the prefix that was just written and returns the corrected length. A test compares
  the blob with the public key from the key file; check this again when updating swift-nio-ssh.
- **Passphrases:** Citadel only accepts fewer than 18 bcrypt rounds, but current `ssh-keygen` versions write more.
  `SSHKeyDecryption` therefore decrypts keys itself (bcrypt_pbkdf from the `CBcryptPBKDF` target, AES-CTR/CBC through
  CommonCrypto) and gives Citadel an unencrypted key; the passphrase stays in the keychain.
- **Host keys:** trust on first use. `SSHShellSession` asks the user about unknown and changed keys by fingerprint (SHA256,
  like OpenSSH); confirmed ones are stored in `SSHKnownHosts`.
- **Lifetime:** `TerminalController` belongs to the server session in `AppModel`, so that the connection and scrollback
  survive leaving the screen. Input and output go through a single AsyncStream, so that key presses arrive in order.

### iCloud sync

Code: `HACore/Cloud`

- **Two stores:** iCloud Keychain (`kSecAttrSynchronizable`) is end-to-end encrypted even without Advanced Data Protection.
  It holds tokens, SSH secrets and everything that describes the home (addresses, host keys, dashboards).
  `NSUbiquitousKeyValueStore` isn't, and Apple advises against personal data there; it only gets appearance and sorting.
- **Copy instead of move:** the device-bound entries (`KeychainStore`, `ThisDeviceOnly`) remain, and widgets and background
  tasks still read only those. The iCloud copy has its own service and can only be read while the device is unlocked.
- **Three-way comparison (`CloudSyncEngine`):** device, iCloud and the last common state. Deleting writes a tombstone; a
  missing entry never deletes anything. After a reinstall or restore, the marker no longer matches, and the common state is
  discarded. For settings, iCloud wins; for the sign-in and SSH secrets, the user decides.
- **Sign-in:** the refresh token is shared without the access token (as with the watch). A rejected token doesn't delete the
  copy in iCloud (the rejection may come from a different server in the same address range). Signing out asks whether only
  this device or all devices are meant; the token is only revoked in the latter case.
- **One home, several IDs:** the same external address counts as the same server, local addresses don't.

## Xcode project

The project uses the `project.xcproj` format of Xcode 27. Some of it isn't documented and was found by trial and error.

### Local package

```
"packages": [ { "kind": "local", "path": "Packages/HausmeisterKit" } ],
target: "dependencies": [ { "kind": "package", "product-name": "HACore" } ],
        "package-product-members": [ { "build-phase": { "build-phase": "frameworks" }, "product-name": "HACore" } ]
```

`xcprojformatter` drops unknown keys without an error message.

### Signing configuration

In the new format, an xcconfig as the base of a configuration is called `specialized-configurations`, and the file must be
in the group tree:

```
"specialized-configurations": [ { "name": "Debug", "file": "Config/Signing.xcconfig" }, … ]
```

The easiest way to set this is the bundled tool `xcrun xcodeproj` (`group add`, `group add-file`,
`config set … --target Hausmeister`).

Target settings take precedence over the xcconfig. `DEVELOPMENT_TEAM` and `PRODUCT_BUNDLE_IDENTIFIER` are therefore not in
the target but in `Config/Signing.xcconfig`, which includes the git-ignored `Signing.local.xcconfig` with `#include?`. If
that file is missing, the project builds without a team.

### Adding targets

The widget target was also created with `xcrun xcodeproj`: `target add … --product-type app-extension`,
`group add --filesystem-path`, `group include`, `pkg link`, `target phase add-copy --destination plugins` and
`group include HausmeisterWidgets.appex --group Products --phase 4`. Be careful with `setting set-multi`: everything after
`--` counts as a value, including `--target`.

## Tests

`cd Packages/HausmeisterKit && swift test` covers the package, including the parser, stable IDs, repository and sync,
strategies, layout engine, WebSocket (with reconnect and replay), authentication, REST, entity store, demo server and SSH
keys. The push server has [its own tests](../PushServer/README.md#tests).
