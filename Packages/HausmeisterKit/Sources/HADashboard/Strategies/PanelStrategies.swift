import Foundation
import HACore

/// Ports of the light, climate, security and maintenance panel view strategies
/// (src/panels/{light,climate,security,maintenance}/strategies). All four list matching entities
/// per floor and area with the same structure.
enum PanelStrategies {
    static let largeScreen: JSONValue = ["condition": "view_columns", "min": 2]
    static let smallScreen: JSONValue = ["condition": "view_columns", "max": 1]

    // MARK: - Filters

    static let lightFilters = [EntityFilter(domains: ["light"], entityCategories: ["none"])]
    static let climateFilters = [
        EntityFilter(domains: ["climate"], entityCategories: ["none"]),
        EntityFilter(domains: ["humidifier"], entityCategories: ["none"]),
        EntityFilter(domains: ["fan"], entityCategories: ["none"]),
        EntityFilter(domains: ["water_heater"], entityCategories: ["none"]),
        EntityFilter(domains: ["cover"], deviceClasses: ["awning", "blind", "curtain", "shade", "shutter", "window", "none"], entityCategories: ["none"]),
        EntityFilter(domains: ["binary_sensor"], deviceClasses: ["window"], entityCategories: ["none"]),
    ]
    static let securityFilters = [
        EntityFilter(domains: ["camera"], entityCategories: ["none"]),
        EntityFilter(domains: ["alarm_control_panel"], entityCategories: ["none"]),
        EntityFilter(domains: ["lock"], entityCategories: ["none"]),
        EntityFilter(domains: ["cover"], deviceClasses: ["door", "garage", "gate", "window"], entityCategories: ["none"]),
        EntityFilter(domains: ["binary_sensor"], deviceClasses: ["lock", "door", "window", "garage_door", "opening", "carbon_monoxide", "gas",
                                                                 "glass_break", "moisture", "safety", "smoke", "tamper"], entityCategories: ["none"]),
        EntityFilter(domains: ["binary_sensor"], deviceClasses: ["tamper"], entityCategories: ["diagnostic"]),
    ]
    static let maintenanceFilters = [
        EntityFilter(domains: ["sensor"], deviceClasses: ["battery"]),
        EntityFilter(domains: ["binary_sensor"], deviceClasses: ["battery", "problem"]),
    ]

    static func find(_ filters: [EntityFilter], _ context: StrategyContext) -> [String] {
        findEntities(context.states.keys.sorted(), filters: filters, in: context)
    }

    // MARK: - Shared structure

    struct Hierarchy {
        var floors: [(floor: HARegistry.Floor, areas: [String])]
        var unassignedAreas: [String]
        var floorCount: Int { floors.count + (unassignedAreas.isEmpty ? 0 : 1) }
    }

    /// `getAreasFloorHierarchy`.
    static func hierarchy(_ context: StrategyContext) -> Hierarchy {
        let areas = context.registry.orderedAreas
        return Hierarchy(
            floors: context.registry.floors.map { floor in (floor, areas.filter { $0.floorID == floor.id }.map(\.id)) },
            unassignedAreas: areas.filter { $0.floorID == nil }.map(\.id)
        )
    }

    static func areaHeading(_ area: HARegistry.Area, context: StrategyContext, badges: [JSONValue]? = nil) -> JSONValue {
        var heading: [String: JSONValue] = ["heading_style": "subtitle", "type": "heading", "heading": .string(area.name)]
        if context.hasHomePanel {
            heading["tap_action"] = ["action": "navigate", "navigation_path": .string("/home/areas-\(area.id)")]
        }
        if let badges { heading["badges"] = .array(badges) }
        return .object(heading)
    }

