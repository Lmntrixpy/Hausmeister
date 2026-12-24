import Foundation
import HACore

/// Port of the frontend's `generateEntityFilter` (src/common/entity/entity_filter.ts).
/// `nil` sets mean "no condition"; an area / floor / device set may contain `nil` for
/// "not assigned".
public struct EntityFilter: Sendable {
    public var domains: Set<String>?
    public var hiddenDomains: Set<String>?
    public var deviceClasses: Set<String>?
    public var floors: Set<String?>?
    public var areas: Set<String?>?
    public var devices: Set<String?>?
    public var labels: Set<String>?
    /// `none`, `config`, `diagnostic`.
    public var entityCategories: Set<String>?
    public var hiddenPlatforms: Set<String>?

    public init(domains: Set<String>? = nil, hiddenDomains: Set<String>? = nil, deviceClasses: Set<String>? = nil,
                floors: Set<String?>? = nil, areas: Set<String?>? = nil, devices: Set<String?>? = nil,
                labels: Set<String>? = nil, entityCategories: Set<String>? = nil, hiddenPlatforms: Set<String>? = nil) {
        self.domains = domains
        self.hiddenDomains = hiddenDomains
        self.deviceClasses = deviceClasses
        self.floors = floors
        self.areas = areas
        self.devices = devices
        self.labels = labels
        self.entityCategories = entityCategories
        self.hiddenPlatforms = hiddenPlatforms
    }

    /// Shorthand for the common strategy filter: domain(s) in an area, no entity category.
    public static func area(_ area: String, domains: Set<String>, deviceClasses: Set<String>? = nil) -> EntityFilter {
        EntityFilter(domains: domains, deviceClasses: deviceClasses, areas: [area], entityCategories: ["none"])
    }

    public func matches(_ entityID: String, in context: StrategyContext) -> Bool {
        guard let state = context.states[entityID] else { return false }
        let domain = HAEntityID.domain(of: entityID)
        if let domains, !domains.contains(domain) { return false }
        if let hiddenDomains, hiddenDomains.contains(domain) { return false }
        if let deviceClasses, !deviceClasses.contains(state.attributes["device_class"]?.stringValue ?? "none") { return false }
        let entry = context.registry.entities[entityID]
        if entry?.isHidden == true { return false }
        if let floors, !floors.contains(context.floorID(of: entityID)) { return false }
        if let areas, !areas.contains(context.areaID(of: entityID)) { return false }
        if let devices {
            let device = entry?.deviceID.flatMap { context.registry.devices[$0] != nil ? $0 : nil }
            if !devices.contains(device) { return false }
        }
        if let labels {
            guard let entry, entry.labels.contains(where: labels.contains) else { return false }
        }
        if let entityCategories, !entityCategories.contains(entry?.entityCategory ?? "none") { return false }
        if let hiddenPlatforms {
            guard let entry else { return false }
            if let platform = entry.platform, hiddenPlatforms.contains(platform) { return false }
        }
        return true
    }
}

/// `findEntities`: entities matching the filters, in filter order, without duplicates.
func findEntities(_ entityIDs: [String], filters: [EntityFilter], in context: StrategyContext) -> [String] {
    var seen = Set<String>()
    var result: [String] = []
    for filter in filters {
        for id in entityIDs where !seen.contains(id) && filter.matches(id, in: context) {
            seen.insert(id)
            result.append(id)
        }
    }
    return result
}
