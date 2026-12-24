import Foundation
import HACore

/// Port of the `home` dashboard strategy and its views (src/panels/lovelace/strategies/home):
/// the Home panel with overview, one subview per area, media players and unassigned devices.
enum HomeStrategy {
    static let summaryIcons = [
        "alerts": "mdi:alarm-plus", "light": "mdi:lamps", "climate": "mdi:home-thermometer", "security": "mdi:security",
        "media_players": "mdi:multimedia", "maintenance": "mdi:wrench", "energy": "mdi:lightning-bolt", "persons": "mdi:account-multiple",
    ]
    static let defaultSummaryKeys = ["light", "climate", "security", "media_players", "maintenance", "weather", "energy"]
    static let mediaPlayerFilters = [EntityFilter(domains: ["media_player"], entityCategories: ["none"])]
    static let otherDevicesFilters = [EntityFilter(
        hiddenDomains: ["ai_task", "automation", "configurator", "device_tracker", "event", "geo_location", "notify",
                        "persistent_notification", "script", "sun", "tag", "todo", "zone", "assist_satellite", "conversation", "stt", "tts"],
        areas: [nil],
        hiddenPlatforms: ["automation", "script", "hassio", "backup", "mobile_app", "zone", "person"]
    )]

    static func summaryLabel(_ summary: String) -> String {
        switch summary {
        case "light": String(localized: "Beleuchtung")
        case "climate": String(localized: "Raumklima")
        case "security": String(localized: "Sicherheit")
        case "maintenance": String(localized: "Wartung")
        case "media_players": String(localized: "Mediaplayer")
        case "alerts": String(localized: "Warnmeldungen")
        case "energy": String(localized: "Heutige Energie")
        case "persons": String(localized: "Anwesenheit")
        case "weather": String(localized: "Wetter")
        default: summary
        }
    }

    static func summaryFilters(_ summary: String) -> [EntityFilter] {
        switch summary {
        case "light": PanelStrategies.lightFilters
        case "climate": PanelStrategies.climateFilters
        case "security": PanelStrategies.securityFilters
        case "media_players": mediaPlayerFilters
        case "maintenance": PanelStrategies.maintenanceFilters
        case "persons": [EntityFilter(domains: ["person"])]
        default: []
        }
    }

    // MARK: - Dashboard

    static func dashboard(_ options: JSONValue, context: StrategyContext) -> JSONValue {
        if context.isNotRunning { return ["views": [["type": "sections", "sections": [["cards": [["type": "starting"]]]]]]] }
        if context.isRecoveryMode { return ["views": [["type": "sections", "sections": [["cards": [["type": "recovery-mode"]]]]]]] }
        let areaViews: [JSONValue] = context.registry.orderedAreas.map { area in
            ["title": .string(area.name), "path": .string("areas-\(area.id)"), "subview": true,
             "strategy": ["type": "home-area", "area": .string(area.id), "home_panel": options["home_panel"] ?? false]]
        }
        var overview: [String: JSONValue] = ["type": "home-overview"]
        for key in ["alert_entities", "favorite_entities", "home_panel", "hide_welcome_message", "hide_suggested_entities", "shortcuts"] {
            if let value = options[key] { overview[key] = value }
        }
        return ["views": .array([["icon": "mdi:home", "path": "overview", "strategy": .object(overview)]] + areaViews + [
            ["title": .string(summaryLabel("media_players")), "path": "media-players", "subview": true,
             "strategy": ["type": "home-media-players"], "icon": .string(summaryIcons["media_players"]!)],
            ["title": .string(String(localized: "Geräte")), "path": "other-devices", "subview": true,
             "strategy": ["type": "home-other-devices", "home_panel": options["home_panel"] ?? false], "icon": "mdi:devices"],
        ])]
    }

    /// The device of an entity (`getEntityContext(...).device`).
    static func deviceID(_ entityID: String, _ context: StrategyContext) -> String? {
        context.registry.entities[entityID]?.deviceID.flatMap { context.registry.devices[$0] != nil ? $0 : nil }
    }

    static func deviceName(_ id: String, _ context: StrategyContext) -> String {
        guard let device = context.registry.devices[id], !device.isUnnamed else { return String(localized: "Unbenanntes Gerät") }
        return device.name
    }

