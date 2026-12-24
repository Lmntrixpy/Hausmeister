import Foundation
import HACore

/// Port of the `areas` dashboard strategy with its `areas-overview` and `area` views
/// (src/panels/lovelace/strategies/areas).
public enum AreasStrategy {
    static let groups = ["lights", "climate", "covers", "media_players", "security", "actions", "others"]
    static let groupIcons = [
        "lights": "mdi:lamps", "climate": "mdi:home-thermometer", "covers": "mdi:blinds-horizontal",
        "media_players": "mdi:multimedia", "security": "mdi:security", "actions": "mdi:robot", "others": "mdi:shape",
    ]
    /// `AREA_CONTROL_DOMAINS` of the area-controls feature.
    public static let areaControlDomains = ["light", "fan", "cover-shutter", "cover-blind", "cover-curtain", "cover-shade",
                                     "cover-awning", "cover-garage", "cover-gate", "cover-door", "cover-window", "cover-damper", "switch"]

    static func groupTitle(_ group: String) -> String {
        switch group {
        case "lights": String(localized: "Beleuchtung")
        case "covers": String(localized: "Abdeckungen")
        case "climate": String(localized: "Raumklima")
        case "media_players": String(localized: "Mediaplayer")
        case "security": String(localized: "Sicherheit")
        case "actions": String(localized: "Aktionen")
        default: String(localized: "Andere")
        }
    }

    static func areaPath(_ areaID: String) -> String { "areas-\(areaID)" }

    // MARK: - Dashboard

    static func dashboard(_ options: JSONValue, context: StrategyContext) -> JSONValue {
        if context.isNotRunning { return ["views": [["type": "sections", "sections": [["cards": [["type": "starting"]]]]]]] }
        if context.isRecoveryMode { return ["views": [["type": "sections", "sections": [["cards": [["type": "recovery-mode"]]]]]]] }
        let areas = displayedAreas(options["areas_display"], context: context)
        let areaViews: [JSONValue] = areas.map { area in
            var strategy: [String: JSONValue] = ["type": "area", "area": .string(area.id)]
            if let groups = options["areas_options"]?[area.id]?["groups_options"] { strategy["groups_options"] = groups }
            return ["title": .string(area.name), "path": .string(areaPath(area.id)), "subview": true, "strategy": .object(strategy)]
        }
        var overview: [String: JSONValue] = ["type": "areas-overview"]
        for key in ["areas_display", "areas_options", "floors_display"] { if let value = options[key] { overview[key] = value } }
        return ["views": .array([["icon": "mdi:home", "path": "home", "strategy": .object(overview)]] + areaViews)]
    }

    static func displayedAreas(_ display: JSONValue?, context: StrategyContext) -> [HARegistry.Area] {
        let hidden = Set((display?["hidden"]?.arrayValue ?? []).compactMap(\.stringValue))
        var ids = context.registry.areaOrder.filter { !hidden.contains($0) }
        if let order = display?["order"]?.arrayValue?.compactMap(\.stringValue) { ids = orderSorted(ids, by: order) }
        return ids.compactMap { context.registry.areaDetails[$0] }
    }

    // MARK: - Overview view

    static func overview(_ options: JSONValue, context: StrategyContext) -> JSONValue {
        let areas = displayedAreas(options["areas_display"], context: context)
        var floors = context.registry.floors
        if let order = options["floors_display"]?["order"]?.arrayValue?.compactMap(\.stringValue) {
            let sorted = orderSorted(floors.map(\.id), by: order)
            floors = sorted.compactMap { id in floors.first { $0.id == id } }
        }
        let unassigned = HARegistry.Floor(id: "__unassigned__", name: String(localized: "Andere Bereiche"), icon: nil, level: nil)
        let groups: [(HARegistry.Floor, [HARegistry.Area])] = (floors + [unassigned]).map { floor in
            (floor, areas.filter { $0.floorID == floor.id || ($0.floorID == nil && floor.id == unassigned.id) })
        }.filter { !$0.1.isEmpty }

        let sections: [JSONValue] = groups.map { floor, areas in
            let cards: [JSONValue] = areas.map { area in
                let areaOptions = options["areas_options"]?[area.id]
                let hidden = (areaOptions?["groups_options"]?.objectValue ?? [:]).values
                    .flatMap { ($0["hidden"]?.arrayValue ?? []).compactMap(\.stringValue) }
                let controls = areaControlDomains.filter { $0 != "switch" }
                let entities = areaEntityIDs(area.id, excluding: Set(hidden), context: context)
                let available = controls.filter { !areaControlEntities(entities, control: $0, context: context).isEmpty }
                var sensorClasses: [JSONValue] = []
                if area.temperatureEntityID != nil { sensorClasses.append("temperature") }
                if area.humidityEntityID != nil { sensorClasses.append("humidity") }
                let isLarge = areaOptions?["card_size"]?.stringValue == "large"
                return [
                    "type": "area", "area": .string(area.id), "display_type": .string(isLarge ? "camera" : "compact"),
                    "sensor_classes": .array(sensorClasses), "exclude_entities": .array(hidden.map(JSONValue.string)),
                    "features": available.isEmpty ? [] : [["type": "area-controls", "controls": .array(available.map(JSONValue.string))]],
                    "grid_options": ["rows": .number(isLarge ? 4 : 1), "columns": 12],
                    "features_position": "inline", "navigation_path": .string(areaPath(area.id)),
                ]
            }
            let noFloors = groups.count == 1 && floor.id == unassigned.id
            let heading: JSONValue = [
                "type": "heading", "heading_style": "title",
                "heading": .string(noFloors ? String(localized: "Bereiche") : floor.name),
                "icon": .string(floor.icon ?? floorDefaultIcon(floor)),
            ]
            return ["max_columns": 3, "type": "grid", "cards": .array([heading] + cards)]
        }
        return ["type": "sections", "max_columns": 3, "sections": .array(sections)]
    }

