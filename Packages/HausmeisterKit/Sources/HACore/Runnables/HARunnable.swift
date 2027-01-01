import Foundation

/// Automations, scenes and scripts: listed and run, never edited. Service calls follow the
/// frontend: "Aktionen ausführen" (`triggerAutomationActions`), the script more-info run and
/// cancel buttons, and the scene entity row.
public enum HARunnableKind: String, CaseIterable, Sendable, Identifiable {
    case automation, scene, script

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .automation: String(localized: "Automationen")
        case .scene: String(localized: "Szenen")
        case .script: String(localized: "Skripte")
        }
    }

    public var emptyTitle: String {
        switch self {
        case .automation: String(localized: "Keine Automationen")
        case .scene: String(localized: "Keine Szenen")
        case .script: String(localized: "Keine Skripte")
        }
    }

    public var emptyText: String {
        switch self {
        case .automation: String(localized: "In Home Assistant sind keine Automationen eingerichtet.")
        case .scene: String(localized: "In Home Assistant sind keine Szenen eingerichtet.")
        case .script: String(localized: "In Home Assistant sind keine Skripte eingerichtet.")
        }
    }

    public var searchPrompt: String {
        switch self {
        case .automation: String(localized: "Automationen suchen")
        case .scene: String(localized: "Szenen suchen")
        case .script: String(localized: "Skripte suchen")
        }
    }

    public var runTitle: String {
        switch self {
        case .automation: String(localized: "Aktionen ausführen")
        case .scene: String(localized: "Aktivieren")
        case .script: String(localized: "Ausführen")
        }
    }

    /// Calls the run service for one entity.
    public func runCall(_ entityID: String) -> HAServiceCall {
        switch self {
        case .automation:
            HAServiceCall(domain: "automation", service: "trigger", data: ["skip_condition": true], target: ["entity_id": .string(entityID)])
        case .scene:
            HAServiceCall(domain: "scene", service: "turn_on", target: ["entity_id": .string(entityID)])
        case .script:
            HAServiceCall(domain: "script", service: "turn_on", target: ["entity_id": .string(entityID)])
        }
    }

    /// Stops a running script (`script.turn_off`); nil for the other kinds.
    public func stopCall(_ entityID: String) -> HAServiceCall? {
        self == .script ? HAServiceCall(domain: "script", service: "turn_off", target: ["entity_id": .string(entityID)]) : nil
    }

    /// Entities of this kind, without hidden ones, sorted by name like the frontend lists.
    public func entities(in states: [HAEntityState], registry: HARegistry) -> [HAEntityState] {
        states
            .filter { $0.domain == rawValue && registry.entities[$0.entityID]?.isHidden != true }
            .sorted { $0.friendlyName.localizedStandardCompare($1.friendlyName) == .orderedAscending }
    }
}

/// Labels and categories the lists of automations, scenes and scripts are narrowed to. Empty
/// sets mean "no restriction", "" stands for entities without a label or category.
public struct HARunnableFilter: Sendable, Equatable {
    public var labels: Set<String> = []
    public var categories: Set<String> = []

    public init(labels: Set<String> = [], categories: Set<String> = []) {
        self.labels = labels
        self.categories = categories
    }

    public var isActive: Bool { !labels.isEmpty || !categories.isEmpty }

    /// - Parameter assigned: category id per entity id, for the scope of the list.
    public func matches(_ entityID: String, registry: HARegistry, assigned: [String: String]) -> Bool {
        if !labels.isEmpty, !EntityListFilter.matches(labels: labels, of: registry.entities[entityID]) { return false }
        return categories.isEmpty || categories.contains(assigned[entityID] ?? "")
    }
}

public extension HAEntityState {
    /// Script runs in progress (`current`).
    var runningCount: Int { attributes["current"]?.intValue ?? (state == "on" ? 1 : 0) }

    /// `canRun` of the frontend: idle, a free slot in queued/parallel mode, or `restart` mode.
    var scriptCanRun: Bool {
        if isUnavailable { return false }
        let mode = attributes["mode"]?.stringValue ?? "single"
        if state == "off" || mode == "restart" { return true }
        if mode == "queued" || mode == "parallel" {
            let max = attributes["max"]?.intValue ?? 10
            return runningCount < max
        }
        return false
    }

    /// When it last ran: `last_triggered` for automations and scripts, the state (a timestamp)
    /// for scenes.
    var lastRun: Date? {
        if domain == "scene" { return HADate.parse(state) }
        return attributes["last_triggered"]?.stringValue.flatMap(HADate.parse)
    }
}
