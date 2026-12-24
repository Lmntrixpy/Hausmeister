import Foundation

/// The summaries of the `home-summary` card and the home dashboard (`home-summaries.ts`,
/// `hui-home-summary-card.ts`). The texts are the German frontend translations
/// (`ui.card.home-summary.*`).
public enum HomeSummary: String, CaseIterable, Sendable {
    case alerts, light, climate, security
    case mediaPlayers = "media_players"
    case maintenance, energy, persons

    public var label: String {
        switch self {
        case .alerts: "Alarme"
        case .light: "Beleuchtung"
        case .climate: "Raumklima"
        case .security: "Sicherheit"
        case .mediaPlayers: "Medien"
        case .maintenance: "Wartung"
        case .energy: "Energie"
        case .persons: "Personen"
        }
    }

    /// `HOME_SUMMARIES_ICONS`
    public var icon: String {
        switch self {
        case .alerts: "mdi:alarm-plus"
        case .light: "mdi:lamps"
        case .climate: "mdi:home-thermometer"
        case .security: "mdi:security"
        case .mediaPlayers: "mdi:multimedia"
        case .maintenance: "mdi:wrench"
        case .energy: "mdi:lightning-bolt"
        case .persons: "mdi:account-multiple"
        }
    }

    /// `HOME_SUMMARIES_COLORS` (HA colour names).
    public var color: String {
        switch self {
        case .alerts: "red"
        case .light, .energy: "amber"
        case .climate: "deep-orange"
        case .security: "blue-grey"
        case .mediaPlayers: "blue"
        case .maintenance: "grey"
        case .persons: "green"
        }
    }

    /// An entry of the card's `alert_entities` (`SecurityAlertEntityConfig`).
    public struct AlertEntity: Sendable, Equatable {
        public let entity: String
        /// `alert` or `warning`; nil uses the default for the entity.
        public let severity: String?

        public init(entity: String, severity: String? = nil) {
            self.entity = entity
            self.severity = severity
        }

        public static func list(_ json: JSONValue?) -> [AlertEntity] {
            (json?.arrayValue ?? []).compactMap { item in
                if let id = item.stringValue { return AlertEntity(entity: id) }
                guard let id = item["entity"]?.stringValue else { return nil }
                return AlertEntity(entity: id, severity: item["severity"]?.stringValue)
            }
        }
    }

    /// The entities and registry a summary is computed from.
    public struct Sources {
        public let entityIDs: [String]
        public let state: (String) -> HAEntityState?
        public let registry: HARegistry

        public init(entityIDs: [String], state: @escaping (String) -> HAEntityState?, registry: HARegistry) {
            self.entityIDs = entityIDs
            self.state = state
            self.registry = registry
        }
    }

