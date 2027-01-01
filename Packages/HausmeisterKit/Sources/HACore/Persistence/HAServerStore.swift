import CryptoKit
import Foundation

/// Persists the (non-secret) configuration of the user's homes in the shared App Group
/// defaults, so the widget extension knows which servers to talk to. Credentials live in the
/// Keychain, one entry per home.
///
/// One home is active: the one the app shows. Widgets and Shortcuts name their home
/// themselves (`HAScopedID`) and do not depend on it.
public struct HAServerStore: Sendable {
    /// Up to version 2.6: the only server. Read once and moved into the list.
    public static let key = "Hausmeister.server"
    public static let homesKey = "Hausmeister.servers"
    public static let activeKey = "Hausmeister.activeServer"
    public static let demoKey = "Hausmeister.demoActive"
    static let formerKey = "Hausmeister.formerServers"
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

    // MARK: Demo

    /// True while the demo home is used instead of the user's own homes.
    public var isDemoActive: Bool { defaults().bool(forKey: Self.demoKey) }

    /// Switches the demo on or off. The user's own homes stay stored next to it.
    public func setDemoActive(_ active: Bool) {
        if active { defaults().set(true, forKey: Self.demoKey) } else { defaults().removeObject(forKey: Self.demoKey) }
    }

    // MARK: Reading

    /// The server in use: the demo home while the demo runs, else the active home.
    public func load() -> HAServerConfiguration? {
        isDemoActive ? .demo : loadHome()
    }

    /// The active home, also while the demo runs.
    public func loadHome() -> HAServerConfiguration? {
        let homes = homes()
        let active = defaults().string(forKey: Self.activeKey).flatMap(UUID.init(uuidString:))
        return homes.first { $0.id == active } ?? homes.first
    }

    /// All homes in the order they were added.
    public func homes() -> [HAServerConfiguration] {
        let shared = defaults()
        if let data = shared.data(forKey: Self.homesKey) {
            return (try? JSONDecoder().decode([HAServerConfiguration].self, from: data)) ?? []
        }
        for store in [shared, legacy()].compactMap({ $0 }) {
            guard let data = store.data(forKey: Self.key),
                  let server = try? JSONDecoder().decode(HAServerConfiguration.self, from: data) else { continue }
            write([server])
            store.removeObject(forKey: Self.key)
            return [server]
        }
        return []
    }

    public func home(_ id: UUID) -> HAServerConfiguration? { homes().first { $0.id == id } }

    /// The server a widget, control or Shortcut refers to. While the demo runs that is always
    /// the demo. Without an id (configured before there were several homes) it is the first
    /// home. nil when the home was removed: never another one, whose entities may have the
    /// same names.
    public func server(for id: UUID?) -> HAServerConfiguration? {
        if isDemoActive { return .demo }
        let homes = homes()
        guard let id else { return homes.first }
        return homes.first { $0.id == id }
    }

    // MARK: Changing

    /// Adds the home, or updates it when it is already stored. Does not activate it.
    public func save(_ server: HAServerConfiguration) {
        var homes = homes()
        if let index = homes.firstIndex(where: { $0.id == server.id }) {
            homes[index] = server
        } else {
            // The implicit choice (the first home) stays the active one.
            if let current = loadHome() { activate(current.id) }
            homes.append(server)
        }
        write(homes)
    }

    public func activate(_ id: UUID) {
        defaults().set(id.uuidString, forKey: Self.activeKey)
    }

    /// Removes the home. If it was active, the first remaining one takes over.
    public func remove(_ id: UUID) {
        let homes = homes()
        guard let server = homes.first(where: { $0.id == id }) else { return }
        if let fingerprint = Self.fingerprint(server) {
            var former = defaults().dictionary(forKey: Self.formerKey) as? [String: String] ?? [:]
            former[fingerprint] = id.uuidString
            defaults().set(former, forKey: Self.formerKey)
        }
        if defaults().string(forKey: Self.activeKey) == id.uuidString { defaults().removeObject(forKey: Self.activeKey) }
        write(homes.filter { $0.id != id })
    }

    /// Takes over a complete list (Apple Watch: the iPhone's).
    public func replace(with homes: [HAServerConfiguration]) {
        if homes != self.homes() { write(homes) }
    }

    /// Forgets all homes.
    public func clear() {
        for key in [Self.key, Self.homesKey, Self.activeKey, Self.formerKey] { defaults().removeObject(forKey: key) }
        legacy()?.removeObject(forKey: Self.key)
    }

    /// The id this server already has here: because it is stored, or was before signing out.
    /// Signing in again then keeps widgets, Shortcuts and settings working.
    public func knownID(for server: HAServerConfiguration) -> UUID? {
        if let stored = homes().first(where: { Self.isSame($0, server) }) { return stored.id }
        let former = defaults().dictionary(forKey: Self.formerKey) as? [String: String]
        return Self.fingerprint(server).flatMap { former?[$0] }.flatMap(UUID.init(uuidString:))
    }

    // MARK: Helpers

    private func write(_ homes: [HAServerConfiguration]) {
        if let data = try? JSONEncoder().encode(homes) { defaults().set(data, forKey: Self.homesKey) }
    }

    /// The external address decides. Local addresses only count when one side has no external
    /// one: two homes may both use 192.168.1.10.
    private static func isSame(_ lhs: HAServerConfiguration, _ rhs: HAServerConfiguration) -> Bool {
        func equal(_ a: URL?, _ b: URL?) -> Bool {
            guard let a, let b else { return false }
            return a.originString.lowercased() == b.originString.lowercased()
        }
        if lhs.externalURL != nil, rhs.externalURL != nil { return equal(lhs.externalURL, rhs.externalURL) }
        return equal(lhs.internalURL, rhs.internalURL)
    }

    /// Hashed, so no address stays behind after signing out.
    private static func fingerprint(_ server: HAServerConfiguration) -> String? {
        guard let address = (server.externalURL ?? server.internalURL)?.originString.lowercased() else { return nil }
        return Data(SHA256.hash(data: Data(address.utf8))).base64EncodedString()
    }
}
