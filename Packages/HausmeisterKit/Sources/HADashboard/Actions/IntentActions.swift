import Foundation
import HACore

/// Service calls behind widgets, controls and Shortcuts, matching what the official app's
/// App Intents send (and the frontend's controls for the same entity).
public enum IntentActions {
    /// Domains a widget or Shortcut can switch on and off.
    public static let switchableDomains: Set<String> = [
        "light", "switch", "input_boolean", "fan", "cover", "valve", "lock", "media_player", "climate",
        "humidifier", "siren", "automation", "group", "camera", "vacuum", "water_heater", "remote",
    ]
    /// Domains that are "run" rather than switched.
    public static let runnableDomains: Set<String> = ["script", "scene", "automation", "button", "input_button"]

    /// `turn_on` / `turn_off` with the domain-specific service names (cover → open/close,
    /// lock → unlock/lock, …), like `ToggleResolver` for an explicit target state.
    public static func turn(_ entityID: String, on: Bool) -> HAServiceCall {
        let domain = HAEntityID.domain(of: entityID)
        let service: String
        switch domain {
        case "cover": service = on ? "open_cover" : "close_cover"
        case "valve": service = on ? "open_valve" : "close_valve"
        case "lock": service = on ? "unlock" : "lock"
        case "vacuum": service = on ? "start" : "return_to_base"
        default: service = on ? "turn_on" : "turn_off"
        }
        return HAServiceCall(domain: domain == "group" ? "homeassistant" : domain, service: service, entityID: entityID)
    }

    /// Toggles based on the current state (`ToggleResolver`'s rules without a service list).
    public static func toggle(_ entityID: String, currentState: String?) -> HAServiceCall {
        let domain = HAEntityID.domain(of: entityID)
        if domain == "vacuum" { return turn(entityID, on: !["cleaning", "returning"].contains(currentState ?? "")) }
        return ToggleResolver.serviceCall(for: entityID, currentState: currentState, services: [:])
    }

    /// Whether the entity's current state counts as on for a toggle control.
    public static func isOn(_ state: HAEntityState?) -> Bool {
        guard let state else { return false }
        switch state.domain {
        case "cover", "valve": return !["closed", "closing"].contains(state.state)
        case "lock": return state.state != "locked"
        case "vacuum": return ["cleaning", "returning"].contains(state.state)
        default: return HAEntityState.isActive(state) && !state.isUnavailable
        }
    }

    /// Runs a script, scene, automation (its actions, conditions skipped) or presses a button.
    public static func run(_ entityID: String) -> HAServiceCall {
        switch HAEntityID.domain(of: entityID) {
        case "automation": HARunnableKind.automation.runCall(entityID)
        case "scene": HARunnableKind.scene.runCall(entityID)
        case "button": HAServiceCall(domain: "button", service: "press", entityID: entityID)
        case "input_button": HAServiceCall(domain: "input_button", service: "press", entityID: entityID)
        default: HARunnableKind.script.runCall(entityID)
        }
    }

    /// `light.turn_on` with `brightness_pct`; 0 % turns the light off.
    public static func brightness(_ entityID: String, percent: Int) -> HAServiceCall {
        let value = max(0, min(100, percent))
        if value == 0 { return turn(entityID, on: false) }
        return HAServiceCall(domain: "light", service: "turn_on", entityID: entityID, data: ["brightness_pct": .number(Double(value))])
    }

    /// `climate.set_temperature` (or `water_heater.set_temperature`).
    public static func temperature(_ entityID: String, value: Double) -> HAServiceCall {
        let domain = HAEntityID.domain(of: entityID)
        return HAServiceCall(domain: domain == "water_heater" ? domain : "climate", service: "set_temperature",
                             entityID: entityID, data: ["temperature": .number(value)])
    }

    public enum CoverAction: String, Sendable, CaseIterable { case open, close, stop }

    public static func cover(_ entityID: String, _ action: CoverAction) -> HAServiceCall {
        let domain = HAEntityID.domain(of: entityID)
        let noun = domain == "valve" ? "valve" : "cover"
        return HAServiceCall(domain: domain, service: "\(action.rawValue)_\(noun)", entityID: entityID)
    }

    public enum LockAction: String, Sendable, CaseIterable { case lock, unlock, open }

    public static func lock(_ entityID: String, _ action: LockAction) -> HAServiceCall {
        HAServiceCall(domain: "lock", service: action.rawValue, entityID: entityID)
    }

    public enum ParseError: Error, Equatable {
        case invalidAction(String)
        case invalidJSON
    }

    /// "Aktion ausführen": `domain.service` plus optional JSON data and target entities.
    public static func perform(action: String, json: String?, entityIDs: [String]) throws -> HAServiceCall {
        let parts = action.trimmingCharacters(in: .whitespaces).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && !$0.contains(" ") }) else {
            throw ParseError.invalidAction(action)
        }
        let data = try object(from: json)
        var target: [String: JSONValue] = [:]
        if !entityIDs.isEmpty { target["entity_id"] = .array(entityIDs.map(JSONValue.string)) }
        return HAServiceCall(domain: String(parts[0]), service: String(parts[1]), data: data, target: target)
    }

    /// Parses optional JSON object text (empty means no data).
    public static func object(from json: String?) throws -> [String: JSONValue] {
        guard let json, !json.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [:] }
        guard let value = try? JSONValue.parse(Data(json.utf8)), let object = value.objectValue else {
            throw ParseError.invalidJSON
        }
        return object
    }
}
