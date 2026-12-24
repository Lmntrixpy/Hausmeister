import Foundation

/// The state object of one entity, as returned by `get_states` / `state_changed`.
public struct HAEntityState: Sendable, Equatable, Identifiable {
    public let entityID: String
    public let state: String
    public let attributes: [String: JSONValue]
    public let lastChanged: Date?
    public let lastUpdated: Date?
    public let contextID: String?

    public var id: String { entityID }

    public init(
        entityID: String,
        state: String,
        attributes: [String: JSONValue] = [:],
        lastChanged: Date? = nil,
        lastUpdated: Date? = nil,
        contextID: String? = nil
    ) {
        self.entityID = entityID
        self.state = state
        self.attributes = attributes
        self.lastChanged = lastChanged
        self.lastUpdated = lastUpdated
        self.contextID = contextID
    }

    /// Lenient decoding from the raw JSON; returns nil only if `entity_id` is missing.
    public init?(json: JSONValue) {
        guard let entityID = json["entity_id"]?.stringValue else { return nil }
        self.entityID = entityID
        self.state = json["state"]?.stringCoerced ?? HAEntityState.unknown
        self.attributes = json["attributes"]?.objectValue ?? [:]
        self.lastChanged = json["last_changed"]?.stringValue.flatMap(HADate.parse)
        self.lastUpdated = json["last_updated"]?.stringValue.flatMap(HADate.parse)
        self.contextID = json["context"]?["id"]?.stringValue
    }

    public static let unavailable = "unavailable"
    public static let unknown = "unknown"
}

public extension HAEntityState {
    var domain: String { HAEntityID.domain(of: entityID) }

    var friendlyName: String {
        attributes["friendly_name"]?.stringCoerced ?? HAEntityID.objectID(of: entityID).replacingOccurrences(of: "_", with: " ")
    }

    var icon: String? { attributes["icon"]?.stringValue }
    var unitOfMeasurement: String? { attributes["unit_of_measurement"]?.stringValue }
    var deviceClass: String? { attributes["device_class"]?.stringValue }
    var isUnavailable: Bool { state == Self.unavailable }
    var isUnknown: Bool { state == Self.unknown }
}

public enum HAEntityID {
    public static func domain(of entityID: String) -> String {
        entityID.split(separator: ".", maxSplits: 1).first.map(String.init) ?? entityID
    }

    public static func objectID(of entityID: String) -> String {
        let parts = entityID.split(separator: ".", maxSplits: 1)
        return parts.count == 2 ? String(parts[1]) : entityID
    }

    /// `domain.object_id` with lowercase letters, digits and underscores (core's `valid_entity_id`).
    public static func isValid(_ entityID: String) -> Bool {
        let parts = entityID.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789_")
        return parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(allowed.contains) }
            && !parts[0].hasPrefix("_") && !parts[0].hasSuffix("_")
    }
}