    /// Floor sections, "other areas" and the unassigned section, as all four views build them.
    static func sections(_ context: StrategyContext, entities: [String], unassignedTitle: (Bool) -> String,
                         otherAreasTitle: String? = nil,
                         areaCards: ([String], StrategyContext, [String]) -> [JSONValue],
                         unassignedCards: ([String]) -> [JSONValue]) -> [JSONValue] {
        let hierarchy = hierarchy(context)
        var sections: [JSONValue] = []
        for (floor, areaIDs) in hierarchy.floors {
            let cards = areaCards(areaIDs, context, entities)
            guard !cards.isEmpty else { continue }
            let heading: JSONValue = ["type": "heading",
                                      "heading": .string(hierarchy.floorCount > 1 ? floor.name : String(localized: "Bereiche")),
                                      "icon": .string(floor.icon ?? AreasStrategy.floorDefaultIcon(floor))]
            sections.append(["type": "grid", "column_span": 2, "cards": .array([heading] + cards)])
        }
        if !hierarchy.unassignedAreas.isEmpty {
            let cards = areaCards(hierarchy.unassignedAreas, context, entities)
            if !cards.isEmpty {
                let title = hierarchy.floorCount > 1 ? (otherAreasTitle ?? String(localized: "Andere Bereiche")) : String(localized: "Bereiche")
                sections.append(["type": "grid", "column_span": 2, "cards": .array([["type": "heading", "heading": .string(title)]] + cards)])
            }
        }
        let unassignedFilter = EntityFilter(areas: [nil])
        let unassigned = entities.filter { unassignedFilter.matches($0, in: context) }
        let cards = unassignedCards(unassigned)
        if !cards.isEmpty {
            sections.append(["type": "grid", "column_span": 2,
                             "cards": .array([["type": "heading", "heading": .string(unassignedTitle(!sections.isEmpty))]] + cards)])
        }
        return sections
    }

    static func entities(in areaID: String, _ entities: [String], _ context: StrategyContext) -> [String] {
        let filter = EntityFilter(areas: [areaID])
        return entities.filter { filter.matches($0, in: context) }
    }

    // MARK: - Light

    static func light(context: StrategyContext) -> JSONValue {
        let entities = find(lightFilters, context)
        let sections = sections(context, entities: entities,
                                unassignedTitle: { $0 ? String(localized: "Andere Leuchten") : String(localized: "Leuchten") },
                                areaCards: lightAreaCards,
                                unassignedCards: { $0.map { AreasStrategy.tileCard($0, includeFeature: false, context: context) } })
        return ["type": "sections", "max_columns": 2, "sections": .array(sections)]
    }

    static func lightAreaCards(_ areaIDs: [String], _ context: StrategyContext, _ entities: [String]) -> [JSONValue] {
        var cards: [JSONValue] = []
        for areaID in areaIDs {
            guard let area = context.registry.areaDetails[areaID] else { continue }
            let lights = Self.entities(in: areaID, entities, context)
            guard !lights.isEmpty else { continue }
            let anyOn: JSONValue = ["condition": "or", "conditions": .array(lights.map { ["condition": "state", "entity": .string($0), "state": "on"] })]
            let badges: [JSONValue] = [
                ["type": "button", "icon": "mdi:power", "text": .string(String(localized: "Aus")),
                 "label": .string(String(format: String(localized: "Aus, alle Leuchten in %@ einschalten"), area.name)),
                 "tap_action": ["action": "perform-action", "perform_action": "light.turn_on", "target": ["area_id": .string(areaID)]],
                 "visibility": [smallScreen, ["condition": "not", "conditions": [anyOn]]]],
                ["type": "button", "icon": "mdi:power", "color": "orange", "text": .string(String(localized: "Ein")),
                 "label": .string(String(format: String(localized: "Ein, alle Leuchten in %@ ausschalten"), area.name)),
                 "tap_action": ["action": "perform-action", "perform_action": "light.turn_off", "target": ["area_id": .string(areaID)]],
                 "visibility": [smallScreen, anyOn]],
            ]
            cards.append(areaHeading(area, context: context, badges: badges))
            cards.append(["type": "toggle-group", "color": "amber", "entities": .array(lights.map(JSONValue.string)),
                          "visibility": [largeScreen], "grid_options": ["columns": 6, "rows": 1]])
            for (index, id) in lights.enumerated() {
                // A spacer every three tiles keeps the toggle group in its own column on large screens.
                if index % 3 == 0 && index != 0 {
                    cards.append(["type": "vertical-stack", "cards": [], "visibility": [largeScreen], "grid_options": ["columns": 6, "rows": 1]])
                }
                cards.append(AreasStrategy.tileCard(id, includeFeature: false, context: context))
            }
        }
        return cards
    }

    // MARK: - Climate

    static func climate(context: StrategyContext) -> JSONValue {
        let entities = find(climateFilters, context)
        let sections = sections(context, entities: entities,
                                unassignedTitle: { $0 ? String(localized: "Andere Geräte") : String(localized: "Geräte") },
                                areaCards: climateAreaCards,
                                unassignedCards: { $0.map { AreasStrategy.tileCard($0, includeFeature: true, context: context) } })
        return ["type": "sections", "max_columns": 2, "sections": .array(sections)]
    }

