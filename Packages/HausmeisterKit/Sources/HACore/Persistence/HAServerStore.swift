import Foundation

/// Persists the (non-secret) server configuration in the shared App Group defaults, so the
/// widget extension knows which server to talk to. Credentials live in the Keychain.
public struct HAServerStore: Sendable {
    public static let key = "Hausmeister.server"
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

    public func load() -> HAServerConfiguration? {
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
