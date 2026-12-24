import Foundation
import HACore

/// Port of the frontend's `original-states` strategy and `generateDefaultViewConfig`
/// (src/panels/lovelace/common/generate-lovelace-config.ts): the auto-generated default
/// dashboard with one card per area, group, domain and area-less device.
enum OriginalStatesStrategy {
    static let hiddenDomains: Set<String> = [
        "ai_task", "automation", "configurator", "device_tracker", "event", "geo_location", "notify",
        "persistent_notification", "script", "sun", "tag", "todo", "zone",
        "assist_satellite", "conversation", "stt", "tts",
    ]
    static let hiddenPlatforms: Set<String> = ["backup", "mobile_app"]
    static let helperDomains = ["input_boolean", "input_button", "input_text", "input_number", "input_datetime",
                                "input_select", "counter", "timer", "schedule"]
    static let sensorDomains: Set<String> = ["sensor", "binary_sensor", "calendar", "camera", "device_tracker", "image", "weather"]

    static func dashboard(_ options: JSONValue) -> JSONValue {
        ["views": [["strategy": options]]]
    }

    static func view(_ options: JSONValue, context: StrategyContext) async -> JSONValue {
        if context.isNotRunning { return ["cards": [["type": "starting"]]] }
        if context.isRecoveryMode { return ["cards": [["type": "recovery-mode"]]] }
        let energy = context.isComponentLoaded("energy") ? await context.loader?.energyPreferences() : nil
        var view = defaultView(context: context, energy: energy,
                               areas: options["areas"], hideEntitiesWithoutArea: options["hide_entities_without_area"]?.boolValue == true,
                               hideEnergy: options["hide_energy"]?.boolValue == true)
        var cards = view["cards"]?.arrayValue ?? []
        if context.states.keys.contains(where: { HAEntityID.domain(of: $0) == "geo_location" }) {
            cards.append(["type": "map", "geo_location_sources": ["all"]])
        }
        if cards.isEmpty {
            var empty: [String: JSONValue] = [
                "type": "empty-state", "icon": "mdi:home-assistant", "content_only": true,
                "title": .string(String(localized: "Willkommen zuhause")),
                "content": .string(String(localized: "Auf dieser Seite kannst du deine Geräte steuern, allerdings scheinst du noch keine Geräte eingerichtet zu haben.")),
            ]
            if context.isAdmin {
                empty["buttons"] = [[
                    "text": .string(String(localized: "Zur Integrationen-Seite gehen")), "appearance": "filled", "variant": "brand",
                    "tap_action": ["action": "navigate", "navigation_path": "/config/integrations/dashboard"],
                ]]
            }
            return ["type": "panel", "cards": [.object(empty)]]
        }
        view["cards"] = .array(cards)
        return .object(view.mapValues { $0 })
    }

    // MARK: - generateDefaultViewConfig

