import ActivityKit
import Foundation
import HACore
import HADashboard

/// A Live Activity that follows one Home Assistant entity on the Lock Screen and in the
/// Dynamic Island. The app updates it while it is connected (every `state_changed`), and
/// the activity's buttons refresh it from the server, so the values are always the
/// server's, never invented ones.
nonisolated struct EntityActivityAttributes: ActivityAttributes {
    /// What the activity's button does.
    enum Action: String, Codable, Hashable {
        case none, toggle, run
    }

    struct ContentState: Codable, Hashable {
        var name: String
        var symbol: String
        var stateText: String
        var isOn: Bool
        var isAvailable: Bool
        /// When the state last changed ("seit 14:32").
        var lastChanged: Date?
        /// End of a running timer or a future timestamp sensor (washing machine done, …):
        /// shown as a countdown that the system keeps ticking without updates.
        var countdownEnd: Date?
        /// Progress 0…1 for percentage sensors and covers (position).
        var progress: Double?
    }

    let entityID: String
    let action: Action

    var domain: String { HAEntityID.domain(of: entityID) }
    var detailsURL: URL { HADeepLink.entity(entityID).url }
}

nonisolated extension EntityActivityAttributes {
    static func action(for entityID: String) -> Action {
        let domain = HAEntityID.domain(of: entityID)
        if domain == "automation" { return .toggle }
        if IntentActions.runnableDomains.contains(domain) { return .run }
        if toggleDomains.contains(domain) { return .toggle }
        return .none
    }

    /// Domains where the button clearly means "switch" (as the widgets' tap action).
    static let toggleDomains: Set<String> = ["light", "switch", "input_boolean", "fan", "cover", "valve", "lock", "siren", "humidifier", "group", "automation"]
}

nonisolated extension EntityActivityAttributes.ContentState {
    /// Content for an entity's state; `nil` (deleted or unreachable) shows "—".
    init(entityID: String, state: HAEntityState?, displayState: String?, icon: String? = nil) {
        let available = state.map { !$0.isUnavailable } ?? false
        self.init(
            name: state?.friendlyName ?? entityID,
            symbol: EntityIcon.symbol(icon: icon ?? state?.icon, state: state, entityID: entityID),
            stateText: displayState ?? "—",
            isOn: IntentActions.isOn(state),
            isAvailable: available,
            lastChanged: state?.lastChanged,
            countdownEnd: state.flatMap(Self.countdownEnd),
            progress: state.flatMap(Self.progress)
        )
    }

    /// `timer` entities report `finishes_at` while active; timestamp sensors (e.g. "Fertig
    /// um") count down to their value when it lies in the future.
    static func countdownEnd(_ state: HAEntityState) -> Date? {
        let end: Date?
        switch state.domain {
        case "timer":
            guard state.state == "active" else { return nil }
            end = state.attributes["finishes_at"]?.stringValue.flatMap(HADate.parse)
        case "sensor" where state.deviceClass == "timestamp":
            end = HADate.parse(state.state)
        default:
            end = nil
        }
        guard let end, end > .now else { return nil }
        return end
    }

    static func progress(_ state: HAEntityState) -> Double? {
        guard !state.isUnavailable else { return nil }
        if state.domain == "cover" || state.domain == "valve" {
            return state.attributes["current_position"]?.doubleValue.map { min(max($0 / 100, 0), 1) }
        }
        if state.unitOfMeasurement == "%", let value = Double(state.state) {
            return min(max(value / 100, 0), 1)
        }
        return nil
    }
}
