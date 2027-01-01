import Foundation
import HACore

/// What CarPlay shows and what a tap does there. The screens themselves are in the app.
///
/// Deliberately little: things one needs while arriving or leaving. Opening and unlocking asks
/// first, because a list in a moving car is easy to hit by accident.
public enum HACarPlay {
    /// The tabs.
    public enum Kind: String, Sendable, CaseIterable, Identifiable {
        case run, door, lock

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .run: String(localized: "Ausführen")
            case .door: String(localized: "Tore")
            case .lock: String(localized: "Schlösser")
            }
        }

        public var symbol: String {
            switch self {
            case .run: "play.circle"
            case .door: "door.garage.closed"
            case .lock: "lock"
            }
        }
    }

    /// Covers one drives or walks through; blinds and awnings are left out.
    static let doorClasses: Set<String> = ["garage", "gate", "door"]

    /// Where an entity belongs, nil when it has no place in the car.
    public static func kind(of entity: HAWidgetCatalog.Entity) -> Kind? {
        switch entity.domain {
        case "scene", "script", "button", "input_button": .run
        case "cover": doorClasses.contains(entity.deviceClass ?? "") ? .door : nil
        case "lock": .lock
        default: nil
        }
    }

    /// The entity's icon; without one, a door would look like a blind.
    public static func symbol(of entity: HAWidgetCatalog.Entity, state: HAEntityState? = nil) -> String {
        let icon = state?.icon ?? entity.icon
        if icon == nil, kind(of: entity) == .door {
            return state == nil || state?.state == "closed" ? Kind.door.symbol : "door.garage.open"
        }
        return EntityIcon.symbol(icon: icon, state: state, entityID: entity.id)
    }

    /// Everything that can be chosen, by name.
    public static func available(_ kind: Kind, in catalog: HAWidgetCatalog) -> [HAWidgetCatalog.Entity] {
        catalog.entities(domains: nil).filter { self.kind(of: $0) == kind }
    }

    /// The entries to show: the chosen ones in their order, or by default all scenes, garage
    /// doors, gates and locks.
    public static func entities(chosen: [String]?, in catalog: HAWidgetCatalog) -> [HAWidgetCatalog.Entity] {
        guard let chosen else {
            return Kind.allCases.flatMap { available($0, in: catalog) }.filter { kind(of: $0) != .run || $0.domain == "scene" }
        }
        return chosen.compactMap(catalog.entity).filter { kind(of: $0) != nil }
    }

    // MARK: Actions

    public struct Action: Sendable, Equatable {
        public enum Confirmation: Sendable, Equatable { case open, unlock }

        public let call: HAServiceCall
        /// Asked before the call; nil runs it at once.
        public let confirmation: Confirmation?
    }

    /// What a tap does in the current state; nil while the state is unknown, because then nobody
    /// could tell whether it opens or closes.
    public static func action(for entityID: String, state: HAEntityState?) -> Action? {
        switch HAEntityID.domain(of: entityID) {
        case "cover":
            guard let state, !state.isUnavailable else { return nil }
            let canStop = (state.attributes["supported_features"]?.intValue ?? 0) & 8 != 0
            switch state.state {
            case "opening" where canStop, "closing" where canStop:
                return Action(call: IntentActions.cover(entityID, .stop), confirmation: nil)
            case "open", "opening":
                return Action(call: IntentActions.cover(entityID, .close), confirmation: nil)
            case "closed", "closing":
                return Action(call: IntentActions.cover(entityID, .open), confirmation: .open)
            default:
                return nil
            }
        case "lock":
            guard let state, !state.isUnavailable else { return nil }
            switch state.state {
            case "locked", "locking": return Action(call: IntentActions.lock(entityID, .unlock), confirmation: .unlock)
            case "unlocked", "unlocking", "open", "opening", "jammed":
                return Action(call: IntentActions.lock(entityID, .lock), confirmation: nil)
            default: return nil
            }
        case "scene", "script", "button", "input_button":
            return Action(call: IntentActions.run(entityID), confirmation: nil)
        default:
            return nil
        }
    }

    // MARK: Storage

    public static func storageKey(serverID: UUID) -> String { "Hausmeister.carPlay.\(serverID.uuidString)" }

    /// The chosen entity ids; nil means never changed.
    public static func load(serverID: UUID, defaults: UserDefaults = .standard) -> [String]? {
        defaults.stringArray(forKey: storageKey(serverID: serverID))
    }

    public static func save(_ ids: [String]?, serverID: UUID, defaults: UserDefaults = .standard) {
        if let ids { defaults.set(ids, forKey: storageKey(serverID: serverID)) } else { defaults.removeObject(forKey: storageKey(serverID: serverID)) }
    }
}
