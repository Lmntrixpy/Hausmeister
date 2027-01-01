import Foundation
import HACore

/// A `tap_action` / `hold_action` / `double_tap_action` configuration
/// (src/data/lovelace/config/action.ts, handled by common/handle-action.ts).
public struct CardAction: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case none
        case toggle
        case moreInfo(entity: String?)
        case navigate(path: String)
        case url(String)
        case performAction(domain: String, service: String, data: [String: JSONValue], target: [String: JSONValue])
        /// `pipeline`: an assistant id, `preferred` or `last_used`.
        case assist(pipeline: String?, startsListening: Bool)
        case unsupported(String)
    }

    public struct Confirmation: Sendable, Equatable {
        public let text: String?
        public let exemptUserIDs: [String]
    }

    public let kind: Kind
    public let confirmation: Confirmation?

    public init(kind: Kind, confirmation: Confirmation? = nil) {
        self.kind = kind
        self.confirmation = confirmation
    }

    public static let none = CardAction(kind: .none)

    public var isNone: Bool { kind == .none }

    /// Parses an action config; `fallback` is used when the option is absent.
    public static func parse(_ json: JSONValue?, fallback: CardAction = .none) -> CardAction {
        guard let json, json.objectValue != nil else { return fallback }
        let kind: Kind
        switch json["action"]?.stringValue {
        case "none": kind = .none
        case "toggle": kind = .toggle
        case "more-info": kind = .moreInfo(entity: json["entity"]?.stringValue)
        case "navigate":
            guard let path = json["navigation_path"]?.stringValue else { return CardAction(kind: .none) }
            kind = .navigate(path: path)
        case "url":
            guard let url = json["url_path"]?.stringValue else { return CardAction(kind: .none) }
            kind = .url(url)
        case "perform-action", "call-service":
            guard let full = (json["perform_action"] ?? json["service"])?.stringValue else { return CardAction(kind: .none) }
            let parts = full.split(separator: ".", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return CardAction(kind: .none) }
            kind = .performAction(
                domain: parts[0],
                service: parts[1],
                data: (json["data"] ?? json["service_data"])?.objectValue ?? [:],
                target: json["target"]?.objectValue ?? [:]
            )
        case "assist": kind = .assist(pipeline: json["pipeline_id"]?.stringValue,
                                       startsListening: json["start_listening"]?.boolValue ?? false)
        case let other?: kind = .unsupported(other)
        case nil: return fallback
        }
        var confirmation: Confirmation?
        switch json["confirmation"] {
        case .bool(true)?:
            confirmation = Confirmation(text: nil, exemptUserIDs: [])
        case .object(let dict)?:
            confirmation = Confirmation(
                text: dict["text"]?.stringValue,
                exemptUserIDs: (dict["exemptions"]?.arrayValue ?? []).compactMap { $0["user"]?.stringValue }
            )
        default:
            confirmation = nil
        }
        return CardAction(kind: kind, confirmation: confirmation)
    }

    public func requiresConfirmation(for userID: String?) -> Bool {
        guard let confirmation else { return false }
        guard let userID else { return true }
        return !confirmation.exemptUserIDs.contains(userID)
    }
}

/// Picks the service for a `toggle` action like the frontend's `toggleEntity`.
public enum ToggleResolver {
    /// Domains toggled with `turn_on`/`turn_off` (DOMAINS_TOGGLE in src/common/const.ts).
    public static let toggleDomains: Set<String> = ["fan", "input_boolean", "light", "switch", "group", "automation", "humidifier", "valve"]
    static let statesOff: Set<String> = ["closed", "locked", "off"]
    static let special: [String: (on: String, off: String?)] = [
        "button": ("press", nil), "input_button": ("press", nil), "scene": ("turn_on", nil),
        "camera": ("turn_on", "turn_off"), "climate": ("turn_on", "turn_off"), "cover": ("open_cover", "close_cover"),
        "lock": ("unlock", "lock"), "media_player": ("turn_on", "turn_off"), "siren": ("turn_on", "turn_off"),
        "valve": ("open_valve", "close_valve"),
    ]

    /// Whether a tile's icon toggles by default (`getEntityDefaultTileIconAction`).
    public static func supportsDefaultIconToggle(_ entityID: String) -> Bool {
        let domain = HAEntityID.domain(of: entityID)
        return toggleDomains.contains(domain) || ["button", "input_button", "scene"].contains(domain)
    }

    /// - Parameter services: `get_services` result (domain → service names). If the domain
    ///   offers `toggle`, core decides what toggling means (e.g. covers stop while moving).
    public static func serviceCall(for entityID: String, currentState: String?, services: [String: Set<String>]) -> HAServiceCall {
        let domain = HAEntityID.domain(of: entityID)
        if services[domain]?.contains("toggle") == true {
            return HAServiceCall(domain: domain, service: "toggle", entityID: entityID)
        }
        let turnOn = statesOff.contains(currentState ?? "off")
        let serviceDomain = domain == "group" ? "homeassistant" : domain
        let service: String
        if let special = special[domain] {
            service = turnOn ? special.on : (special.off ?? special.on)
        } else {
            service = turnOn ? "turn_on" : "turn_off"
        }
        return HAServiceCall(domain: serviceDomain, service: service, entityID: entityID)
    }
}
