import ActivityKit
import Foundation
import HACore
import HADashboard

/// A Live Activity that follows one Home Assistant entity on the Lock Screen and in the
/// Dynamic Island. Updated by the app while it is connected and, with a push server
/// configured, by the server over APNs while the app is closed.
///
/// The content is the entity's raw state (state, a few attributes, last change), not
/// prepared text: the app and the push server (`PushServer/`) send exactly the same JSON,
/// and the extension words it with the app's translations and icons. Keep
/// `ContentState.attributeKeys` in sync with `CONTENT_ATTRIBUTES` in
/// `PushServer/hausmeister_push/content.py`.
nonisolated struct EntityActivityAttributes: ActivityAttributes {
    /// What the activity's button does.
    enum Action: String, Codable, Hashable {
        case none, toggle, run
    }

    struct ContentState: Codable, Hashable {
        var state: String
        /// Only `attributeKeys` (APNs payloads are limited to 4 KB).
        var attributes: [String: JSONValue]
        /// Last state change, seconds since 1970 (a plain number, so the server needs no
        /// knowledge of `Date`'s Codable format).
        var lastChanged: Double?
    }

    let entityID: String
    let action: Action
    /// The entity's home. Missing in activities started by version 2.6 or earlier.
    let serverID: UUID?

    var target: HAScopedID { HAScopedID(entityID, serverID: serverID) }
    var domain: String { HAEntityID.domain(of: entityID) }
    var detailsURL: URL { HADeepLink.entity(entityID).url(home: serverID) }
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
    /// Attributes the presentation needs: name, icon, unit and device class (wording and
    /// icons), timer end, and position.
    static let attributeKeys: Set<String> = ["friendly_name", "icon", "unit_of_measurement", "device_class", "app_name", "finishes_at", "current_position"]

    /// `nil` (entity deleted or unreachable) becomes "unavailable".
    init(_ state: HAEntityState?) {
        self.init(
            state: state?.state ?? HAEntityState.unavailable,
            attributes: state?.attributes.filter { Self.attributeKeys.contains($0.key) } ?? [:],
            lastChanged: state?.lastChanged?.timeIntervalSince1970
        )
    }

    func entityState(_ entityID: String) -> HAEntityState {
        HAEntityState(entityID: entityID, state: state, attributes: attributes,
                      lastChanged: lastChanged.map(Date.init(timeIntervalSince1970:)))
    }
}

/// What the Live Activity shows, worded like the app (catalogue translations, icons).
nonisolated struct EntityActivityPresentation {
    let name: String
    let symbol: String
    let stateText: String
    let isOn: Bool
    let isAvailable: Bool
    let lastChanged: Date?
    /// End of a running timer or a future timestamp sensor (washing machine done, …):
    /// shown as a countdown that the system keeps ticking without updates.
    let countdownEnd: Date?
    /// Progress 0…1 for percentage sensors, covers and valves (position).
    let progress: Double?

    init(entityID: String, content: EntityActivityAttributes.ContentState, catalog: HAWidgetCatalog) {
        let state = content.entityState(entityID)
        let entry = catalog.entity(entityID)
        name = entry?.name ?? state.friendlyName
        symbol = EntityIcon.symbol(icon: state.icon ?? entry?.icon, state: state, entityID: entityID)
        stateText = catalog.stateTranslations.displayState(state, precision: entry?.precision)
        isOn = IntentActions.isOn(state)
        isAvailable = !state.isUnavailable
        lastChanged = state.lastChanged
        countdownEnd = Self.countdownEnd(state)
        progress = Self.progress(state)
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
