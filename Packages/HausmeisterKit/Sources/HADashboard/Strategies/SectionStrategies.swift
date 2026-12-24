import Foundation
import HACore

/// Ports of the frontend's section strategies `device` and `entities`
/// (src/panels/lovelace/strategies/{device,entities}). `common-controls` lives in `HomeStrategy`.
enum SectionStrategies {
    static let deviceCategories = ["control", "sensor", "event", "config", "diagnostic"]
    static let sensorDomains: Set<String> = ["sensor", "binary_sensor", "calendar", "camera", "device_tracker", "image", "weather"]
    static let assistDomains: Set<String> = ["assist_satellite", "conversation", "stt", "tts"]

    static func categoryName(_ category: String) -> String {
        switch category {
        case "control": String(localized: "Steuerung")
        case "sensor": String(localized: "Sensoren")
        case "event": String(localized: "Ereignisse")
        case "config": String(localized: "Konfiguration")
        case "diagnostic": String(localized: "Diagnose")
        default: category
        }
    }

    /// `computeDeviceEntityCategory`.
    static func deviceCategory(_ entity: HARegistry.Entity) -> String {
        let domain = HAEntityID.domain(of: entity.entityID)
        if assistDomains.contains(domain) { return "assist" }
        if domain == "event" || domain == "notify" { return domain }
        if let category = entity.entityCategory { return category }
        return sensorDomains.contains(domain) ? "sensor" : "control"
    }

    static func markdown(_ text: String) -> JSONValue { ["type": "markdown", "content": .string(text)] }

    // MARK: - device

    static func device(_ options: JSONValue, context: StrategyContext) -> JSONValue {
        var cards: [JSONValue] = []
        guard let deviceID = options["device_id"]?.stringValue, let device = context.registry.devices[deviceID] else {
            let text = options["device_id"] == nil ? String(localized: "Wähle ein Gerät aus, um dessen Entitäten anzuzeigen.") : String(localized: "Dieses Gerät gibt es nicht mehr.")
            return ["type": "grid", "cards": [markdown(text)]]
        }
        let heading = options["heading"]?.stringValue ?? "device"
        let categories = (options["categories"]?.arrayValue?.compactMap(\.stringValue)) ?? ["control", "sensor"]
        let excluded = Set((options["exclude_entities"]?.arrayValue ?? []).compactMap(\.stringValue))
        let entries = context.registry.entities.values
            .filter { $0.deviceID == deviceID && !$0.isHidden && !excluded.contains($0.entityID) }
            .sorted { stringCompare(context.name($0.entityID), context.name($1.entityID)) }
        let battery: HARegistry.Entity? = heading == "none" ? nil : entries
            .filter { ["sensor", "binary_sensor"].contains(HAEntityID.domain(of: $0.entityID))
                && context.states[$0.entityID]?.attributes["device_class"]?.stringValue == "battery" }
            .min { HAEntityID.domain(of: $0.entityID) == "sensor" && HAEntityID.domain(of: $1.entityID) != "sensor" }
        if heading != "none" {
            var parts: [String] = []
            if heading == "area", let area = device.areaID.flatMap({ context.registry.areaDetails[$0] }) { parts.append(area.name) }
            parts.append(device.isUnnamed ? String(localized: "Unbenanntes Gerät") : device.name)
            cards.append(["type": "heading", "heading": .string(parts.joined(separator: " · ")),
                          "tap_action": context.isAdmin ? ["action": "navigate", "navigation_path": .string("/config/devices/device/\(deviceID)")] : ["action": "none"],
                          "badges": .array(battery.map { [["type": "entity", "entity": .string($0.entityID), "tap_action": ["action": "more-info"]]] } ?? [])])
        }
        var byCategory: [String: [String]] = [:]
        for entry in entries where entry.entityID != battery?.entityID {
            let category = deviceCategory(entry)
            guard categories.contains(category) else { continue }
            byCategory[category, default: []].append(entry.entityID)
        }
        let shown = deviceCategories.filter { byCategory[$0] != nil }
        let showNames = options["group_by_category"]?.boolValue == true && shown.count > 1
        if options["display"]?.stringValue == "list" {
            guard !shown.isEmpty else { return ["type": "grid", "cards": .array(cards)] }
            let rows: [JSONValue] = shown.flatMap { category -> [JSONValue] in
                (showNames ? [["type": "section", "label": .string(categoryName(category))]] : [])
                    + byCategory[category]!.map { ["entity": .string($0), "name": ["type": "entity"]] }
            }
            cards.append(["type": "entities", "entities": .array(rows)])
            return ["type": "grid", "cards": .array(cards)]
        }
        for category in shown {
            if showNames { cards.append(["type": "heading", "heading_style": "subtitle", "heading": .string(categoryName(category))]) }
            cards += byCategory[category]!.map { ["type": "tile", "entity": .string($0), "name": ["type": "entity"]] }
        }
        return ["type": "grid", "cards": .array(cards)]
    }

    // MARK: - entities

    static func list(_ value: JSONValue?) -> [String] {
        if let string = value?.stringValue { return [string] }
        return value?.arrayValue?.compactMap(\.stringValue) ?? []
    }

