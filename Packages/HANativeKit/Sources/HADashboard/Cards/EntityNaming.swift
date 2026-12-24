import Foundation
import HACore

/// Resolves a card's `name` option. Besides a plain string, newer dashboards use a list of
/// parts (`[{type: text, text: "Super E10"}, {type: device}]`) joined with spaces; parts are
/// `entity`, `device`, `area` and `text`, like the frontend's entity name display.
public enum EntityNaming {
    public static func name(_ config: JSONValue?, entityID: String?, state: HAEntityState?, registry: HARegistry) -> String? {
        if let text = config?.stringValue { return text }
        if let parts = config?.arrayValue {
            let resolved = parts.compactMap { part -> String? in
                switch part["type"]?.stringValue {
                case "text": return part["text"]?.stringValue
                case "device": return entityID.flatMap { registry.device(of: $0)?.name }
                case "area": return entityID.flatMap { registry.areaName(of: $0) }
                case "entity": return entityID.map { entityName($0, state: state, registry: registry) }
                default: return nil
                }
            }.filter { !$0.isEmpty }
            if !resolved.isEmpty { return resolved.joined(separator: " ") }
        }
        if let config, let object = config.objectValue, let text = object["text"]?.stringValue { return text }
        return nil
    }

    /// Display name with fallback to the friendly name / entity id.
    public static func displayName(_ config: JSONValue?, entityID: String?, state: HAEntityState?, registry: HARegistry) -> String {
        name(config, entityID: entityID, state: state, registry: registry) ?? state?.friendlyName ?? entityID ?? ""
    }

    /// The entity's own name without its device name.
    static func entityName(_ entityID: String, state: HAEntityState?, registry: HARegistry) -> String {
        if let name = registry.entities[entityID]?.name { return name }
        let friendly = state?.friendlyName ?? entityID
        if let device = registry.device(of: entityID)?.name, friendly.hasPrefix(device + " ") {
            return String(friendly.dropFirst(device.count + 1))
        }
        return friendly
    }
}