    static func climateAreaCards(_ areaIDs: [String], _ context: StrategyContext, _ entities: [String]) -> [JSONValue] {
        var cards: [JSONValue] = []
        func trendTile(_ id: String, name: String? = nil) -> JSONValue {
            var card = AreasStrategy.tileCard(id, includeFeature: true, context: context).objectValue ?? [:]
            if let name { card["name"] = .string(name) }
            card["features"] = [["type": "trend-graph"]]
            return .object(card)
        }
        for areaID in areaIDs {
            guard let area = context.registry.areaDetails[areaID] else { continue }
            var areaCards: [JSONValue] = []
            let temperature = area.temperatureEntityID.flatMap { context.states[$0] != nil ? $0 : nil }
            let humidity = area.humidityEntityID.flatMap { context.states[$0] != nil ? $0 : nil }
            if let temperature {
                areaCards.append(trendTile(temperature, name: context.translations.string("component.sensor.entity_component.temperature.name") ?? "Temperature"))
            }
            if let humidity {
                areaCards.append(trendTile(humidity, name: context.translations.string("component.sensor.entity_component.humidity.name") ?? "Humidity"))
            }
            for id in Self.entities(in: areaID, entities, context) where id != temperature && id != humidity {
                let deviceClass = context.states[id]?.attributes["device_class"]?.stringValue
                areaCards.append(deviceClass == "temperature" || deviceClass == "humidity"
                    ? trendTile(id) : AreasStrategy.tileCard(id, includeFeature: true, context: context))
            }
            guard !areaCards.isEmpty else { continue }
            cards.append(areaHeading(area, context: context))
            cards += areaCards
        }
        return cards
    }

    // MARK: - Maintenance

    static func maintenance(context: StrategyContext) -> JSONValue {
        let entities = find(maintenanceFilters, context)
        let sections = sections(context, entities: entities,
                                unassignedTitle: { $0 ? String(localized: "Andere Geräte") : String(localized: "Geräte") },
                                otherAreasTitle: String(localized: "Andere Geräte"),
                                areaCards: { areaIDs, context, entities in
                                    var cards: [JSONValue] = []
                                    for areaID in areaIDs {
                                        guard let area = context.registry.areaDetails[areaID] else { continue }
                                        let ids = Self.entities(in: areaID, entities, context)
                                        guard !ids.isEmpty else { continue }
                                        cards.append(areaHeading(area, context: context))
                                        cards += ids.map { maintenanceTile($0, context: context) }
                                    }
                                    return cards
                                },
                                unassignedCards: { $0.map { maintenanceTile($0, context: context) } })
        return ["type": "sections", "max_columns": 2, "sections": .array(sections)]
    }

    static func maintenanceTile(_ id: String, context: StrategyContext) -> JSONValue {
        guard context.registry.entities[id]?.deviceID != nil else {
            return ["type": "tile", "entity": .string(id), "name": ["type": "entity"]]
        }
        let isProblem = context.states[id]?.attributes["device_class"]?.stringValue == "problem"
        return ["type": "tile", "entity": .string(id), "name": isProblem ? [["type": "device"], ["type": "entity"]] : ["type": "device"]]
    }

    // MARK: - Security

    static let alertDomains: Set<String> = ["alarm_control_panel", "binary_sensor", "cover", "lock"]
    static let dangerClasses: Set<String> = ["carbon_monoxide", "gas", "glass_break", "moisture", "safety", "smoke"]

    static func alertActiveStates(_ id: String) -> [String] {
        switch HAEntityID.domain(of: id) {
        case "alarm_control_panel": ["triggered"]
        case "cover": ["open"]
        case "lock": ["jammed", "unlocked", "open"]
        default: ["on"]
        }
    }

    /// `computeSecurityAlertCardConfig`.
    static func alertCard(_ alert: JSONValue, context: StrategyContext) -> JSONValue? {
        guard let id = alert["entity"]?.stringValue else { return nil }
        let state = context.states[id]
        let severity = alert["severity"]?.stringValue ?? {
            switch HAEntityID.domain(of: id) {
            case "alarm_control_panel": return "alert"
            case "binary_sensor": return dangerClasses.contains(state?.attributes["device_class"]?.stringValue ?? "") ? "alert" : "warning"
            default: return "warning"
            }
        }()
        let active = alertActiveStates(id)
        return ["type": "alert", "entity": .string(id), "alert_color": .string(severity == "alert" ? "red" : "amber"),
                "visibility": [["condition": "state", "entity": .string(id), "state": active.count == 1 ? .string(active[0]) : .array(active.map(JSONValue.string))]]]
    }

