import CryptoKit
import Foundation

/// A value that is kept equal on this device and in iCloud.
public struct CloudSyncItem {
    /// What to do when device and iCloud hold different values and neither is known to be newer.
    public enum ConflictRule: Sendable {
        /// Settings: iCloud wins.
        case cloudWins
        /// Logins and keys: change nothing and let the user decide. A replaced private key
        /// could not be recovered.
        case ask
    }

    public let key: String
    public let store: any CloudStore
    public let conflictRule: ConflictRule
    /// Whether removing the value here removes it on the other devices too.
    public let propagatesDeletion: Bool
    /// The local value in a stable encoding. Must throw when it cannot be read right now;
    /// nil means it does not exist.
    public let read: () throws -> Data?
    public let write: (Data?) throws -> Void

    public init(key: String, store: any CloudStore, conflictRule: ConflictRule = .cloudWins, propagatesDeletion: Bool = true,
                read: @escaping () throws -> Data?, write: @escaping (Data?) throws -> Void) {
        self.key = key
        self.store = store
        self.conflictRule = conflictRule
        self.propagatesDeletion = propagatesDeletion
        self.read = read
        self.write = write
    }
}

/// Three-way comparison of device, iCloud and the value both had last ("base").
///
/// The bases are fingerprints in the device-only Keychain. A marker in the user defaults
/// has to match: after a reinstall (defaults gone, Keychain kept) or a restore on a new
/// device (the other way round) values are missing that nobody deleted, so the bases are
/// dropped instead of being taken for deletions.
@MainActor
public final class CloudSyncEngine {
    public struct Report: Equatable, Sendable {
        /// Keys whose local value was replaced.
        public var pulled: Set<String> = []
        /// Keys left alone because the user has to choose.
        public var conflicts: Set<String> = []

        public init() {}
    }

    enum Decision: Equatable { case nothing, settle, push, pull, conflict }

    private struct State: Codable {
        var marker = UUID().uuidString
        var bases: [String: String] = [:]
    }

    public static let markerKey = "Hausmeister.icloud.marker"
    private static let account = "state"
    private let stateStore: any SecureStore
    private let defaults: UserDefaults

    public init(stateStore: any SecureStore = KeychainStore(service: "Hausmeister.icloud.state", accessGroup: nil),
                defaults: UserDefaults = .standard) {
        self.stateStore = stateStore
        self.defaults = defaults
    }

    // MARK: Syncing

    public func sync(_ items: [CloudSyncItem]) -> Report {
        var report = Report()
        guard var state = try? loadState() else { return report }
        for item in items {
            do {
                let local = try item.read()
                let cloud = try item.store.load(item.key)
                switch Self.decide(local: local, cloud: cloud, base: state.bases[item.key], item: item) {
                case .nothing:
                    break
                case .settle:
                    state.bases[item.key] = Self.fingerprint(local)
                case .push:
                    try item.store.save(CloudRecord(value: local), for: item.key)
                    state.bases[item.key] = Self.fingerprint(local)
                case .pull:
                    try item.write(cloud?.value)
                    state.bases[item.key] = Self.fingerprint(cloud?.value)
                    report.pulled.insert(item.key)
                case .conflict:
                    report.conflicts.insert(item.key)
                }
            } catch {
                // E.g. locked device: try again next time, never guess.
                HALog.auth.error("iCloud sync of one value failed: \(String(describing: type(of: error)), privacy: .public)")
            }
        }
        saveState(state)
        return report
    }

    /// Ends a conflict with the user's choice.
    public func resolve(_ item: CloudSyncItem, useCloud: Bool) throws {
        var state = try loadState()
        if useCloud {
            guard let cloud = try item.store.load(item.key) else { return }
            try item.write(cloud.value)
            state.bases[item.key] = Self.fingerprint(cloud.value)
        } else {
            let local = try item.read()
            try item.store.save(CloudRecord(value: local), for: item.key)
            state.bases[item.key] = Self.fingerprint(local)
        }
        saveState(state)
    }

    /// Forgets what was synced, so values missing on this device count as "not here yet".
    public func forget(where matches: (String) -> Bool = { _ in true }) {
        guard var state = try? loadState() else { return }
        state.bases = state.bases.filter { !matches($0.key) }
        saveState(state)
    }

    static func decide(local: Data?, cloud: CloudRecord?, base: String?, item: CloudSyncItem) -> Decision {
        let localPrint = fingerprint(local)
        guard let cloud else {
            // Nothing in iCloud: upload new or changed values. Unchanged ones stay away, so
            // emptying iCloud on one device is not undone by the others.
            return local == nil || localPrint == base ? .nothing : .push
        }
        let cloudPrint = fingerprint(cloud.value)
        if localPrint == cloudPrint { return .settle }
        if base == cloudPrint { return local == nil && !item.propagatesDeletion ? .nothing : .push }
        if base == localPrint || local == nil { return .pull }
        if cloud.value == nil { return .push }
        return item.conflictRule == .ask ? .conflict : .pull
    }

    private static func fingerprint(_ value: Data?) -> String {
        guard let value else { return "-" }
        return Data(SHA256.hash(data: value)).base64EncodedString()
    }

    // MARK: State

    private func loadState() throws -> State {
        if let data = try stateStore.load(account: Self.account),
           let state = try? JSONDecoder().decode(State.self, from: data),
           state.marker == defaults.string(forKey: Self.markerKey) {
            return state
        }
        return State()
    }

    private func saveState(_ state: State) {
        do {
            try stateStore.save(JSONEncoder().encode(state), account: Self.account)
            defaults.set(state.marker, forKey: Self.markerKey)
        } catch {
            HALog.auth.error("Saving the iCloud sync state failed")
        }
    }
}

/// A Home Assistant server found in iCloud, offered on a new device.
public struct CloudHome: Identifiable, Equatable, Sendable {
    public var server: HAServerConfiguration
    public var hasLogin: Bool
    public var id: UUID { server.id }

    public init(server: HAServerConfiguration, hasLogin: Bool) {
        self.server = server
        self.hasLogin = hasLogin
    }

    /// The id a server has in iCloud. Devices that signed in separately gave it different ids;
    /// the same external address makes it one home, with the smallest id, so that all devices
    /// agree. Local addresses do not count: 192.168.1.10 is a different server elsewhere.
    public static func cloudID(for server: HAServerConfiguration, among known: [HAServerConfiguration]) -> UUID {
        known.filter { $0.id == server.id || isSame($0, server) }.map(\.id).min { $0.uuidString < $1.uuidString } ?? server.id
    }

    /// One entry per home.
    public static func unique(_ homes: [CloudHome]) -> [CloudHome] {
        let servers = homes.map(\.server)
        return homes.filter { cloudID(for: $0.server, among: servers) == $0.id }
            .sorted { $0.server.name.localizedStandardCompare($1.server.name) == .orderedAscending }
    }

    /// Whether this home is already among the given ones.
    public func isKnown(among servers: [HAServerConfiguration]) -> Bool {
        servers.contains { $0.id == id || Self.isSame($0, server) }
    }

    private static func isSame(_ lhs: HAServerConfiguration, _ rhs: HAServerConfiguration) -> Bool {
        guard let left = lhs.externalURL?.originString.lowercased() else { return false }
        return left == rhs.externalURL?.originString.lowercased()
    }
}
