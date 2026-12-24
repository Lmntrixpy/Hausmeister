import Foundation
import HACore

/// Persists the (non-secret) server configuration. Credentials live in the Keychain.
struct ServerStore {
    private let defaults: UserDefaults
    private let key = "Hausmeister.server"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> HAServerConfiguration? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(HAServerConfiguration.self, from: data)
    }

    func save(_ server: HAServerConfiguration) {
        if let data = try? JSONEncoder().encode(server) {
            defaults.set(data, forKey: key)
        }
    }

    func clear() {
        defaults.removeObject(forKey: key)
    }
}
