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
    public var dashboard: String?
    /// What the dimmed screen shows.
    public var screensaverMode = ScreensaverMode.clock
    /// Commands from Home Assistant (`HAKioskCommand`).
    public var acceptsRemoteCommands = true
    /// Entity whose presence wakes the screen and keeps it awake (`HAScopedID`); nil = none.
    public var presenceEntity: String?
    /// Motion in front of the front camera wakes the screen and keeps it awake.
    public var wakesOnCameraMotion = false
    public var cameraSensitivity = MotionDetector.Sensitivity.medium

    public enum ScreensaverMode: String, Codable, CaseIterable, Sendable {
        /// The dimmed dashboard with a clock on top.
        case clock
        /// Only the dimmed dashboard.
        case dim
        /// Black.
        case blank
    }

    public init() {}

    /// Every value is optional, so settings saved by an older version still load.
    public init(from decoder: any Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, into value: inout T) {
            if let stored = try? values.decodeIfPresent(T.self, forKey: key) { value = stored }
        }
        read(.isEnabled, into: &isEnabled)
        read(.keepScreenOn, into: &keepScreenOn)
        read(.returnHomeAfterMinutes, into: &returnHomeAfterMinutes)
        read(.dimAfterMinutes, into: &dimAfterMinutes)
        read(.dimLevel, into: &dimLevel)
        read(.dimOnlyAtNight, into: &dimOnlyAtNight)
        read(.requireAuthenticationToExit, into: &requireAuthenticationToExit)
        dashboard = try? values.decodeIfPresent(String.self, forKey: .dashboard)
        read(.screensaverMode, into: &screensaverMode)
        read(.acceptsRemoteCommands, into: &acceptsRemoteCommands)
        presenceEntity = try? values.decodeIfPresent(String.self, forKey: .presenceEntity)
        read(.wakesOnCameraMotion, into: &wakesOnCameraMotion)
        read(.cameraSensitivity, into: &cameraSensitivity)
    }

    public static let storageKey = "Hausmeister.kiosk"
    public static let minuteChoices = [0, 1, 2, 5, 10, 15, 30, 60]
    public static let nightStartHour = 22
    public static let nightEndHour = 6

    /// What the idle timer should do now.
    public struct IdleState: Equatable, Sendable {
        public var returnHome: Bool
        public var dim: Bool
    }

    /// - Parameter lastMotion: someone was seen without touching the screen. That keeps it awake
    ///   but doesn't stop the return to the start dashboard, which would otherwise never happen
    ///   in a busy room.
    public func idleState(lastInteraction: Date, lastMotion: Date? = nil, now: Date, calendar: Calendar = .current) -> IdleState {
        guard isEnabled else { return IdleState(returnHome: false, dim: false) }
        let idle = now.timeIntervalSince(lastInteraction)
        let returnHome = returnHomeAfterMinutes > 0 && idle >= Double(returnHomeAfterMinutes) * 60
        let unseen = now.timeIntervalSince(max(lastInteraction, lastMotion ?? .distantPast))
        var dim = dimAfterMinutes > 0 && unseen >= Double(dimAfterMinutes) * 60
        if dim, dimOnlyAtNight { dim = Self.isNight(now, calendar: calendar) }
        return IdleState(returnHome: returnHome, dim: dim)
    }

    /// Domains that can report presence.
    public static let presenceDomains: Set<String> = ["binary_sensor", "device_tracker", "input_boolean", "person", "zone"]

    /// Whether an entity's state means that someone is there.
    public static func isPresent(entityID: String, state: String?) -> Bool {
        switch HAEntityID.domain(of: entityID) {
        case "person", "device_tracker": state == "home"
        case "zone": (state.flatMap(Int.init) ?? 0) > 0
        default: state == "on"
        }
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
