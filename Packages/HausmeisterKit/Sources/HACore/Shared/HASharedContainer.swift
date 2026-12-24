import Foundation

/// The App Group shared by the app and its widget extension.
///
/// The identifier comes from the `HausmeisterAppGroup` Info.plist key, which the build sets
/// to `group.<app bundle id>` for both targets. Without it (tests, `swift build`) everything
/// falls back to the process' own storage, so nothing breaks, only sharing is off.
public enum HASharedContainer {
    public static let infoPlistKey = "HausmeisterAppGroup"

    public static var groupIdentifier: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: infoPlistKey) as? String,
              !value.isEmpty, !value.contains("$(")
        else { return nil }
        return value
    }

    /// UserDefaults visible to the app and the widgets.
    public static var defaults: UserDefaults {
        groupIdentifier.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// Directory for shared files (widget catalogue). Falls back to Application Support.
    public static var directory: URL {
        if let group = groupIdentifier,
           let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) {
            return url
        }
        let fallback = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: fallback, withIntermediateDirectories: true)
        return fallback
    }
}