    /// `resolveEntityIDs` for a service target: entities, devices (with child devices), areas,
    /// floors and labels, minus `exclude`.
    static func resolveTarget(_ target: JSONValue, context: StrategyContext) -> [String] {
        func included(_ target: JSONValue) -> [String] {
            var entities = Set(list(target["entity_id"]))
            var devices = Set(list(target["device_id"]))
            var areas = Set(list(target["area_id"]))
            let labels = Set(list(target["label_id"]))
            for id in list(target["floor_id"]) {
                areas.formUnion(context.registry.areaDetails.values.filter { $0.floorID == id }.map(\.id))
            }
            if !labels.isEmpty {
                entities.formUnion(context.registry.entities.values.filter { !labels.isDisjoint(with: $0.labels) }.map(\.entityID))
            }
            for area in areas {
                for (id, device) in context.registry.devices where device.areaID == area { devices.insert(id) }
                for entry in context.registry.entities.values where entry.areaID == area { entities.insert(entry.entityID) }
            }
            for entry in context.registry.entities.values {
                guard let device = entry.deviceID, devices.contains(device) else { continue }
                // Entities assigned to another area are not taken along through their device's area.
                if let area = entry.areaID, !areas.isEmpty, !areas.contains(area), !list(target["device_id"]).contains(device) { continue }
                entities.insert(entry.entityID)
            }
            return entities.filter { context.states[$0] != nil }.sorted()
        }
        let result = included(target)
        guard let exclude = target["exclude"] else { return result }
        let excluded = Set(included(exclude))
        return result.filter { !excluded.contains($0) }
    }

    /// `entityTypeFilterFunc`: `domain` or `domain/device_class` keys (`none` = without class).
    static func matchesType(_ id: String, types: [String], context: StrategyContext) -> Bool {
        let domain = HAEntityID.domain(of: id)
        if types.contains(domain) { return true }
        let deviceClass = context.states[id]?.attributes["device_class"]?.stringValue ?? "none"
        return types.contains("\(domain)/\(deviceClass)")
    }

    static func typeName(_ key: String, context: StrategyContext) -> String {
        let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
        let domainName = context.translations.domainName(parts[0])
        guard parts.count == 2 else { return domainName }
        if parts[1] == "none" { return "\(domainName) · \(String(localized: "Kein Typ"))" }
        return context.translations.string("component.\(parts[0]).entity_component.\(parts[1]).name") ?? parts[1]
    }

    static func entities(_ options: JSONValue, context: StrategyContext) -> JSONValue {
        var cards: [JSONValue] = []
        if let title = options["title"]?.stringValue { cards.append(["type": "heading", "heading": .string(title)]) }
        let types = list(options["entity_types"])
        let target = options["target"]
        let hasTargets = ["entity_id", "device_id", "area_id", "floor_id", "label_id"].contains { !list(target?[$0]).isEmpty }
        guard let target, hasTargets, !types.isEmpty else {
            return ["type": "grid", "cards": .array(cards + [markdown(String(localized: "Wähle mindestens einen Typ und ein Ziel aus."))])]
        }
        let explicit = Set(list(target["entity_id"]))
        let labels = Set(list(target["label_id"]))
        let includeAll = options["include_config_and_diagnostic"]?.boolValue == true
        let shown = resolveTarget(target, context: context)
            .filter { matchesType($0, types: types, context: context) }
            .filter { id in
                if explicit.contains(id) { return true }
                guard let entry = context.registry.entities[id] else { return true }
                if entry.isHidden { return false }
                if includeAll { return true }
                return !labels.isDisjoint(with: entry.labels) || entry.entityCategory == nil
            }
            .sorted { stringCompare(context.name($0), context.name($1)) }
        guard !shown.isEmpty else {
            return ["type": "grid", "cards": .array(cards + [markdown(String(localized: "Keine Entitäten passen zu diesem Abschnitt."))])]
        }
        var groups: [(String?, [String])] = [(nil, shown)]
        switch options["group_by"]?.stringValue ?? "none" {
        case "type":
            var byType: [String: [String]] = [:]
            for id in shown {
                let domain = HAEntityID.domain(of: id)
                let key = types.contains(domain) ? domain
                    : "\(domain)/\(context.states[id]?.attributes["device_class"]?.stringValue ?? "none")"
                byType[key, default: []].append(id)
            }
            groups = types.filter { byType[$0] != nil }.map { (typeName($0, context: context), byType[$0]!) }
        case let place where place == "area" || place == "floor":
            let hierarchy = PanelStrategies.hierarchy(context)
            let ordered = place == "area" ? hierarchy.floors.flatMap { $0.1 } + hierarchy.unassignedAreas : hierarchy.floors.map { $0.floor.id }
            var byGroup: [String: [String]] = [:]
            var ungrouped: [String] = []
            for id in shown {
                let group = place == "area" ? context.areaID(of: id) : context.floorID(of: id)
                if let group, ordered.contains(group) { byGroup[group, default: []].append(id) } else { ungrouped.append(id) }
            }
            groups = ordered.filter { byGroup[$0] != nil }.map { id in
                (place == "area" ? context.registry.areaDetails[id]?.name : context.registry.floors.first { $0.id == id }?.name, byGroup[id]!)
            }
            if !ungrouped.isEmpty { groups.append((String(localized: "Andere"), ungrouped)) }
        default: break
        }
        let name = options["name"]
        for (title, ids) in groups {
            if groups.count > 1, let title { cards.append(["type": "heading", "heading_style": "subtitle", "heading": .string(title)]) }
            cards += ids.map { id in
                var tile: [String: JSONValue] = ["type": "tile", "entity": .string(id)]
                if let name { tile["name"] = name }
                return .object(tile)
            }
        }
        return ["type": "grid", "cards": .array(cards)]
    }
}