    /// The secondary text of the card; nil when there is nothing to show (no sensors, no alerts).
    /// `energyUsed` is today's consumption in kWh (energy summary only).
    public func text(_ sources: Sources, alerts: [AlertEntity] = [], energyUsed: Double? = nil, locale: Locale = Locale(identifier: "de_DE")) -> String? {
        let states = sources.state
        func count(_ filters: [Filter], where predicate: (HAEntityState) -> Bool) -> (all: [String], matching: Int) {
            let ids = Self.find(filters, in: sources)
            return (ids, ids.filter { states($0).map(predicate) ?? false }.count)
        }
        switch self {
        case .light:
            let lights = Self.groupsWithoutListedMembers(Self.find(Self.lightFilters, in: sources), state: states)
            let on = lights.filter { states($0)?.state == "on" }.count
            return on > 0 ? "\(on) ein" : "Alle aus"
        case .climate:
            let values = sources.registry.areaDetails.values
                .compactMap(\.temperatureEntityID)
                .compactMap { states($0).flatMap { Double($0.state) } }
            guard let low = values.min(), let high = values.max() else { return nil }
            let format: (Double) -> String = { $0.formatted(.number.precision(.fractionLength(1)).locale(locale)) }
            return format(low) == format(high) ? "\(format(low))°" : "\(format(low)) - \(format(high))°"
        case .alerts:
            let active = alerts.filter { Self.isAlertActive(states($0.entity)) }.count
            return active > 0 ? "\(active) \(active == 1 ? "aktiver Alarm" : "aktive Alarme")" : nil
        case .security:
            let ids = Self.find(Self.securityFilters, in: sources)
            let locks = ids.filter { HAEntityID.domain(of: $0) == "lock" }
            let alarms = ids.filter { HAEntityID.domain(of: $0) == "alarm_control_panel" }
            let disarmed = alarms.filter { states($0)?.state == "disarmed" }.count
            let warnings = alerts.filter { alert in
                Self.severity(alert, state: states(alert.entity)) == "warning" && Self.isAlertActive(states(alert.entity))
            }.count
            let warningText = warnings > 0 ? "\(warnings) \(warnings == 1 ? "Warnung" : "Warnungen")" : nil
            if locks.isEmpty && alarms.isEmpty { return warningText }
            let unlocked = locks.filter { ["unlocked", "jammed", "open"].contains(states($0)?.state) }.count
            let status: String? = unlocked > 0 ? "\(unlocked) entriegelt"
                : disarmed > 0 ? "\(disarmed) deaktiviert"
                : warningText != nil ? nil : "Alles sicher"
            return [warningText, status].compactMap { $0 }.joined(separator: ", ")
        case .mediaPlayers:
            let playing = count([Filter(domains: ["media_player"], entityCategories: ["none"])]) { $0.state == "playing" }.matching
            return playing > 0 ? "\(playing) \(playing == 1 ? "Wiedergabe" : "Wiedergaben")" : "Keine Wiedergabe"
        case .maintenance:
            let ids = Self.find(Self.maintenanceFilters, in: sources)
            let low = Self.lowBattery(ids, sources: sources).count
            let problems = ids.filter { states($0)?.attributes["device_class"]?.stringValue == "problem" && states($0)?.state == "on" }.count
            let unavailable = ids.filter { states($0)?.state == "unavailable" }.count
            let parts = [
                low > 0 ? "\(low) \(low == 1 ? "niedriger Batteriestand" : "niedrige Batteriestände")" : nil,
                problems > 0 ? "\(problems) \(problems == 1 ? "Problem" : "Probleme")" : nil,
                unavailable > 0 ? "\(unavailable) \(unavailable == 1 ? "nicht verfügbares Gerät" : "nicht verfügbare Geräte")" : nil,
            ].compactMap { $0 }
            return parts.isEmpty ? "Alles in Ordnung" : parts.joined(separator: ", ")
        case .energy:
            return energyUsed.map { Self.consumptionShort($0, locale: locale) }
        case .persons:
            let home = count([Filter(domains: ["person"])]) { $0.state == "home" }.matching
            return home > 0 ? "\(home) \(home == 1 ? "Person" : "Personen") zuhause" : "Niemand zuhause"
        }
    }

    // MARK: Entity filters (`generateEntityFilter`)

    public struct Filter: Sendable {
        public var domains: Set<String>?
        public var deviceClasses: Set<String>?
        /// `none` matches entities without a category.
        public var entityCategories: Set<String>?

        public init(domains: Set<String>? = nil, deviceClasses: Set<String>? = nil, entityCategories: Set<String>? = nil) {
            self.domains = domains
            self.deviceClasses = deviceClasses
            self.entityCategories = entityCategories
        }

        func matches(_ entityID: String, state: HAEntityState, registry: HARegistry) -> Bool {
            if let domains, !domains.contains(HAEntityID.domain(of: entityID)) { return false }
            if let deviceClasses, !deviceClasses.contains(state.attributes["device_class"]?.stringValue ?? "none") { return false }
            let entry = registry.entities[entityID]
            if entry?.isHidden == true { return false }
            if let entityCategories, !entityCategories.contains(entry?.entityCategory ?? "none") { return false }
            return true
        }
    }

    static let lightFilters = [Filter(domains: ["light"], entityCategories: ["none"])]

    static let securityFilters: [Filter] = [
        Filter(domains: ["camera"], entityCategories: ["none"]),
        Filter(domains: ["alarm_control_panel"], entityCategories: ["none"]),
        Filter(domains: ["lock"], entityCategories: ["none"]),
        Filter(domains: ["cover"], deviceClasses: ["door", "garage", "gate", "window"], entityCategories: ["none"]),
        Filter(domains: ["binary_sensor"], deviceClasses: ["lock", "door", "window", "garage_door", "opening", "carbon_monoxide", "gas",
                                                            "glass_break", "moisture", "safety", "smoke", "tamper"], entityCategories: ["none"]),
        Filter(domains: ["binary_sensor"], deviceClasses: ["tamper"], entityCategories: ["diagnostic"]),
    ]