    static func defaultView(context: StrategyContext, energy: EnergyPreferences?, areas areasPrefs: JSONValue?,
                            hideEntitiesWithoutArea: Bool, hideEnergy: Bool) -> [String: JSONValue] {
        let states = defaultViewStates(context)
        var groupOrders: [String: Double] = [:]
        for id in states { if let order = context.states[id]?.attributes["order"]?.doubleValue { groupOrders[id] = order } }

        var split = splitByAreaDevice(states, context: context)
        for hidden in (areasPrefs?["hidden"]?.arrayValue ?? []).compactMap(\.stringValue) { split.areas[hidden] = nil }
        if hideEntitiesWithoutArea {
            split.devices = [:]
            split.other = []
        }

        let groups = split.other.filter { HAEntityID.domain(of: $0) == "group" }
            .sorted { (groupOrders[$0] ?? .nan) < (groupOrders[$1] ?? .nan) }
        let ungrouped = split.other.filter { HAEntityID.domain(of: $0) != "group" }

        var groupCards: [JSONValue] = []
        for group in groups {
            let members = (context.states[group]?.attributes["entity_id"]?.arrayValue ?? []).compactMap(\.stringValue)
            groupCards += computeCards(members, options: [
                "title": .string(context.name(group)),
                "show_header_toggle": .bool(context.states[group]?.attributes["control"]?.stringValue != "hidden"),
            ], context: context)
        }

        var config = generateView(path: "default_view", title: "Home", entities: ungrouped, context: context)

        var areaIDs = context.registry.areaOrder
        if let order = areasPrefs?["order"]?.arrayValue?.compactMap(\.stringValue) { areaIDs = orderSorted(areaIDs, by: order) }
        var areaCards: [JSONValue] = []
        for areaID in areaIDs {
            guard let entities = split.areas[areaID], let area = context.registry.areaDetails[areaID] else { continue }
            areaCards += computeCards(entities, options: ["title": .string(area.name)], context: context)
        }

        var deviceCards: [JSONValue] = []
        let devices = split.devices.keys.sorted { stringCompare(context.registry.devices[$0]?.name ?? "", context.registry.devices[$1]?.name ?? "") }
        for deviceID in devices {
            guard let device = context.registry.devices[deviceID], let entities = split.devices[deviceID] else { continue }
            let title = device.isUnnamed
                ? (device.entryType == "service" ? String(localized: "Unbenannter Dienst") : String(localized: "Unbenanntes Gerät"))
                : device.name
            deviceCards += computeCards(entities, options: ["title": .string(title)], entityName: ["type": "entity"], context: context)
        }

        var energyCard: JSONValue?
        if let energy, !hideEnergy, energy.sources.contains(where: { $0.type == .grid && $0.statEnergyFrom != nil }) {
            energyCard = ["title": .string(String(localized: "Energieverteilung heute")), "type": "energy-distribution", "link_dashboard": true]
        }

        let cards = (config["cards"]?.arrayValue ?? [])
        config["cards"] = .array(areaCards + groupCards + (energyCard.map { [$0] } ?? []) + cards + deviceCards)
        return config
    }

    /// `computeDefaultViewStates`: no hidden domains, categorised, hidden or backup / mobile_app entities.
    static func defaultViewStates(_ context: StrategyContext) -> [String] {
        context.entityIDs.filter { id in
            if hiddenDomains.contains(HAEntityID.domain(of: id)) { return false }
            guard let entry = context.registry.entities[id] else { return true }
            if entry.entityCategory != nil || entry.isHidden { return false }
            if let platform = entry.platform, hiddenPlatforms.contains(platform) { return false }
            return true
        }
    }

    struct Split {
        var areas: [String: [String]] = [:]
        var devices: [String: [String]] = [:]
        var other: [String] = []
    }

    /// `splitByAreaDevice`: area (own or device's) first, then area-less devices with more than
    /// one entity; everything else stays ungrouped.
    static func splitByAreaDevice(_ ids: [String], context: StrategyContext) -> Split {
        var split = Split()
        var remaining = Set(ids)
        for id in ids {
            guard let entry = context.registry.entities[id] else { continue }
            if let area = context.areaID(of: id) {
                split.areas[area, default: []].append(id)
                remaining.remove(id)
            } else if let device = entry.deviceID, context.registry.devices[device] != nil {
                split.devices[device, default: []].append(id)
                remaining.remove(id)
            }
        }
        for (device, entities) in split.devices where entities.count == 1 {
            remaining.insert(entities[0])
            split.devices[device] = nil
        }
        split.other = ids.filter(remaining.contains)
        return split
    }

    // MARK: - generateViewConfig

