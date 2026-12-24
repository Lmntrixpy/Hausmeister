import AppIntents
import Foundation
import HACore
import HADashboard

// Home Assistant entities as App Entities, one type per picker so Shortcuts, widget and
// control configuration only offer what fits (as the official app does). Names, icons and
// areas come from the catalogue the app writes; ids that are no longer in it still
// resolve (named by their id), so configured widgets keep working.

nonisolated protocol HACatalogAppEntity: AppEntity where ID == String {
    static var domains: Set<String>? { get }
    init(id: String, name: String, icon: String?, area: String?)
}

nonisolated extension HACatalogAppEntity {
    init(_ entity: HAWidgetCatalog.Entity) {
        self.init(id: entity.id, name: entity.name, icon: entity.icon, area: entity.area)
    }

    static func resolve(_ ids: [String]) async -> [Self] {
        let known = Dictionary(await IntentBackend.entities(domains: domains).map { ($0.id, $0) }) { a, _ in a }
        return ids.map { id in known[id].map(Self.init) ?? Self(id: id, name: id, icon: nil, area: nil) }
    }

    static func suggested() async -> [Self] {
        await IntentBackend.entities(domains: domains).map(Self.init)
    }

    static func matching(_ text: String) async -> [Self] {
        let needle = text.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return await suggested() }
        return await IntentBackend.entities(domains: domains)
            .filter { $0.name.localizedStandardContains(needle) || $0.id.localizedStandardContains(needle)
                || ($0.area?.localizedStandardContains(needle) ?? false) }
            .map(Self.init)
    }

    static func representation(name: String, id: String, icon: String?, area: String?) -> DisplayRepresentation {
        DisplayRepresentation(
            title: "\(name)",
            subtitle: area.map { "\($0)" } ?? "\(id)",
            image: .init(systemName: EntityIcon.symbol(icon: icon, state: nil, entityID: id))
        )
    }
}

/// Any entity (state queries, entity widgets, open details).
nonisolated struct HAEntityAppEntity: HACatalogAppEntity {
    static let domains: Set<String>? = nil
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Entität"
    static let defaultQuery = HAEntityQuery()

    let id: String
    let name: String
    let icon: String?
    let area: String?

    var displayRepresentation: DisplayRepresentation { Self.representation(name: name, id: id, icon: icon, area: area) }
}

nonisolated struct HAEntityQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [HAEntityAppEntity] { await HAEntityAppEntity.resolve(identifiers) }
    func entities(matching string: String) async throws -> [HAEntityAppEntity] { await HAEntityAppEntity.matching(string) }
    func suggestedEntities() async throws -> [HAEntityAppEntity] { await HAEntityAppEntity.suggested() }
}

/// Entities that can be switched on and off.
nonisolated struct SwitchableAppEntity: HACatalogAppEntity {
    static let domains: Set<String>? = IntentActions.switchableDomains
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Schaltbares Gerät"
    static let defaultQuery = SwitchableQuery()

    let id: String
    let name: String
    let icon: String?
    let area: String?

    var displayRepresentation: DisplayRepresentation { Self.representation(name: name, id: id, icon: icon, area: area) }
}

nonisolated struct SwitchableQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [SwitchableAppEntity] { await SwitchableAppEntity.resolve(identifiers) }
    func entities(matching string: String) async throws -> [SwitchableAppEntity] { await SwitchableAppEntity.matching(string) }
    func suggestedEntities() async throws -> [SwitchableAppEntity] { await SwitchableAppEntity.suggested() }
}

/// Lights (brightness, light control).
nonisolated struct LightAppEntity: HACatalogAppEntity {
    static let domains: Set<String>? = ["light"]
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Licht"
    static let defaultQuery = LightQuery()

    let id: String
    let name: String
    let icon: String?
    let area: String?

    var displayRepresentation: DisplayRepresentation { Self.representation(name: name, id: id, icon: icon, area: area) }
}

nonisolated struct LightQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [LightAppEntity] { await LightAppEntity.resolve(identifiers) }
    func entities(matching string: String) async throws -> [LightAppEntity] { await LightAppEntity.matching(string) }
    func suggestedEntities() async throws -> [LightAppEntity] { await LightAppEntity.suggested() }
}

/// Switches and helper toggles (switch control).
nonisolated struct SwitchAppEntity: HACatalogAppEntity {
    static let domains: Set<String>? = ["switch", "input_boolean"]
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Schalter"
    static let defaultQuery = SwitchQuery()

    let id: String
    let name: String
    let icon: String?
    let area: String?

    var displayRepresentation: DisplayRepresentation { Self.representation(name: name, id: id, icon: icon, area: area) }
}

nonisolated struct SwitchQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [SwitchAppEntity] { await SwitchAppEntity.resolve(identifiers) }
    func entities(matching string: String) async throws -> [SwitchAppEntity] { await SwitchAppEntity.matching(string) }
    func suggestedEntities() async throws -> [SwitchAppEntity] { await SwitchAppEntity.suggested() }
}

/// Fans (fan control).
nonisolated struct FanAppEntity: HACatalogAppEntity {
    static let domains: Set<String>? = ["fan"]
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Ventilator"
    static let defaultQuery = FanQuery()

    let id: String
    let name: String
    let icon: String?
    let area: String?

    var displayRepresentation: DisplayRepresentation { Self.representation(name: name, id: id, icon: icon, area: area) }
}