    static let maintenanceFilters: [Filter] = [
        Filter(domains: ["sensor"], deviceClasses: ["battery"]),
        Filter(domains: ["binary_sensor"], deviceClasses: ["battery", "problem"]),
    ]

    /// `findEntities`: matches in filter order, each entity once.
    static func find(_ filters: [Filter], in sources: Sources) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for filter in filters {
            for id in sources.entityIDs where !seen.contains(id) {
                guard let state = sources.state(id), filter.matches(id, state: state, registry: sources.registry) else { continue }
                seen.insert(id)
                result.append(id)
            }
        }
        return result
    }

    /// `filterGroupsWithListedMembers`: drops light groups whose members are listed too, so a
    /// group and its lights are not counted twice.
    static func groupsWithoutListedMembers(_ ids: [String], state: (String) -> HAEntityState?) -> [String] {
        var listed = Set(ids)
        func members(_ id: String) -> [String] {
            let attributes = state(id)?.attributes
            return (attributes?["group_entities"] ?? attributes?["entity_id"])?.arrayValue?.compactMap(\.stringValue) ?? []
        }
        func hasListedDescendant(_ id: String) -> Bool {
            var seen: Set<String> = [id]
            var queue = [id]
            while !queue.isEmpty {
                for member in members(queue.removeFirst()) where !seen.contains(member) {
                    if listed.contains(member) { return true }
                    seen.insert(member)
                    queue.append(member)
                }
            }
            return false
        }
        return ids.filter { id in
            guard hasListedDescendant(id) else { return true }
            listed.remove(id)
            return false
        }
    }

    /// Battery sensors at or below 20 % (not charging) and binary battery sensors that are on.
    static func lowBattery(_ ids: [String], sources: Sources) -> [String] {
        ids.filter { id in
            guard let state = sources.state(id) else { return false }
            if HAEntityID.domain(of: id) == "binary_sensor" {
                return state.state == "on" && state.attributes["device_class"]?.stringValue == "battery"
            }
            guard let value = Double(state.state), value <= 20 else { return false }
            guard let device = sources.registry.entities[id]?.deviceID else { return true }
            let charging = sources.registry.entities.values.first { entry in
                entry.deviceID == device && sources.state(entry.entityID)?.attributes["device_class"]?.stringValue == "battery_charging"
            }
            return charging.flatMap { sources.state($0.entityID)?.state } != "on"
        }
    }

    /// `isAlertActive` / `computeAlertActiveStates`.
    public static func isAlertActive(_ state: HAEntityState?) -> Bool {
        guard let state else { return false }
        switch HAEntityID.domain(of: state.entityID) {
        case "alarm_control_panel": return state.state == "triggered"
        case "cover": return state.state == "open"
        case "lock": return ["jammed", "unlocked", "open"].contains(state.state)
        default: return state.state == "on"
        }
    }

    /// `resolveSecurityAlertSeverity`: configured, else alarms and danger sensors are alerts.
    static func severity(_ alert: AlertEntity, state: HAEntityState?) -> String {
        if let severity = alert.severity { return severity }
        guard let state else { return "warning" }
        switch HAEntityID.domain(of: state.entityID) {
        case "alarm_control_panel": return "alert"
        case "binary_sensor":
            let danger: Set<String> = ["carbon_monoxide", "gas", "glass_break", "moisture", "safety", "smoke"]
            return danger.contains(state.attributes["device_class"]?.stringValue ?? "") ? "alert" : "warning"
        default: return "warning"
        }
    }

    /// `formatConsumptionShort` for kWh: smaller units below 1, larger from 1000.
    public static func consumptionShort(_ kWh: Double, locale: Locale = Locale(identifier: "de_DE")) -> String {
        let units = ["Wh", "kWh", "MWh", "GWh", "TWh"]
        var value = kWh
        var index = 1
        while abs(value) < 1 && index > 0 && value != 0 { value *= 1000; index -= 1 }
        while abs(value) >= 1000 && index < units.count - 1 { value /= 1000; index += 1 }
        let digits = abs(value) < 10 ? 2 : abs(value) < 100 ? 1 : 0
        return "\(value.formatted(.number.precision(.fractionLength(0...digits)).locale(locale))) \(units[index])"
    }
}
