import Foundation

/// What the focus filter in iOS Settings says about the focus that is on.
///
/// iOS runs the filter when a focus with it starts, and once more with empty values when it
/// ends. It never tells an app which focus it is, so the name is the one entered in the filter.
public struct HAFocus: Codable, Sendable, Equatable {
    public var name: String?
    /// Start dashboard while the focus is on (`HAScopedID`).
    public var dashboard: String?

    /// nil when the filter has no values, i.e. no focus with it is on.
    public init?(name: String?, dashboard: String?) {
        let name = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = name?.isEmpty == false ? name : nil
        self.dashboard = dashboard
        if self.name == nil, dashboard == nil { return nil }
    }

    /// The start dashboard, if it belongs to this home.
    public func dashboard(in home: UUID) -> String? {
        guard let target = dashboard.map(HAScopedID.init), target.serverID == nil || target.serverID == home else { return nil }
        return target.id
    }
}

/// The current focus as the app remembers it.
public struct HAFocusState: Codable, Sendable, Equatable {
    public private(set) var focus: HAFocus?
    /// The filter has run at least once. Before that the sensors would claim that no focus is
    /// on, although nobody knows.
    public private(set) var isConfigured = false
    /// The home that was open before the focus opened another one.
    public private(set) var previousHome: UUID?

    public init() {}

    /// The filter ran. Returns the home to open, if it changes.
    public mutating func apply(_ focus: HAFocus?, openHome: UUID?) -> UUID? {
        if focus != nil { isConfigured = true }
        self.focus = focus
        if let home = focus?.dashboard.map(HAScopedID.init)?.serverID {
            guard home != openHome else { return nil }
            previousHome = previousHome ?? openHome
            return home
        }
        defer { previousHome = nil }
        return previousHome == openHome ? nil : previousHome
    }

    /// Someone chose a home by hand: the end of the focus must not undo that.
    public mutating func homeChosen() { previousHome = nil }

    /// `binary_sensor` and name, with the official app's unique ids.
    public var sensors: [HAMobileAppSensor] {
        guard isConfigured else { return [] }
        return [
            HAMobileAppSensor(uniqueID: "focus", name: String(localized: "Fokus"), kind: .binarySensor,
                              state: .bool(focus != nil), icon: "mdi:moon-waning-crescent"),
            HAMobileAppSensor(uniqueID: "focus_name", name: String(localized: "Fokus-Name"),
                              state: .string(focus?.name ?? ""), icon: "mdi:moon-waning-crescent"),
        ]
    }

    public static let storageKey = "Hausmeister.focus"

    public static func load(from defaults: UserDefaults = .standard) -> HAFocusState {
        defaults.data(forKey: storageKey).flatMap { try? JSONDecoder().decode(HAFocusState.self, from: $0) } ?? HAFocusState()
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }
}