    // MARK: - Overview

    static func overview(_ options: JSONValue, context: StrategyContext) async -> JSONValue {
        let hierarchy = PanelStrategies.hierarchy(context)
        let floorCount = hierarchy.floorCount
        let maxColumns = 3
        let all = context.entityIDs
        let primary = EntityFilter(entityCategories: ["none"])
        let hasOtherDevices = all.contains { id in
            otherDevicesFilters.contains { $0.matches(id, in: context) } && primary.matches(id, in: context) && deviceID(id, context) != nil
        }

        func areaCard(_ areaID: String) -> JSONValue {
            let area = context.registry.areaDetails[areaID]
            return ["type": "area", "area": .string(areaID), "display_type": "compact",
                    "sensor_classes": area?.temperatureEntityID != nil ? ["temperature"] : [],
                    "tap_action": ["action": "navigate", "navigation_path": .string("areas-\(areaID)")],
                    "vertical": true, "grid_options": ["rows": 2, "columns": 4]]
        }

        var floorSections: [JSONValue] = []
        for (floor, areas) in hierarchy.floors where !areas.isEmpty {
            floorSections.append(["type": "grid", "column_span": .number(Double(maxColumns)), "cards": .array([
                ["type": "heading", "heading": .string(floorCount > 1 ? floor.name : String(localized: "Bereiche")), "heading_style": "title",
                 "icon": .string(floor.icon ?? AreasStrategy.floorDefaultIcon(floor))],
            ] + areas.map(areaCard))])
        }
        if !hierarchy.unassignedAreas.isEmpty || hasOtherDevices {
            var cards = hierarchy.unassignedAreas.map(areaCard)
            if hasOtherDevices {
                cards.append(["type": "tile", "entity": "zone.home", "vertical": true, "name": .string(String(localized: "Geräte")),
                              "icon": "mdi:devices", "hide_state": true, "tap_action": ["action": "navigate", "navigation_path": "other-devices"],
                              "grid_options": ["rows": 2, "columns": 4]])
            }
            let noOtherAreas = hierarchy.unassignedAreas.isEmpty, noFloor = hierarchy.floors.isEmpty
            let heading: String? = noFloor && noOtherAreas ? nil
                : noFloor ? String(localized: "Bereiche") : noOtherAreas ? String(localized: "Geräte") : String(localized: "Andere Bereiche")
            floorSections.append(["type": "grid", "column_span": .number(Double(maxColumns)), "cards": .array(
                (heading.map { [["type": "heading", "heading": .string($0), "heading_style": "title"]] } ?? []) + cards)])
        }

        // Favourites / suggested entities (common-controls section strategy).
        let favorites = (options["favorite_entities"]?.arrayValue ?? []).compactMap(\.stringValue).filter { context.states[$0] != nil }
        let maxCommon = max(8, favorites.reduce(0) { $0 + favoriteSize($1) })
        let favoritesHeading: JSONValue = ["type": "heading", "heading": .string(String(localized: "Favoriten")), "heading_style": "title",
                                           "visibility": [PanelStrategies.largeScreen], "grid_options": ["rows": "auto"]]
        var favoritesSection: JSONValue?
        if options["hide_suggested_entities"]?.boolValue != true {
            let generated = await commonControls(["limit": .number(Double(maxCommon)), "include_entities": .array(favorites.map(JSONValue.string)),
                                                  "hide_empty": true, "heading": favoritesHeading], context: context)
            if generated["disabled"]?.boolValue != true {
                var section = generated.objectValue ?? [:]
                section["column_span"] = .number(Double(maxColumns))
                favoritesSection = .object(section)
            }
        } else if !favorites.isEmpty {
            favoritesSection = ["type": "grid", "column_span": .number(Double(maxColumns)),
                                "cards": .array([favoritesHeading] + favorites.map(PanelStrategies.favoriteCard))]
        }

        func has(_ filters: [EntityFilter]) -> Bool { !findEntities(all, filters: filters, in: context).isEmpty }
        let hasLights = context.panels.contains("light") && has(PanelStrategies.lightFilters)
        let hasMedia = has(mediaPlayerFilters)
        let hasClimate = context.panels.contains("climate") && (context.registry.areaDetails.values.contains {
            ($0.temperatureEntityID.map { context.states[$0] != nil } ?? false) || ($0.humidityEntityID.map { context.states[$0] != nil } ?? false)
        } || has(PanelStrategies.climateFilters))
        let hasSecurity = context.panels.contains("security") && has(PanelStrategies.securityFilters)
        let hasMaintenance = context.panels.contains("maintenance") && has(PanelStrategies.maintenanceFilters)
        let alertEntities = options["alert_entities"]?.arrayValue ?? []
        let alertSeverity = alertEntities.filter { (PanelStrategies.alertCard($0, context: context)?["alert_color"]?.stringValue) == "red" }
        let alertConditions: [JSONValue] = alertSeverity.compactMap { alert in
            guard let id = alert["entity"]?.stringValue else { return nil }
            let states = PanelStrategies.alertActiveStates(id)
            return ["condition": "and", "conditions": [["condition": "state", "entity": .string(id),
                                                        "state": states.count == 1 ? .string(states[0]) : .array(states.map(JSONValue.string))]]]
        }
        let weather = all.filter { EntityFilter(domains: ["weather"], entityCategories: ["none"]).matches($0, in: context) }.sorted().first
        var hasEnergy = false
        if context.panels.contains("energy"), context.isComponentLoaded("energy"), let prefs = await context.loader?.energyPreferences() {
            hasEnergy = prefs.sources.contains { $0.type == .grid && $0.statEnergyFrom != nil }
        }

        func summary(_ key: String, path: String, extra: [String: JSONValue] = [:]) -> JSONValue {
            var card: [String: JSONValue] = ["type": "home-summary", "summary": .string(key), "tap_action": ["action": "navigate", "navigation_path": .string(path)]]
            card.merge(extra) { _, new in new }
            return .object(card)
        }
        let homePanel = options["home_panel"]?.boolValue == true
        let builders: [String: () -> JSONValue?] = [
            "light": { hasLights ? summary("light", path: "/light?historyBack=1") : nil },
            "climate": { hasClimate ? summary("climate", path: "/climate?historyBack=1") : nil },
            "security": { hasSecurity ? summary("security", path: "/security?historyBack=1", extra: alertEntities.isEmpty ? [:] : ["alert_entities": .array(alertEntities)]) : nil },
            "media_players": { hasMedia ? summary("media_players", path: "media-players") : nil },
            "maintenance": { hasMaintenance ? summary("maintenance", path: homePanel ? "/maintenance?historyBack=1&backPath=/home" : "/maintenance?historyBack=1") : nil },
            "weather": { weather.map { ["type": "tile", "entity": .string($0), "name": .string(summaryLabel("weather")), "state_content": ["temperature", "state"]] } },
            "energy": { hasEnergy ? summary("energy", path: homePanel ? "/energy?historyBack=1&backPath=/home" : "/energy?historyBack=1") : nil },
        ]
        var summaryCards: [JSONValue] = [
            ["type": "repairs", "hide_empty": true, "tap_action": ["action": "navigate", "navigation_path": "/config/repairs?historyBack=1"]],
            ["type": "updates", "hide_empty": true, "tap_action": ["action": "navigate", "navigation_path": "/config/updates?historyBack=1"]],
            ["type": "discovered-devices", "hide_empty": true],
        ]
        for item in resolvedShortcuts(options["shortcuts"]) {
            if item["type"]?.stringValue == "summary" {
                guard item["hidden"]?.boolValue != true, let key = item["key"]?.stringValue, let card = builders[key]?(), card != .null else { continue }
                summaryCards.append(card)
            } else {
                var card: [String: JSONValue] = ["type": "shortcut", "tap_action": ["action": "navigate", "navigation_path": item["path"] ?? ""]]
                for key in ["label", "icon", "color"] { if let value = item[key] { card[key] = value } }
                summaryCards.append(.object(card))
            }
        }
        let hasVisibleSummaries = summaryCards.contains { $0["hide_empty"]?.boolValue != true }
        func sized(_ card: JSONValue, columns: Int) -> JSONValue {
            var object = card.objectValue ?? [:]
            object["grid_options"] = ["columns": .number(Double(columns))]
            return .object(object)
        }
        let summaryHeading: JSONValue = ["type": "heading", "heading": .string(String(localized: "Zusammenfassungen")), "heading_style": "title"]
        let alertsCard: JSONValue? = alertSeverity.isEmpty ? nil : [
            "type": "home-summary", "summary": "alerts", "alert_entities": .array(alertSeverity),
            "tap_action": ["action": "navigate", "navigation_path": "/security?historyBack=1"],
            "visibility": [["condition": "or", "conditions": .array(alertConditions)]],
        ]
        let mobileAlerts: JSONValue? = alertsCard.map {
            ["type": "grid", "column_span": .number(Double(maxColumns)), "visibility": [PanelStrategies.smallScreen], "cards": [sized($0, columns: 6)]]
        }
        let mobileSummary: JSONValue = ["type": "grid", "column_span": .number(Double(maxColumns)), "visibility": [PanelStrategies.smallScreen],
                                        "cards": .array([summaryHeading] + summaryCards.map { sized($0, columns: 6) })]
        var compactHeading = summaryHeading.objectValue ?? [:]
        compactHeading["grid_options"] = ["rows": "auto"]
        let sidebarSection: JSONValue = ["type": "grid", "cards": .array([.object(compactHeading)]
            + (alertsCard.map { [sized($0, columns: 12)] } ?? []) + summaryCards.map { sized($0, columns: 12) })]

        var emptyState: [String: JSONValue] = [
            "type": "empty-state", "icon": "mdi:home-assistant", "content_only": true,
            "title": .string(String(localized: "Hier sind noch keine Geräte")),
            "content": .string(String(localized: "Füge Leuchten, Schalter, Sensoren oder andere Smarthome-Geräte hinzu, um loszulegen.")),
        ]
        if homePanel && context.isAdmin {
            emptyState["buttons"] = [["icon": "mdi:home-edit", "text": .string(String(localized: "Bereiche bearbeiten")), "appearance": "plain",
                                      "variant": "brand", "tap_action": ["action": "navigate", "navigation_path": "/config/areas/dashboard"]]]
        }
        if floorSections.isEmpty && (alertsCard ?? .null) == .null && (favoritesSection ?? .null) == .null && !hasVisibleSummaries {
            return ["type": "panel", "cards": [.object(emptyState)]]
        }
        let emptyStateSection: JSONValue? = floorSections.isEmpty && favoritesSection == nil && !hasVisibleSummaries && !alertSeverity.isEmpty
            ? ["type": "grid", "column_span": .number(Double(maxColumns)), "cards": [[
                "type": "conditional", "conditions": [["condition": "not", "conditions": [["condition": "or", "conditions": .array(alertConditions)]]]],
                "card": .object(emptyState),
            ]]] : nil

        let sections = [emptyStateSection, mobileAlerts, favoritesSection, mobileSummary].compactMap { $0 }.filter { $0 != .null } + floorSections
        var view: [String: JSONValue] = ["type": "sections", "max_columns": .number(Double(maxColumns)), "sections": .array(sections),
                                         "sidebar": ["sections": [sidebarSection], "visibility": [PanelStrategies.largeScreen]]]
        if options["hide_welcome_message"]?.boolValue != true {
            let welcome = String(format: String(localized: "Willkommen %@"), "{{ user }}")
            view["header"] = ["layout": "responsive", "card": ["type": "markdown", "text_only": true, "content": .string("## \(welcome)")]]
        }
        return .object(view)
    }

