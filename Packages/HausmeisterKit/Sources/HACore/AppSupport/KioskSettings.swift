import Foundation

/// Kiosk mode for wall-mounted tablets: screen stays on, full screen, back to the start
/// dashboard and optional dimming after a while without touches.
public struct KioskSettings: Codable, Equatable, Sendable {
    public var isEnabled = false
    public var keepScreenOn = true
    /// Minutes without touches until the start dashboard is shown again; 0 = never.
    public var returnHomeAfterMinutes = 2
    /// Minutes without touches until the screen is dimmed; 0 = never.
    public var dimAfterMinutes = 0
    /// 0.3 … 0.95: how dark the dimming overlay is.
    public var dimLevel = 0.8
    /// Dim only between 22:00 and 6:00.
    public var dimOnlyAtNight = false
    /// Leaving kiosk mode asks for Face ID / Touch ID / the device code.
    public var requireAuthenticationToExit = true
    /// Dashboard kiosk mode starts on and returns to; nil = the start dashboard.
    /// Optional so settings saved before it existed still decode.
    public var dashboard: String?

    public init() {}

    public static let storageKey = "Hausmeister.kiosk"
    public static let minuteChoices = [0, 1, 2, 5, 10, 15, 30, 60]
    public static let nightStartHour = 22
    public static let nightEndHour = 6

    /// What the idle timer should do now.
    public struct IdleState: Equatable, Sendable {
        public var returnHome: Bool
        public var dim: Bool
    }

    public func idleState(lastInteraction: Date, now: Date, calendar: Calendar = .current) -> IdleState {
        guard isEnabled else { return IdleState(returnHome: false, dim: false) }
        let idle = now.timeIntervalSince(lastInteraction)
        let returnHome = returnHomeAfterMinutes > 0 && idle >= Double(returnHomeAfterMinutes) * 60
        var dim = dimAfterMinutes > 0 && idle >= Double(dimAfterMinutes) * 60
        if dim, dimOnlyAtNight { dim = Self.isNight(now, calendar: calendar) }
        return IdleState(returnHome: returnHome, dim: dim)
    }

    public static func isNight(_ date: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour >= nightStartHour || hour < nightEndHour
    }

    public static func load(from defaults: UserDefaults = .standard) -> KioskSettings {
        guard let data = defaults.data(forKey: storageKey),
              let settings = try? JSONDecoder().decode(KioskSettings.self, from: data) else { return KioskSettings() }
        return settings
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }
}

/// App lock: Face ID / Touch ID / device code when opening the app.
public struct AppLockSettings: Codable, Equatable, Sendable {
    public var isEnabled = false
    /// Minutes in the background before the lock applies again; 0 = immediately.
    public var graceMinutes = 0

    public init() {}

    public static let storageKey = "Hausmeister.appLock"
    public static let graceChoices = [0, 1, 5, 15, 60]

    /// Whether returning to the app needs unlocking. `backgroundedAt` nil means a cold launch.
    public func requiresUnlock(backgroundedAt: Date?, now: Date) -> Bool {
        guard isEnabled else { return false }
        guard let backgroundedAt else { return true }
        return now.timeIntervalSince(backgroundedAt) >= Double(graceMinutes) * 60
    }

    public static func load(from defaults: UserDefaults = .standard) -> AppLockSettings {
        guard let data = defaults.data(forKey: storageKey),
              let settings = try? JSONDecoder().decode(AppLockSettings.self, from: data) else { return AppLockSettings() }
        return settings
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }
}