    static func generateView(path: String, title: String, entities: [String], context: StrategyContext) -> [String: JSONValue] {
        var byDomain: [String: [String]] = [:]
        for id in entities { byDomain[HAEntityID.domain(of: id), default: []].append(id) }

        var cards: [JSONValue] = []
        if let persons = byDomain.removeValue(forKey: "person") {
            if persons.count == 1 {
                cards.append(["type": "entities", "entities": .array(persons.map(JSONValue.string))])
            } else {
                // The frontend draws initials as an SVG when a person has no picture; a tile
                // with the person icon shows the same information natively.
                let personCards: [JSONValue] = persons.map { id in
                    if context.states[id]?.attributes["entity_picture"]?.stringValue != nil {
                        return ["type": "picture-entity", "entity": .string(id), "aspect_ratio": "1", "show_name": false]
                    }
                    return ["type": "tile", "entity": .string(id), "vertical": true]
                }
                cards.append(["type": "grid", "square": true, "columns": 3, "cards": .array(personCards)])
            }
        }

        var helpers: [String] = []
        for domain in helperDomains { if let ids = byDomain.removeValue(forKey: domain) { helpers += ids } }
        var titles: [String: String] = [:]
        for domain in byDomain.keys { titles[domain] = context.translations.domainName(domain) }
        if !helpers.isEmpty {
            byDomain["_helpers"] = helpers
            titles["_helpers"] = String(localized: "Helfer")
        }
        for domain in byDomain.keys.sorted(by: { stringCompare(titles[$0] ?? $0, titles[$1] ?? $1) }) {
            let sorted = (byDomain[domain] ?? []).sorted { stringCompare(context.name($0), context.name($1)) }
            cards += computeCards(sorted, options: ["title": .string(titles[domain] ?? domain)], context: context)
        }
        return ["path": .string(path), "title": .string(title), "cards": .array(cards)]
    }

    // MARK: - computeCards

    static func computeCards(_ ids: [String], options: [String: JSONValue], entityName: JSONValue? = nil,
                             renderFooter: Bool = true, context: StrategyContext) -> [JSONValue] {
        var cards: [JSONValue] = []
        var rows: [(id: String, json: JSONValue)] = []
        var footer: [JSONValue] = []
        for id in ids {
            let domain = HAEntityID.domain(of: id)
            switch domain {
            case "alarm_control_panel": cards.append(["type": "alarm-panel", "entity": .string(id)])
            case "camera": cards.append(["type": "picture-entity", "entity": .string(id)])
            case "image": cards.append(["type": "picture", "image_entity": .string(id)])
            case "climate":
                var card: [String: JSONValue] = ["type": "thermostat", "entity": .string(id)]
                let modes = context.states[id]?.attributes["hvac_modes"]?.arrayValue ?? []
                if modes.count > 1 { card["features"] = [["type": "climate-hvac-modes", "hvac_modes": .array(modes)]] }
                cards.append(.object(card))
            case "humidifier": cards.append(["type": "humidifier", "entity": .string(id), "features": [["type": "humidifier-toggle"]]])
            case "media_player": cards.append(["type": "media-control", "entity": .string(id)])
            case "plant": cards.append(["type": "plant-status", "entity": .string(id)])
            case "weather": cards.append(["type": "weather-forecast", "entity": .string(id), "show_forecast": false])
            case "scene", "script" where renderFooter:
                footer.append(["entity": .string(id), "show_icon": true, "show_name": true])
            default:
                rows.append((id, entityName.map { ["entity": .string(id), "name": $0] } ?? .string(id)))
            }
        }
        rows.sort { a, b in
            let sa = sensorDomains.contains(HAEntityID.domain(of: a.id)), sb = sensorDomains.contains(HAEntityID.domain(of: b.id))
            if sa != sb { return !sa }
            return stringCompare(context.name(a.id), context.name(b.id))
        }
        if rows.isEmpty, !footer.isEmpty {
            return computeCards(ids, options: options, entityName: entityName, renderFooter: false, context: context)
        }
        if !rows.isEmpty || !footer.isEmpty {
            var card: [String: JSONValue] = ["type": "entities", "entities": .array(rows.map(\.json))]
            card.merge(options) { _, new in new }
            if !footer.isEmpty { card["footer"] = ["type": "buttons", "entities": .array(footer)] }
            cards.insert(.object(card), at: 0)
        }
        if cards.count < 2 { return cards }
        return [["type": "grid", "square": false, "columns": 1, "cards": .array(cards)]]
    }
}