    /// `resolveShortcutItems`: saved items (known summaries once), then missing default summaries.
    static func resolvedShortcuts(_ saved: JSONValue?) -> [JSONValue] {
        var result: [JSONValue] = []
        var seen = Set<String>()
        for item in saved?.arrayValue ?? [] {
            if item["type"]?.stringValue == "summary" {
                guard let key = item["key"]?.stringValue, defaultSummaryKeys.contains(key), seen.insert(key).inserted else { continue }
            }
            result.append(item)
        }
        for key in defaultSummaryKeys where !seen.contains(key) { result.append(["type": "summary", "key": .string(key)]) }
        return result
    }

    static func favoriteSize(_ id: String) -> Int { HAEntityID.domain(of: id) == "camera" ? 2 : 1 }

    // MARK: - common-controls section strategy

    static func commonControls(_ options: JSONValue, context: StrategyContext) async -> JSONValue {
        var cards: [JSONValue] = []
        if let heading = options["heading"] {
            cards.append(heading)
        } else if let title = options["title"] {
            var heading: [String: JSONValue] = ["type": "heading", "heading": title]
            if let icon = options["icon"] { heading["icon"] = icon }
            if let visibility = options["title_visibilty"] { heading["visibility"] = visibility }
            cards.append(.object(heading))
        }
        let limit = options["limit"]?.intValue ?? 8
        let hideEmpty = options["hide_empty"]?.boolValue ?? false
        let included = (options["include_entities"]?.arrayValue ?? []).compactMap(\.stringValue).filter { context.states[$0] != nil }
        let freeSlots = limit - included.reduce(0) { $0 + favoriteSize($1) }
        let loaded = context.isComponentLoaded("usage_prediction")
        if !included.isEmpty && (freeSlots <= 0 || !loaded) {
            return ["type": "grid", "cards": .array(cards + included.map(PanelStrategies.favoriteCard))]
        }
        if !loaded {
            return ["type": "grid", "disabled": .bool(hideEmpty),
                    "cards": .array(cards + [["type": "markdown", "content": .string(String(localized: "Die Nutzungsprognose-Integration ist nicht geladen."))]])]
        }
        let excluded = Set((options["exclude_entities"]?.arrayValue ?? []).compactMap(\.stringValue))
        let predicted = ((try? await context.loader?.send(["type": "usage_prediction/common_control"]))?["entities"]?.arrayValue ?? [])
            .compactMap(\.stringValue)
            .filter { context.states[$0] != nil && context.registry.entities[$0]?.isHidden != true && !excluded.contains($0) && !included.contains($0) }
        var fitted: [String] = []
        var size = 0
        for id in predicted where size + favoriteSize(id) <= freeSlots {
            fitted.append(id)
            size += favoriteSize(id)
        }
        let entities = included + fitted
        if entities.isEmpty {
            return ["type": "grid", "disabled": .bool(hideEmpty), "cards": .array(cards + [["type": "markdown", "content": .string(String(localized:
                "Dieser Platz wird sich bald mit den am häufigsten genutzten Entitäten füllen, basierend auf deiner Aktivität."))]])]
        }
        return ["type": "grid", "cards": .array(cards + entities.map(PanelStrategies.favoriteCard))]
    }

