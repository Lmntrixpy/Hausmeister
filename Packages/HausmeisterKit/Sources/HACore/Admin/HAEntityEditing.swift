import Foundation

/// An entity's full entry in the registry (`ExtEntityRegistryEntry`), as far as the app edits it.
/// Entities without a unique id have none and can't be edited.
public struct HAEntityRegistryEntry: Sendable, Equatable, Identifiable {
    public let entityID: String
    /// Name and icon set by the user; nil means the integration's own.
    public var name: String?
    public var icon: String?
    public var areaID: String?
    public var labels: Set<String>
    /// Category id per scope (`automation`, `scene`, `script`, …).
    public var categories: [String: String]
    public var hiddenBy: String?
    public let originalName: String?
    public let originalIcon: String?
    public let deviceID: String?

    public var id: String { entityID }
    public var isHidden: Bool { hiddenBy != nil }

    public init?(json: JSONValue) {
        guard let id = json["entity_id"]?.stringValue else { return nil }
        entityID = id
        name = json["name"]?.stringValue
        icon = json["icon"]?.stringValue
        areaID = json["area_id"]?.stringValue
        labels = Set((json["labels"]?.arrayValue ?? []).compactMap(\.stringValue))
        categories = (json["categories"]?.objectValue ?? [:]).compactMapValues(\.stringValue)
        hiddenBy = json["hidden_by"]?.stringValue
        originalName = json["original_name"]?.stringValue
        originalIcon = json["original_icon"]?.stringValue
        deviceID = json["device_id"]?.stringValue
    }

    /// Hides or shows the entity. Hidden by an integration stays so unless the user shows it.
    public mutating func setHidden(_ hidden: Bool) {
        if hidden != isHidden { hiddenBy = hidden ? "user" : nil }
    }

    /// The fields of `config/entity_registry/update` that differ from `original`; empty without changes.
    /// Only these are sent, so a change made elsewhere meanwhile isn't undone.
    public func changes(from original: HAEntityRegistryEntry) -> [String: JSONValue] {
        func text(_ value: String?) -> String? {
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
        func json(_ value: String?) -> JSONValue { value.map(JSONValue.string) ?? .null }
        var result: [String: JSONValue] = [:]
        if text(name) != original.name { result["name"] = json(text(name)) }
        if text(icon) != original.icon { result["icon"] = json(text(icon)) }
        if areaID != original.areaID { result["area_id"] = json(areaID) }
        if labels != original.labels { result["labels"] = .array(labels.sorted().map(JSONValue.string)) }
        if hiddenBy != original.hiddenBy { result["hidden_by"] = json(hiddenBy) }
        let scopes = Set(categories.keys).union(original.categories.keys).filter { categories[$0] != original.categories[$0] }
        if !scopes.isEmpty {
            result["categories"] = .object(Dictionary(uniqueKeysWithValues: scopes.map { ($0, json(categories[$0])) }))
        }
        return result
    }

    /// `mdi:lamp`, the only format Home Assistant accepts (`prefix:name`).
    public static func isValidIcon(_ icon: String) -> Bool {
        let parts = icon.split(separator: ":", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        }
    }
}

/// A category of the category registry. Every kind of list has its own (`scope`).
public struct HACategory: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let icon: String?

    public init?(json: JSONValue) {
        guard let id = json["category_id"]?.stringValue, let name = json["name"]?.stringValue else { return nil }
        self.id = id
        self.name = name
        icon = json["icon"]?.stringValue
    }
}

extension HomeAssistantClient {
    /// The entity's registry entry; throws `not_found` for entities without one.
    public func registryEntry(_ entityID: String) async throws -> HAEntityRegistryEntry {
        let json = try await send(["type": "config/entity_registry/get", "entity_id": .string(entityID)])
        guard let entry = HAEntityRegistryEntry(json: json) else { throw HAError.invalidResponse("config/entity_registry/get") }
        return entry
    }

    /// Saves the differences between the two entries (administrators only).
    public func updateRegistryEntry(_ entry: HAEntityRegistryEntry, original: HAEntityRegistryEntry) async throws {
        var command = entry.changes(from: original)
        guard !command.isEmpty else { return }
        command["type"] = "config/entity_registry/update"
        command["entity_id"] = .string(entry.entityID)
        _ = try await send(command)
        await loadRegistry()
    }

    /// Categories of one scope, by name.
    public func categories(scope: String) async throws -> [HACategory] {
        let json = try await send(["type": "config/category_registry/list", "scope": .string(scope)])
        return (json.arrayValue ?? []).compactMap(HACategory.init(json:))
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Category id per entity, for the entities that have one in this scope.
    public func assignedCategories(_ entityIDs: [String], scope: String) async throws -> [String: String] {
        guard !entityIDs.isEmpty else { return [:] }
        let json = try await send(["type": "config/entity_registry/get_entries", "entity_ids": .array(entityIDs.map(JSONValue.string))])
        return (json.objectValue ?? [:]).compactMapValues { $0["categories"]?[scope]?.stringValue }
    }
}
