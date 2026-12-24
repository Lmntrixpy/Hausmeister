import Foundation
import HACore

/// Async data a strategy may need beyond the snapshot (energy preferences, usage predictions).
public protocol StrategyDataLoader: Sendable {
    func energyPreferences() async -> EnergyPreferences?
    func send(_ command: [String: JSONValue]) async throws -> JSONValue
}

/// Everything the built-in strategies read from `hass` in the frontend: states, registries,
/// config, user and translations. A value snapshot, so generation can run off the main actor.
public struct StrategyContext: Sendable {
    public var states: [String: HAEntityState]
    public var registry: HARegistry
    public var translations: HATranslations
    public var config: HAConfig?
    public var isAdmin: Bool
    public var userName: String?
    public var loader: (any StrategyDataLoader)?
    /// Built-in panels the user can open (`hass.panels`), e.g. `home`.
    public var panels: Set<String>

    public init(states: [String: HAEntityState], registry: HARegistry, translations: HATranslations = .empty,
                config: HAConfig? = nil, isAdmin: Bool = false, userName: String? = nil, loader: (any StrategyDataLoader)? = nil,
                panels: Set<String> = []) {
        self.panels = panels
        self.states = states
        self.registry = registry
        self.translations = translations
        self.config = config
        self.isAdmin = isAdmin
        self.userName = userName
        self.loader = loader
    }

    /// Entity ids in a stable order (the frontend iterates insertion order of `hass.states`).
    public var entityIDs: [String] { states.keys.sorted() }

    /// `hass.formatEntityName(stateObj)`: the full friendly name.
    public func name(_ entityID: String) -> String { states[entityID]?.friendlyName ?? entityID }

    public func areaID(of entityID: String) -> String? {
        registry.areaID(of: entityID).flatMap { registry.areaDetails[$0] != nil ? $0 : nil }
    }

    public func floorID(of entityID: String) -> String? {
        areaID(of: entityID).flatMap { registry.areaDetails[$0]?.floorID }
    }

    var hasHomePanel: Bool { panels.contains("home") }
    var isNotRunning: Bool { config?.state == "NOT_RUNNING" }
    var isRecoveryMode: Bool { config?.raw["recovery_mode"]?.boolValue == true }
    func isComponentLoaded(_ component: String) -> Bool { config?.components.contains(component) ?? false }
}

/// `stringCompare` of the frontend: locale-aware, case-insensitive.
func stringCompare(_ a: String, _ b: String) -> Bool {
    a.localizedStandardCompare(b) == .orderedAscending
}

/// `orderCompare`: ids in `order` first (in that order), the rest after, keeping their order.
func orderSorted(_ ids: [String], by order: [String]) -> [String] {
    let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    return ids.enumerated().sorted { lhs, rhs in
        let l = rank[lhs.element], r = rank[rhs.element]
        switch (l, r) {
        case let (l?, r?): return l < r
        case (_?, nil): return true
        case (nil, _?): return false
        default: return lhs.offset < rhs.offset
        }
    }.map(\.element)
}