    // MARK: - Area view

    static func areaView(_ options: JSONValue, context: StrategyContext) -> JSONValue {
        guard let areaID = options["area"]?.stringValue, let area = context.registry.areaDetails[areaID] else {
            return ["cards": [["type": "markdown", "content": .string(String(localized: "Bereich nicht gefunden"))]]]
        }
        var badges: [JSONValue] = []
        if let id = area.temperatureEntityID { badges.append(["entity": .string(id), "type": "entity", "color": "red"]) }
        if let id = area.humidityEntityID { badges.append(["entity": .string(id), "type": "entity", "color": "indigo"]) }
        let tile = { AreasStrategy.tileCard($0, includeFeature: true, context: context) }
        let areaEntities = context.entityIDs.filter { EntityFilter(areas: [areaID]).matches($0, in: context) }
        var bySummary: [String: [String]] = [:]
        for key in ["alerts", "light", "climate", "security", "media_players", "maintenance", "energy", "persons"] {
            bySummary[key] = findEntities(areaEntities, filters: summaryFilters(key), in: context)
        }
        var sections: [JSONValue] = []
        func heading(_ summary: String, panel: String?, path: String, badges: [JSONValue]? = nil) -> JSONValue {
            var card: [String: JSONValue] = ["type": "heading", "heading": .string(summaryLabel(summary)), "icon": .string(summaryIcons[summary] ?? "")]
            if panel.map(context.panels.contains) ?? true { card["tap_action"] = ["action": "navigate", "navigation_path": .string(path)] }
            if let badges { card["badges"] = .array(badges) }
            return .object(card)
        }
        let lights = bySummary["light"] ?? []
        if !lights.isEmpty {
            let anyOn: JSONValue = ["condition": "or", "conditions": .array(lights.map { ["condition": "state", "entity": .string($0), "state": "on"] })]
            let badges: [JSONValue] = [
                ["type": "button", "icon": "mdi:power", "text": .string(String(localized: "Aus")),
                 "label": .string(String(format: String(localized: "Aus, alle Leuchten in %@ einschalten"), area.name)),
                 "tap_action": ["action": "perform-action", "perform_action": "light.turn_on", "target": ["area_id": .string(areaID)]],
                 "visibility": [["condition": "not", "conditions": [anyOn]]]],
                ["type": "button", "icon": "mdi:power", "color": "orange", "text": .string(String(localized: "Ein")),
                 "label": .string(String(format: String(localized: "Ein, alle Leuchten in %@ ausschalten"), area.name)),
                 "tap_action": ["action": "perform-action", "perform_action": "light.turn_off", "target": ["area_id": .string(areaID)]],
                 "visibility": [anyOn]],
            ]
            sections.append(["type": "grid", "cards": .array([heading("light", panel: "light", path: "/light?historyBack=1", badges: badges)] + lights.map(tile))])
        }
        for (key, panel, path) in [("climate", "climate", "/climate?historyBack=1"), ("security", "security", "/security?historyBack=1"),
                                   ("media_players", nil as String?, "media-players?historyBack=1")] {
            let ids = bySummary[key] ?? []
            guard !ids.isEmpty else { continue }
            sections.append(["type": "grid", "cards": .array([heading(key, panel: panel, path: path)] + ids.map(tile))])
        }
        let summaryEntities = Set(bySummary.filter { $0.key != "maintenance" }.values.flatMap { $0 })
        let scenes = areaEntities.filter { EntityFilter(domains: ["scene"], entityCategories: ["none"]).matches($0, in: context) }
        if !scenes.isEmpty {
            var heading: [String: JSONValue] = ["type": "heading", "heading": .string(String(localized: "Szenen")), "icon": "mdi:palette"]
            if context.isAdmin { heading["tap_action"] = ["action": "navigate", "navigation_path": "/config/scene/dashboard"] }
            sections.append(["type": "grid", "cards": .array([.object(heading)] + scenes.map(tile))])
        }
        let automations = areaEntities.filter { EntityFilter(domains: ["automation"], entityCategories: ["none"]).matches($0, in: context) }
        let others = areaEntities.filter { !summaryEntities.contains($0) && !scenes.contains($0) && !automations.contains($0) }
        var byDevice: [(String, [String])] = []
        var unassigned: [String] = []
        for id in others {
            guard let device = deviceID(id, context) else { unassigned.append(id); continue }
            if let index = byDevice.firstIndex(where: { $0.0 == device }) { byDevice[index].1.append(id) } else { byDevice.append((device, [id])) }
        }
        if !unassigned.isEmpty { byDevice.append(("unassigned", unassigned)) }
        let battery = EntityFilter(domains: ["sensor"], deviceClasses: ["battery"])
        let primary = EntityFilter(entityCategories: ["none"])
        var deviceSections: [JSONValue] = []
        for (device, ids) in byDevice {
            let batteries = ids.filter { battery.matches($0, in: context) }
            let entities = ids.filter { !battery.matches($0, in: context) && primary.matches($0, in: context) }
            guard !entities.isEmpty else { continue }
            let exists = context.registry.devices[device] != nil
            var heading: [String: JSONValue] = ["type": "heading", "heading": .string(exists ? deviceName(device, context) : String(localized: "Andere")),
                                                "badges": .array(batteries.prefix(1).map { ["entity": .string($0), "type": "entity", "tap_action": ["action": "more-info"]] })]
            if context.isAdmin && exists { heading["tap_action"] = ["action": "navigate", "navigation_path": .string("/config/devices/device/\(device)")] }
            deviceSections.append(["type": "grid", "cards": .array([.object(heading)] + entities.map { id in
                var card = tile(id).objectValue ?? [:]
                card["name"] = ["type": "entity"]
                return .object(card)
            })])
        }
        if !deviceSections.isEmpty {
            sections.append(["type": "grid", "column_span": 3, "cards": [["type": "heading", "heading_style": "subtitle", "heading": ""]]])
            sections += deviceSections
        }
        if !automations.isEmpty {
            var heading: [String: JSONValue] = ["type": "heading", "heading": .string(String(localized: "Automationen")), "icon": "mdi:robot"]
            if context.isAdmin { heading["tap_action"] = ["action": "navigate", "navigation_path": "/config/automation/dashboard"] }
            sections.append(["type": "grid", "cards": .array([.object(heading)] + automations.map(tile))])
        }
        if sections.isEmpty {
            return ["type": "panel", "cards": [["type": "empty-state", "icon": .string(area.icon ?? "mdi:shape-square-rounded-plus"), "content_only": true,
                                                 "title": .string(String(localized: "Dies ist eine leere Arbeitsfläche")),
                                                 "content": .string(String(localized: "Füge deine smarten Leuchten, Schalter oder Sensoren in diesem Bereich hinzu, um loszulegen."))]]]
        }
        if sections.count == 1, var first = sections[0].objectValue {
            first["column_span"] = 2
            sections[0] = .object(first)
        }
        return ["type": "sections", "header": ["badges_position": "bottom"], "max_columns": .number(Double(min(max(sections.count, 2), 3))),
                "sections": .array(sections), "badges": .array(badges)]
    }

