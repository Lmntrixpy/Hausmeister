import Foundation

/// A Home Screen quick action (long press on the app icon): open a dashboard or run a
/// script / scene. Handled inside the app, never via the URL scheme, so other apps or
/// web pages cannot run anything through it.
public struct HAQuickAction: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case dashboard, run }

    public var kind: Kind
    /// Dashboard `url_path` or entity id.
    public var target: String

    public init(kind: Kind, target: String) {
        self.kind = kind
        self.target = target
    }

    public var id: String { "\(kind.rawValue):\(target)" }

    /// iOS shows at most four of an app's own quick actions.
    public static let limit = 4

    public static func storageKey(serverID: UUID) -> String { "Hausmeister.quickActions.\(serverID.uuidString)" }

    /// The actions to show: the chosen ones (still existing), or by default the first
    /// dashboards. `nil` stored means "never configured".
    public static func resolve(chosen: [HAQuickAction]?, catalog: HAWidgetCatalog) -> [HAQuickAction] {
        guard let chosen else {
            return catalog.dashboards.prefix(limit).map { HAQuickAction(kind: .dashboard, target: $0.id) }
        }
        return chosen.filter { action in
            switch action.kind {
            case .dashboard: catalog.dashboards.contains { $0.id == action.target }
            case .run: catalog.entities.isEmpty || catalog.entity(action.target) != nil
            }
        }
        .prefix(limit).map { $0 }
    }

    public func title(in catalog: HAWidgetCatalog) -> String {
        switch kind {
        case .dashboard: catalog.dashboards.first { $0.id == target }?.title ?? target
        case .run: catalog.entity(target)?.name ?? target
        }
    }

    public func symbol(in catalog: HAWidgetCatalog) -> String {
        switch kind {
        case .dashboard:
            catalog.dashboards.first { $0.id == target }?.icon.flatMap(EntityIcon.mdi) ?? "rectangle.grid.2x2"
        case .run:
            EntityIcon.symbol(icon: catalog.entity(target)?.icon, state: nil, entityID: target)
        }
    }

    public static func load(serverID: UUID, defaults: UserDefaults = .standard) -> [HAQuickAction]? {
        guard let data = defaults.data(forKey: storageKey(serverID: serverID)) else { return nil }
        return try? JSONDecoder().decode([HAQuickAction].self, from: data)
    }

    public static func save(_ actions: [HAQuickAction]?, serverID: UUID, defaults: UserDefaults = .standard) {
        let key = storageKey(serverID: serverID)
        guard let actions, let data = try? JSONEncoder().encode(actions) else { defaults.removeObject(forKey: key); return }
        defaults.set(data, forKey: key)
    }
}

/// One item for the system search (Spotlight): entities and dashboards from the catalogue.
public struct HASpotlightEntry: Equatable, Sendable {
    public enum Domain: String, Sendable { case entities, dashboards }

    /// The deep link that opens the result.
    public let identifier: String
    public let domain: Domain
    public let title: String
    public let subtitle: String
    public let keywords: [String]
    public let symbol: String

    public static let storageKey = "Hausmeister.spotlight"

    /// Domains worth finding by name; technical ones (updates, zones, …) are left out.
    public static let indexedDomains: Set<String> = [
        "light", "switch", "input_boolean", "fan", "cover", "valve", "lock", "climate", "water_heater",
        "humidifier", "media_player", "vacuum", "camera", "scene", "script", "automation", "button",
        "input_button", "sensor", "binary_sensor", "person", "alarm_control_panel", "siren", "number",
        "input_number", "select", "input_select", "weather", "lawn_mower", "todo", "calendar",
    ]

    /// - Parameters:
    ///   - home: the home the catalogue belongs to, for the links.
    ///   - homeName: shown with each result; only needed when there are several homes.
    public static func entries(from catalog: HAWidgetCatalog, home: UUID? = nil, homeName: String? = nil) -> [HASpotlightEntry] {
        let entities = catalog.entities
            .filter { indexedDomains.contains($0.domain) }
            .map { entity in
                HASpotlightEntry(
                    identifier: HADeepLink.entity(entity.id).url(home: home).absoluteString,
                    domain: .entities,
                    title: entity.name,
                    subtitle: [homeName, entity.area, entity.id].compactMap { $0 }.joined(separator: " · "),
                    keywords: [entity.id, entity.domain, entity.area, homeName].compactMap { $0 },
                    symbol: EntityIcon.symbol(icon: entity.icon, state: nil, entityID: entity.id)
                )
            }
        let dashboards = catalog.dashboards.map { dashboard in
            HASpotlightEntry(
                identifier: HADeepLink.dashboard(dashboard.id, view: nil).url(home: home).absoluteString,
                domain: .dashboards,
                title: dashboard.title,
                subtitle: ["Dashboard", homeName].compactMap { $0 }.joined(separator: " · "),
                keywords: ["Dashboard", dashboard.id],
                symbol: dashboard.icon.flatMap(EntityIcon.mdi) ?? "rectangle.grid.2x2"
            )
        }
        return dashboards + entities
    }
}
