import Foundation

/// Order of the entity list.
public enum EntityListSort: String, CaseIterable, Sendable {
    case name, entityID, area, domain, lastChanged

    /// "Zuletzt geändert" starts with the newest, everything else with A.
    public var startsDescending: Bool { self == .lastChanged }
}

/// What the entity list shows. An empty set means "no restriction".
public struct EntityListFilter: Sendable, Equatable {
    public enum Status: String, CaseIterable, Sendable {
        case active, inactive, unavailable
    }

    /// Stands for "no area" in `areas`.
    public static let noArea = ""
    /// Stands for "no device" in `devices`.
    public static let noDevice = ""

    /// Stands for "no label" in `labels`.
    public static let noLabel = ""

    public var status: Status?
    public var domains: Set<String> = []
    public var areas: Set<String> = []
    /// Device ids.
    public var devices: Set<String> = []
    /// Integrations (`platform` in the entity registry).
    public var platforms: Set<String> = []
    /// Label ids; an entity matches with any of them, like the frontend's filter.
    public var labels: Set<String> = []
    /// Leaves out config, diagnostic and hidden entities.
    public var hidesAuxiliary = false

    public init() {}

    public var isActive: Bool { self != EntityListFilter() }

    static func matches(labels: Set<String>, of entity: HARegistry.Entity?) -> Bool {
        guard let own = entity?.labels, !own.isEmpty else { return labels.contains(noLabel) }
        return !labels.isDisjoint(with: own)
    }

    func matches(_ state: HAEntityState, registry: HARegistry) -> Bool {
        let entity = registry.entities[state.entityID]
        if hidesAuxiliary, entity?.isAuxiliary == true { return false }
        if !domains.isEmpty, !domains.contains(state.domain) { return false }
        if !areas.isEmpty, !areas.contains(registry.areaID(of: state.entityID) ?? Self.noArea) { return false }
        if !devices.isEmpty, !devices.contains(entity?.deviceID ?? Self.noDevice) { return false }
        if !platforms.isEmpty, !platforms.contains(entity?.platform ?? "") { return false }
        if !labels.isEmpty, !Self.matches(labels: labels, of: entity) { return false }
        switch status {
        case nil: return true
        case .unavailable: return state.isUnavailable
        // Sensors and the like have no "off", so they are neither active nor inactive.
        case .active: return state.hasInactiveState && HAEntityState.isActive(state)
        case .inactive: return state.hasInactiveState && !state.isUnavailable && !state.isUnknown && !HAEntityState.isActive(state)
        }
    }
}

/// Search, filter and order of the entity list.
public struct EntityListQuery: Sendable, Equatable {
    /// Entities under one heading: an area id or domain when sorted by those, else one section.
    public struct Section: Sendable, Equatable, Identifiable {
        public let id: String
        public let entityIDs: [String]
    }

    public var text = ""
    public var filter = EntityListFilter()
    public var sort = EntityListSort.name
    public var descending = false

    public init(text: String = "", filter: EntityListFilter = .init(), sort: EntityListSort = .name, descending: Bool = false) {
        self.text = text
        self.filter = filter
        self.sort = sort
        self.descending = descending
    }

    /// The result can change with any `state_changed`, not only with names and registries.
    public var dependsOnStates: Bool { sort == .lastChanged || filter.status != nil }

    /// - Parameter domainTitle: localized name of a domain, the order when sorted by type.
    public func sections(of states: [HAEntityState], registry: HARegistry, domainTitle: (String) -> String = { $0 }) -> [Section] {
        let needle = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let byName = states
            .filter { state in
                filter.matches(state, registry: registry) && (needle.isEmpty
                    || state.entityID.localizedStandardContains(needle) || state.friendlyName.localizedStandardContains(needle))
            }
            .map { (state: $0, name: $0.friendlyName) }
            .sorted { lhs, rhs in
                let order = lhs.name.localizedStandardCompare(rhs.name)
                return order == .orderedSame ? lhs.state.entityID < rhs.state.entityID : order == .orderedAscending
            }
            .map(\.state)
        guard !byName.isEmpty else { return [] }

        switch sort {
        case .name:
            return [Section(id: "", entityIDs: directed(byName.map(\.entityID)))]
        case .entityID:
            return [Section(id: "", entityIDs: directed(byName.map(\.entityID).sorted()))]
        case .lastChanged:
            // Entities without a date go last in both directions.
            let dated = byName.filter { $0.lastChanged != nil }.sorted { $0.lastChanged! < $1.lastChanged! }
            let undated = byName.filter { $0.lastChanged == nil }
            return [Section(id: "", entityIDs: directed(dated.map(\.entityID)) + undated.map(\.entityID))]
        case .domain:
            return grouped(byName, by: \.domain, title: domainTitle)
        case .area:
            let sections = grouped(byName, by: { registry.areaID(of: $0.entityID) ?? EntityListFilter.noArea }, title: { registry.areas[$0] ?? $0 })
            // "Ohne Bereich" goes last in both directions.
            return sections.filter { $0.id != EntityListFilter.noArea } + sections.filter { $0.id == EntityListFilter.noArea }
        }
    }

    private func directed<T>(_ items: [T]) -> [T] { descending ? items.reversed() : items }

    /// Direction applies to the headings; entities below them stay ordered by name.
    private func grouped(_ states: [HAEntityState], by key: (HAEntityState) -> String, title: (String) -> String) -> [Section] {
        let sections = Dictionary(grouping: states, by: key)
            .map { (title: title($0.key), section: Section(id: $0.key, entityIDs: $0.value.map(\.entityID))) }
            .sorted { lhs, rhs in
                let order = lhs.title.localizedStandardCompare(rhs.title)
                return order == .orderedSame ? lhs.section.id < rhs.section.id : order == .orderedAscending
            }
        return directed(sections.map(\.section))
    }
}
