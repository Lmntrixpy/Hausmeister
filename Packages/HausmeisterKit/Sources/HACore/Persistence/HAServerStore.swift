import Foundation

/// Persists the (non-secret) server configuration in the shared App Group defaults, so the
/// widget extension knows which server to talk to. Credentials live in the Keychain.
public struct HAServerStore: Sendable {
    public static let key = "Hausmeister.server"
    public static let demoKey = "Hausmeister.demoActive"
    private let defaults: @Sendable () -> UserDefaults
    private let legacy: @Sendable () -> UserDefaults?

    /// - Parameters:
    ///   - defaults: the shared store (default: the App Group).
    ///   - legacy: where earlier versions kept the server (`.standard`); read once and moved.
    public init(
        defaults: @escaping @Sendable () -> UserDefaults = { HASharedContainer.defaults },
        legacy: @escaping @Sendable () -> UserDefaults? = { HASharedContainer.groupIdentifier == nil ? nil : .standard }
    ) {
        self.defaults = defaults
        self.legacy = legacy
    }

    /// True while the demo home is used instead of the user's own server.
    public var isDemoActive: Bool { defaults().bool(forKey: Self.demoKey) }

    /// Switches the demo on or off. The user's own server stays stored next to it.
    public func setDemoActive(_ active: Bool) {
        if active { defaults().set(true, forKey: Self.demoKey) } else { defaults().removeObject(forKey: Self.demoKey) }
    }

    /// The server in use: the demo home while the demo runs, else the user's own.
    public func load() -> HAServerConfiguration? {
        isDemoActive ? .demo : loadHome()
    }

    /// The user's own server, also while the demo runs.
    public func loadHome() -> HAServerConfiguration? {
        let shared = defaults()
        if let data = shared.data(forKey: Self.key) {
            return try? JSONDecoder().decode(HAServerConfiguration.self, from: data)
        }
        guard let old = legacy(), let data = old.data(forKey: Self.key),
              let server = try? JSONDecoder().decode(HAServerConfiguration.self, from: data)
        else { return nil }
        shared.set(data, forKey: Self.key)
        old.removeObject(forKey: Self.key)
        return server
    }

    public func save(_ server: HAServerConfiguration) {
        if let data = try? JSONEncoder().encode(server) {
            defaults().set(data, forKey: Self.key)
        }
    }

    public func clear() {
        defaults().removeObject(forKey: Self.key)
        legacy()?.removeObject(forKey: Self.key)
    }
}