    /// `floorDefaultIcon`: by level, like the frontend.
    static func floorDefaultIcon(_ floor: HARegistry.Floor) -> String {
        switch floor.level {
        case 0: return "mdi:home-floor-0"
        case 1: return "mdi:home-floor-1"
        case 2: return "mdi:home-floor-2"
        case 3: return "mdi:home-floor-3"
        case -1: return "mdi:home-floor-negative-1"
        default: return "mdi:home"
        }
    }

    /// `getAreaEntityIds`: registry entities whose own or device area is the area.
    public static func areaEntityIDs(_ areaID: String, excluding hidden: Set<String>, context: StrategyContext) -> [String] {
        context.registry.entities.keys.sorted().filter { !hidden.contains($0) && context.areaID(of: $0) == areaID }
    }

    /// `getAreaControlEntities` for one control (`AREA_CONTROLS_BUTTONS` filter plus no entity category).
    public static func areaControlEntities(_ ids: [String], control: String, context: StrategyContext) -> [String] {
        let filter = control.hasPrefix("cover-")
            ? EntityFilter(domains: ["cover"], deviceClasses: [String(control.dropFirst(6))], entityCategories: ["none"])
            : EntityFilter(domains: [control], entityCategories: ["none"])
        return ids.filter { filter.matches($0, in: context) }
    }

    // MARK: - Area view

    static func areaView(_ options: JSONValue, context: StrategyContext) -> JSONValue {
        guard let areaID = options["area"]?.stringValue, let area = context.registry.areaDetails[areaID] else {
            return ["cards": [["type": "markdown", "content": .string(String(localized: "Bereich nicht gefunden"))]]]
        }
        var badges: [JSONValue] = []
        if let id = area.temperatureEntityID { badges.append(["entity": .string(id), "type": "entity", "color": "red"]) }
        if let id = area.humidityEntityID { badges.append(["entity": .string(id), "type": "entity", "color": "indigo"]) }

        let grouped = groupedEntities(areaID, display: options["groups_options"], context: context)
        var sections: [[String: JSONValue]] = []
        for group in ["lights", "covers", "climate", "media_players", "security", "actions", "others"] {
            guard let ids = grouped[group], !ids.isEmpty else { continue }
            let heading: JSONValue = ["type": "heading", "heading": .string(groupTitle(group)), "icon": .string(groupIcons[group] ?? "mdi:shape")]
            sections.append(["type": "grid", "cards": .array([heading] + ids.map { tileCard($0, includeFeature: true, context: context) })])
        }
        let maxColumns = min(max(sections.count, 2), 3)
        if sections.count == 1 { sections[0]["column_span"] = 2 }
        return ["type": "sections", "header": ["badges_position": "bottom"], "max_columns": .number(Double(maxColumns)),
                "sections": .array(sections.map(JSONValue.object)), "badges": .array(badges)]
    }

    /// `getAreaGroupedEntities`.
    static func groupedEntities(_ area: String, display: JSONValue?, context: StrategyContext) -> [String: [String]] {
        let filters: [String: [EntityFilter]] = [
            "lights": [.area(area, domains: ["light"])],
            "covers": [.area(area, domains: ["cover"]), .area(area, domains: ["binary_sensor"], deviceClasses: ["door", "garage_door", "window"])],
            "climate": [.area(area, domains: ["climate"]), .area(area, domains: ["humidifier"]), .area(area, domains: ["water_heater"]), .area(area, domains: ["fan"])],
            "media_players": [.area(area, domains: ["media_player"])],
            "security": [.area(area, domains: ["alarm_control_panel"]), .area(area, domains: ["lock"]), .area(area, domains: ["camera"])],
            "actions": [.area(area, domains: ["script", "scene"]), .area(area, domains: ["automation"])],
            "others": [
                .area(area, domains: ["vacuum"]), .area(area, domains: ["lawn_mower"]), .area(area, domains: ["valve"]),
                .area(area, domains: ["switch", "button", "input_boolean", "input_button"]),
                .area(area, domains: ["select", "number", "input_select", "input_number", "counter", "timer", "timer_list"]),
            ],
        ]
        let all = context.entityIDs
        var result: [String: [String]] = [:]
        for (group, groupFilters) in filters {
            // The frontend concatenates per filter (no de-duplication across filters).
            var ids = groupFilters.flatMap { filter in all.filter { filter.matches($0, in: context) } }
            let hidden = Set((display?[group]?["hidden"]?.arrayValue ?? []).compactMap(\.stringValue))
            if !hidden.isEmpty { ids = ids.filter { !hidden.contains($0) } }
            if let order = display?[group]?["order"]?.arrayValue?.compactMap(\.stringValue) { ids = orderSorted(ids, by: order) }
            result[group] = ids
        }
        return result
    }

    /// `computeAreaTileCardConfig`: a tile with the first fitting control feature; cameras as picture.
    static func tileCard(_ id: String, includeFeature: Bool, context: StrategyContext) -> JSONValue {
        if HAEntityID.domain(of: id) == "camera" {
            return ["type": "picture-entity", "entity": .string(id), "show_state": false, "show_name": false,
                    "grid_options": ["columns": 6, "rows": 2]]
        }
        var card: [String: JSONValue] = ["type": "tile", "entity": .string(id)]
        if includeFeature {
            let state = context.states[id]
            let feature = ["light-brightness", "cover-open-close", "target-temperature", "fan-speed", "alarm-modes", "lock-commands"]
                .first { CardFeatureSupport.supports($0, state) }
            if let feature { card["features"] = [["type": .string(feature)]] }
        }
        return .object(card)
    }
}