    /// `computeFavoriteCardConfig`.
    static func favoriteCard(_ id: String) -> JSONValue {
        if HAEntityID.domain(of: id) == "camera" {
            return ["type": "picture-entity", "entity": .string(id), "show_name": false, "show_state": false, "grid_options": ["columns": 6, "rows": 2]]
        }
        return ["type": "tile", "entity": .string(id), "state_content": ["state", "area_name"], "show_entity_picture": true]
    }

    static func security(_ options: JSONValue, context: StrategyContext) -> JSONValue {
        let entities = find(securityFilters, context)
        var sections: [JSONValue] = []
        let favorites = (options["favorite_entities"]?.arrayValue ?? []).compactMap(\.stringValue)
            .filter { id in context.states[id] != nil && securityFilters.contains { $0.matches(id, in: context) } }
        if !favorites.isEmpty {
            sections.append(["type": "grid", "column_span": 2,
                             "cards": .array([["type": "heading", "heading": .string(String(localized: "Favoriten")), "heading_style": "title"]] + favorites.map(favoriteCard))])
        }
        sections += Self.sections(context, entities: entities,
                                  unassignedTitle: { $0 ? String(localized: "Andere Geräte") : String(localized: "Geräte") },
                                  areaCards: { areaIDs, context, entities in
                                      var cards: [JSONValue] = []
                                      for areaID in areaIDs {
                                          guard let area = context.registry.areaDetails[areaID] else { continue }
                                          let ids = Self.entities(in: areaID, entities, context)
                                          guard !ids.isEmpty else { continue }
                                          cards.append(areaHeading(area, context: context))
                                          cards += ids.map { AreasStrategy.tileCard($0, includeFeature: false, context: context) }
                                      }
                                      return cards
                                  },
                                  unassignedCards: { $0.map { AreasStrategy.tileCard($0, includeFeature: false, context: context) } })
        // A favourites section directly in front shifts "first section" detection like in the frontend.
        let hasLogbook = context.isComponentLoaded("logbook")
        let persons = context.states.keys.filter { HAEntityID.domain(of: $0) == "person" }.sorted()
        let logbookIDs = entities + persons
        var sidebarSections: [JSONValue] = []
        let alertCards = (options["alert_entities"]?.arrayValue ?? [])
            .filter { alertDomains.contains(HAEntityID.domain(of: $0["entity"]?.stringValue ?? "")) }
            .compactMap { alertCard($0, context: context) }
        let anyAlert: JSONValue = ["condition": "or", "conditions": .array(alertCards.map { ["condition": "and", "conditions": $0["visibility"] ?? []] })]
        if !alertCards.isEmpty {
            sidebarSections.append(["type": "grid", "visibility": [anyAlert],
                                    "cards": .array([["type": "heading", "heading": .string(String(localized: "Aktive Warnmeldungen")), "heading_style": "title"]]
                                        + alertCards.map { card in
                                            var object = card.objectValue ?? [:]
                                            object["grid_options"] = ["columns": 12]
                                            return .object(object)
                                        })])
        }
        let hasLogbookSection = hasLogbook && !logbookIDs.isEmpty
        if hasLogbookSection {
            sidebarSections.append(["type": "grid", "cards": [
                ["type": "heading", "heading": .string(String(localized: "Aktivität")), "heading_style": "title"],
                ["type": "logbook", "target": ["entity_id": .array(logbookIDs.map(JSONValue.string))], "hours_to_show": 24, "grid_options": ["columns": 12]],
            ]])
        }
        var view: [String: JSONValue] = ["type": "sections", "max_columns": 3, "sections": .array(sections)]
        if !sidebarSections.isEmpty {
            var sidebar: [String: JSONValue] = ["sections": .array(sidebarSections),
                                                "content_label": .string(String(localized: "Geräte")),
                                                "sidebar_label": .string(String(localized: "Aktivität"))]
            if !hasLogbookSection && !alertCards.isEmpty { sidebar["visibility"] = [anyAlert] }
            view["sidebar"] = .object(sidebar)
        }
        return .object(view)
    }
}