    // MARK: - Media players view

    static func mediaPlayers(context: StrategyContext) -> JSONValue {
        let entities = PanelStrategies.find(mediaPlayerFilters, context)
        let sections = PanelStrategies.sections(
            context, entities: entities,
            unassignedTitle: { $0 ? String(localized: "Andere Mediaplayer") : String(localized: "Mediaplayer") },
            areaCards: { areaIDs, context, entities in
                var cards: [JSONValue] = []
                for areaID in areaIDs {
                    guard let area = context.registry.areaDetails[areaID] else { continue }
                    let ids = PanelStrategies.entities(in: areaID, entities, context)
                    guard !ids.isEmpty else { continue }
                    cards.append(["heading_style": "subtitle", "type": "heading", "heading": .string(area.name),
                                  "tap_action": ["action": "navigate", "navigation_path": .string("areas-\(areaID)")]])
                    cards += ids.map { ["type": "media-control", "entity": .string($0)] }
                }
                return cards
            },
            unassignedCards: { $0.map { ["type": "media-control", "entity": .string($0)] } })
        return ["type": "sections", "max_columns": 2, "sections": .array(sections)]
    }

    // MARK: - Other devices view

    static func otherDevices(context: StrategyContext) -> JSONValue {
        let entities = findEntities(context.entityIDs, filters: otherDevicesFilters, in: context)
        var byDevice: [(String, [String])] = []
        for id in entities {
            guard let device = deviceID(id, context) else { continue }
            if let index = byDevice.firstIndex(where: { $0.0 == device }) { byDevice[index].1.append(id) } else { byDevice.append((device, [id])) }
        }
        let primary = EntityFilter(entityCategories: ["none"])
        var sections: [JSONValue] = []
        for (device, ids) in byDevice {
            let shown = ids.filter { primary.matches($0, in: context) }
            guard !shown.isEmpty else { continue }
            let tap: JSONValue = context.isAdmin ? ["action": "navigate", "navigation_path": .string("/config/devices/device/\(device)")] : ["action": "none"]
            sections.append(["type": "grid", "cards": [
                ["type": "heading", "heading": .string(deviceName(device, context)), "tap_action": tap, "badges": []],
                ["type": "entities", "entities": .array(shown.map { ["entity": .string($0), "name": ["type": "entity"]] })],
            ]])
        }
        if sections.isEmpty {
            return ["type": "panel", "cards": [["type": "empty-state", "icon": "mdi:check-all", "content_only": true,
                                                 "title": .string(String(localized: "Alle Geräte sind organisiert")),
                                                 "content": .string(String(localized: "Es gibt keine nicht zugeordneten Geräte mehr. Alle Geräte sind in Bereichen organisiert."))]]]
        }
        if sections.count == 1, var first = sections[0].objectValue {
            first["column_span"] = 2
            sections[0] = .object(first)
        }
        return ["type": "sections", "header": ["badges_position": "bottom"], "max_columns": .number(Double(min(max(sections.count, 2), 3))),
                "sections": .array(sections)]
    }
}