nonisolated struct FanQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [FanAppEntity] { await FanAppEntity.resolve(identifiers) }
    func entities(matching string: String) async throws -> [FanAppEntity] { await FanAppEntity.matching(string) }
    func suggestedEntities() async throws -> [FanAppEntity] { await FanAppEntity.suggested() }
}

/// Covers and valves (open / close / stop).
nonisolated struct CoverAppEntity: HACatalogAppEntity {
    static let domains: Set<String>? = ["cover", "valve"]
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Abdeckung"
    static let defaultQuery = CoverQuery()

    let id: String
    let name: String
    let icon: String?
    let area: String?

    var displayRepresentation: DisplayRepresentation { Self.representation(name: name, id: id, icon: icon, area: area) }
}

nonisolated struct CoverQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [CoverAppEntity] { await CoverAppEntity.resolve(identifiers) }
    func entities(matching string: String) async throws -> [CoverAppEntity] { await CoverAppEntity.matching(string) }
    func suggestedEntities() async throws -> [CoverAppEntity] { await CoverAppEntity.suggested() }
}

/// Locks.
nonisolated struct LockAppEntity: HACatalogAppEntity {
    static let domains: Set<String>? = ["lock"]
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Schloss"
    static let defaultQuery = LockQuery()

    let id: String
    let name: String
    let icon: String?
    let area: String?

    var displayRepresentation: DisplayRepresentation { Self.representation(name: name, id: id, icon: icon, area: area) }
}

nonisolated struct LockQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [LockAppEntity] { await LockAppEntity.resolve(identifiers) }
    func entities(matching string: String) async throws -> [LockAppEntity] { await LockAppEntity.matching(string) }
    func suggestedEntities() async throws -> [LockAppEntity] { await LockAppEntity.suggested() }
}

/// Thermostats and water heaters (target temperature).
nonisolated struct ClimateAppEntity: HACatalogAppEntity {
    static let domains: Set<String>? = ["climate", "water_heater"]
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Thermostat"
    static let defaultQuery = ClimateQuery()

    let id: String
    let name: String
    let icon: String?
    let area: String?

    var displayRepresentation: DisplayRepresentation { Self.representation(name: name, id: id, icon: icon, area: area) }
}

nonisolated struct ClimateQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [ClimateAppEntity] { await ClimateAppEntity.resolve(identifiers) }
    func entities(matching string: String) async throws -> [ClimateAppEntity] { await ClimateAppEntity.matching(string) }
    func suggestedEntities() async throws -> [ClimateAppEntity] { await ClimateAppEntity.suggested() }
}

/// Scripts, scenes, automations and buttons (run).
nonisolated struct RunnableAppEntity: HACatalogAppEntity {
    static let domains: Set<String>? = IntentActions.runnableDomains
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Skript, Szene oder Automation"
    static let defaultQuery = RunnableQuery()

    let id: String
    let name: String
    let icon: String?
    let area: String?

    var displayRepresentation: DisplayRepresentation { Self.representation(name: name, id: id, icon: icon, area: area) }
}

nonisolated struct RunnableQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [RunnableAppEntity] { await RunnableAppEntity.resolve(identifiers) }
    func entities(matching string: String) async throws -> [RunnableAppEntity] { await RunnableAppEntity.matching(string) }
    func suggestedEntities() async throws -> [RunnableAppEntity] { await RunnableAppEntity.suggested() }
}

/// Cameras (snapshot).
nonisolated struct CameraAppEntity: HACatalogAppEntity {
    static let domains: Set<String>? = ["camera"]
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Kamera"
    static let defaultQuery = CameraQuery()

    let id: String
    let name: String
    let icon: String?
    let area: String?

    var displayRepresentation: DisplayRepresentation { Self.representation(name: name, id: id, icon: icon, area: area) }
}

nonisolated struct CameraQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [CameraAppEntity] { await CameraAppEntity.resolve(identifiers) }
    func entities(matching string: String) async throws -> [CameraAppEntity] { await CameraAppEntity.matching(string) }
    func suggestedEntities() async throws -> [CameraAppEntity] { await CameraAppEntity.suggested() }
}

/// A dashboard (`url_path`; `lovelace` for the default one).
nonisolated struct DashboardAppEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Dashboard"
    static let defaultQuery = DashboardQuery()

    let id: String
    let title: String
    let icon: String?

    init(id: String, title: String, icon: String?) {
        self.id = id
        self.title = title
        self.icon = icon
    }

    init(_ dashboard: HAWidgetCatalog.Dashboard) {
        self.init(id: dashboard.id, title: dashboard.title, icon: dashboard.icon)
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", image: .init(systemName: icon.flatMap(EntityIcon.mdi) ?? "rectangle.grid.2x2"))
    }
}

nonisolated struct DashboardQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [DashboardAppEntity] {
        let known = Dictionary(IntentBackend.catalog.dashboards.map { ($0.id, $0) }) { a, _ in a }
        return identifiers.map { id in known[id].map(DashboardAppEntity.init) ?? DashboardAppEntity(id: id, title: id, icon: nil) }
    }

    func entities(matching string: String) async throws -> [DashboardAppEntity] {
        try await suggestedEntities().filter { string.isEmpty || $0.title.localizedStandardContains(string) }
    }

    func suggestedEntities() async throws -> [DashboardAppEntity] {
        IntentBackend.catalog.dashboards.map(DashboardAppEntity.init)
    }
}
