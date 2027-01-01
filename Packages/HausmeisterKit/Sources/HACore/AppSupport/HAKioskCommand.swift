import Foundation

/// A command for kiosk mode, sent as a notification to `notify.mobile_app_<device>`. Names and
/// data follow the official apps: `kiosk_…` from the iOS app, `command_webview` from Android
/// (https://companion.home-assistant.io/docs/notifications/notification-commands).
public enum HAKioskCommand: Equatable, Sendable {
    case showScreensaver
    case hideScreensaver
    case setScreensaverMode(KioskSettings.ScreensaverMode)
    /// How bright the screen stays while dimmed, 0…1.
    case setScreensaverBrightness(Double)
    /// Brightness of the screen itself, 0…1.
    case setBrightness(Double)
    case reload
    /// Back to the kiosk dashboard.
    case home
    /// A dashboard, a view or an entity's details.
    case open(HADeepLink)

    /// Whether the message is meant as a kiosk command, including ones this app doesn't know or
    /// that lack data. Those are ignored instead of being shown as a notification.
    public static func isCommand(_ message: String) -> Bool {
        let name = normalized(message)
        return name.hasPrefix("kiosk_") || name == "command_webview"
    }

    /// Nil when the message is no kiosk command or a required value is missing.
    public init?(message: String, data: [String: JSONValue]) {
        switch Self.normalized(message) {
        case "kiosk_show_screensaver": self = .showScreensaver
        case "kiosk_hide_screensaver": self = .hideScreensaver
        case "kiosk_set_screensaver_mode":
            guard let mode = data["mode"]?.stringValue.map(Self.normalized).flatMap(KioskSettings.ScreensaverMode.init) else { return nil }
            self = .setScreensaverMode(mode)
        case "kiosk_set_screensaver_brightness":
            guard let level = Self.level(data["level"]) else { return nil }
            self = .setScreensaverBrightness(level)
        case "kiosk_set_brightness":
            guard let level = Self.level(data["level"]) else { return nil }
            self = .setBrightness(level)
        case "kiosk_reload": self = .reload
        case "kiosk_default": self = .home
        case "command_webview":
            // Without a path: the start page.
            guard let path = data["command"]?.stringValue?.trimmingCharacters(in: .whitespaces), !path.isEmpty, path != "/" else {
                self = .home
                return
            }
            guard case .deepLink(let link) = HANotification.destination(path) else { return nil }
            self = .open(link)
        default: return nil
        }
    }

    private static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// A percentage (0…100) as a number or text; up to 1 it is a fraction, as in the official app.
    static func level(_ value: JSONValue?) -> Double? {
        guard let number = value?.doubleValue ?? value?.stringValue.flatMap(Double.init), number.isFinite else { return nil }
        return min(max(number > 1 ? number / 100 : number, 0), 1)
    }
}
