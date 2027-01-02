import HACore
import HADashboard
import HATerminal
import Observation
import UIKit

extension Notification.Name {
    /// Values from iCloud replaced local ones; open screens reload what they hold.
    static let cloudSyncDidPull = Notification.Name("Hausmeister.cloudSyncDidPull")
}

/// Which values the app keeps in iCloud, and when they are compared.
///
/// Everything is off until the user switches it on. Cosmetic settings use the iCloud
/// key-value store; whatever describes the home (addresses, dashboards, host keys) and all
/// secrets go to iCloud Keychain, which is end-to-end encrypted. Kiosk mode, app lock,
/// device sensors and the mobile-app registration belong to one device and are not synced.
@MainActor
@Observable
final class CloudSync {
    static let shared = CloudSync()

    enum Scope: String, CaseIterable {
        case settings, login, ssh

        var storageKey: String { "Hausmeister.icloud.\(rawValue)" }
    }

    private(set) var enabled: Set<Scope>
    /// Logins or keys that differ between this device and iCloud; the user chooses.
    private(set) var conflicts: Set<Scope> = []
    /// Applies pulled values to the running session.
    @ObservationIgnored var onPull: ((Set<String>) -> Void)?

    @ObservationIgnored private var conflictKeys: Set<String> = []
    @ObservationIgnored private let engine = CloudSyncEngine()
    @ObservationIgnored private let keychain = CloudKeychainStore()
    @ObservationIgnored private let keyValue = CloudKeyValueStore()
    @ObservationIgnored private let credentials = CredentialStore()
    @ObservationIgnored private let access = HAServerAccessStore()
    @ObservationIgnored private let servers = HAServerStore()

    private init() {
        enabled = Set(Scope.allCases.filter { UserDefaults.standard.bool(forKey: $0.storageKey) })
        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                if UIApplication.shared.applicationState != .background { CloudSync.shared.sync() }
            }
        }
        NSUbiquitousKeyValueStore.default.synchronize()
    }

    // MARK: Syncing

    /// Compares everything that is switched on. Cheap; called when the app comes and goes.
    /// Returns the keys whose local value was replaced.
    @discardableResult
    func sync() -> Set<String> {
        guard !enabled.isEmpty, !servers.isDemoActive else { return [] }
        let report = engine.sync(items(for: enabled))
        setConflicts(report.conflicts)
        guard !report.pulled.isEmpty else { return [] }
        onPull?(report.pulled)
        NotificationCenter.default.post(name: .cloudSyncDidPull, object: nil)
        return report.pulled
    }

    private func setConflicts(_ keys: Set<String>) {
        conflictKeys = keys
        conflicts = Set(Scope.allCases.filter { scope in keys.contains { Self.isSecret($0, of: scope) } })
    }

    /// An address the user just typed and reached beats the one in iCloud; an address left
    /// empty is completed from there.
    func addressEntered(_ server: HAServerConfiguration) {
        guard !enabled.isEmpty else { return }
        let homeID = homeID(for: server)
        let item = serverItem(local: server.id, homeID: homeID)
        if let data = (try? keychain.load(item.key))?.value,
           let saved = try? JSONDecoder().decode(HAServerConfiguration.self, from: data) {
            var merged = server
            merged.internalURL = server.internalURL ?? saved.internalURL
            merged.externalURL = server.externalURL ?? saved.externalURL
            servers.save(merged)
        }
        try? engine.resolve(item, useCloud: false)
    }

    func set(_ scope: Scope, enabled isOn: Bool) {
        if isOn {
            // Start fresh: what is missing here comes from iCloud instead of being deleted there.
            let keys = Set(items(for: [scope]).map(\.key))
            engine.forget { keys.contains($0) }
            enabled.insert(scope)
        } else {
            enabled.remove(scope)
            conflicts.remove(scope)
        }
        UserDefaults.standard.set(isOn, forKey: scope.storageKey)
        if isOn { sync() }
    }

    func resolve(_ scope: Scope, useCloud: Bool) throws {
        // With several homes, the choice applies to all that differ.
        let items = items(for: [scope]).filter { conflictKeys.contains($0.key) && Self.isSecret($0.key, of: scope) }
        for item in items {
            try engine.resolve(item, useCloud: useCloud)
            setConflicts(conflictKeys.subtracting([item.key]))
        }
        if useCloud, !items.isEmpty {
            onPull?(Set(items.map(\.key)))
            NotificationCenter.default.post(name: .cloudSyncDidPull, object: nil)
        }
    }

    /// Removes everything from iCloud and switches syncing off. Values on devices stay.
    func deleteFromCloud() throws {
        for key in try keychain.keys() { try keychain.delete(key) }
        for key in try keyValue.keys() { try keyValue.delete(key) }
        Scope.allCases.forEach { set($0, enabled: false) }
        engine.forget()
    }

    // MARK: Homes in iCloud

    /// Servers other devices saved, for the login screen. Without those already here.
    func homes() -> [CloudHome] {
        guard let keys = try? keychain.keys() else { return [] }
        let here = servers.homes()
        return CloudHome.unique(keys.filter { $0.hasSuffix(".server") }.compactMap { key in
            guard let data = (try? keychain.load(key))?.value,
                  let server = try? JSONDecoder().decode(HAServerConfiguration.self, from: data) else { return nil }
            return CloudHome(server: server, hasLogin: login(of: server.id) != nil)
        }).filter { !$0.isKnown(among: here) }
    }

    func login(of homeID: UUID) -> HACredentials? {
        (try? keychain.load(Self.key(homeID, "login")))?.value.flatMap { try? JSONDecoder().decode(HACredentials.self, from: $0) }
    }

    /// Joins a home from iCloud: switches on what the other devices saved for it.
    func join(_ home: CloudHome) {
        let keys = Set((try? keychain.keys()) ?? [])
        let homeSettings = ["sidebar", "defaultDashboard", "quickActions", "favorites", "watchFavorites", "pushServer"].map { Self.key(home.id, $0) }
        var scopes: Set<Scope> = []
        if home.hasLogin { scopes.insert(.login) }
        if keys.contains(Self.key(home.id, "ssh.secrets")) { scopes.insert(.ssh) }
        if !keys.isDisjoint(with: homeSettings) || !((try? keyValue.keys()) ?? []).isEmpty { scopes.insert(.settings) }
        // Everything missing here comes from iCloud; nothing counts as deleted. Homes already
        // on this device stay in step, except for what is only now switched on.
        if servers.homes().isEmpty {
            engine.forget()
        } else {
            forget(homeID: home.id)
            let keys = Set(items(for: scopes.subtracting(enabled)).map(\.key))
            engine.forget { keys.contains($0) }
        }
        for scope in scopes {
            enabled.insert(scope)
            UserDefaults.standard.set(true, forKey: scope.storageKey)
        }
    }

    // MARK: Signing out

    /// Whether the sign-in of this device is the one in iCloud, i.e. other devices may use it.
    func isLoginShared(_ server: HAServerConfiguration) -> Bool {
        guard let mine = try? credentials.load(serverID: server.id), let shared = login(of: homeID(for: server)) else { return false }
        return HAWatchContext.transferable(mine) == shared
    }

    /// Tells the other devices that the sign-in is gone.
    func deleteLogin(_ server: HAServerConfiguration) {
        let homeID = homeID(for: server)
        for name in ["login", "access"] where (try? keychain.load(Self.key(homeID, name))) != nil {
            try? keychain.save(CloudRecord(value: nil), for: Self.key(homeID, name))
        }
    }

    /// After signing out here: values deleted on this device are not deletions in iCloud.
    func signedOut(_ server: HAServerConfiguration) {
        forget(homeID: homeID(for: server))
        let prefix = key("", of: server)
        setConflicts(conflictKeys.filter { !$0.hasPrefix(prefix) })
    }

    private func forget(homeID: UUID) {
        engine.forget { $0.hasPrefix("home.\(homeID.uuidString).") }
    }

    // MARK: Items

    /// The name of a home's value in iCloud, as reported by `sync()`.
    func key(_ name: String, of server: HAServerConfiguration) -> String { Self.key(homeID(for: server), name) }

    private static func key(_ homeID: UUID, _ name: String) -> String { "home.\(homeID.uuidString).\(name)" }

    /// Whether the user is asked when this value differs, and for which switch.
    private static func isSecret(_ key: String, of scope: Scope) -> Bool {
        switch scope {
        case .settings: false
        case .login: key.hasSuffix(".login") || key.hasSuffix(".access")
        case .ssh: key.hasSuffix(".ssh.secrets")
        }
    }

    private func homeID(for server: HAServerConfiguration) -> UUID {
        let known = ((try? keychain.keys()) ?? []).filter { $0.hasSuffix(".server") }.compactMap { key in
            (try? keychain.load(key))?.value.flatMap { try? JSONDecoder().decode(HAServerConfiguration.self, from: $0) }
        }
        return CloudHome.cloudID(for: server, among: known)
    }

    private func items(for scopes: Set<Scope>) -> [CloudSyncItem] {
        var items: [CloudSyncItem] = []
        if scopes.contains(.settings) {
            items += [
                AppearancePreference.storageKey, AccentSource.storageKey, AccentSource.customColorKey,
                CustomCardPreference.storageKey, "entityListSort", "entityListSortDescending",
            ].map { plain($0, as: $0, in: keyValue) }
        }
        if !scopes.isDisjoint(with: [.settings, .ssh]) {
            items.append(plain(SSHKnownHosts.storageKey, as: "app.knownHosts", in: keychain))
        }
        for server in servers.homes() { items += homeItems(for: scopes, server: server) }
        return items
    }

    /// Everything that belongs to one home. All homes of this device are compared.
    private func homeItems(for scopes: Set<Scope>, server: HAServerConfiguration) -> [CloudSyncItem] {
        let homeID = homeID(for: server)
        // The address is needed for everything that belongs to a home.
        var items = [serverItem(local: server.id, homeID: homeID)]
        if scopes.contains(.settings) {
            items += [
                json(SidebarPreferences.storageKey(serverID: server.id), as: Self.key(homeID, "sidebar")),
                json(HAQuickAction.storageKey(serverID: server.id), as: Self.key(homeID, "quickActions")),
                plain(DefaultDashboardPreference.storageKey(serverID: server.id), as: Self.key(homeID, "defaultDashboard"), in: keychain),
                plain(FavoriteEntities.storageKey(serverID: server.id), as: Self.key(homeID, "favorites"), in: keychain),
                plain(WatchSync.favoritesKey(server.id), as: Self.key(homeID, "watchFavorites"), in: keychain),
                plain(PushServerClient.urlKey(server.id), as: Self.key(homeID, "pushServer"), in: keychain),
            ]
        }
        if !scopes.isDisjoint(with: [.settings, .ssh]) { items.append(sshProfileItem(server: server, homeID: homeID)) }
        if scopes.contains(.login) { items += [accessItem(local: server.id, homeID: homeID), loginItem(local: server.id, homeID: homeID)] }
        if scopes.contains(.ssh) {
            let secrets = SSHSecrets(serverID: server.id)
            items.append(CloudSyncItem(key: Self.key(homeID, "ssh.secrets"), store: keychain, conflictRule: .ask,
                                       read: { try secrets.exported() }, write: { try secrets.replace(with: $0) }))
        }
        return items
    }

    /// A property-list value in the user defaults (text, number, list, dictionary).
    private func plain(_ defaultsKey: String, as key: String, in store: any CloudStore) -> CloudSyncItem {
        CloudSyncItem(key: key, store: store, read: {
            guard let value = UserDefaults.standard.object(forKey: defaultsKey), JSONSerialization.isValidJSONObject([value]) else { return nil }
            return try JSONSerialization.data(withJSONObject: [value], options: .sortedKeys)
        }, write: { data in
            let value = try data.map { try JSONSerialization.jsonObject(with: $0) as? [Any] }??.first
            if let value { UserDefaults.standard.set(value, forKey: defaultsKey) } else { UserDefaults.standard.removeObject(forKey: defaultsKey) }
        })
    }

    /// Encoded JSON in the user defaults; key order is made stable for comparing.
    private func json(_ defaultsKey: String, as key: String) -> CloudSyncItem {
        CloudSyncItem(key: key, store: keychain, read: {
            guard let data = UserDefaults.standard.data(forKey: defaultsKey) else { return nil }
            return try JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: data), options: .sortedKeys)
        }, write: { data in
            if let data { UserDefaults.standard.set(data, forKey: defaultsKey) } else { UserDefaults.standard.removeObject(forKey: defaultsKey) }
        })
    }

    /// The server keeps its local id on this device; settings and registration hang on it.
    private func serverItem(local id: UUID, homeID: UUID) -> CloudSyncItem {
        CloudSyncItem(key: Self.key(homeID, "server"), store: keychain, propagatesDeletion: false, read: { [servers] in
            guard var server = servers.home(id) else { return nil }
            server.id = homeID
            return try Self.encode(server)
        }, write: { [servers] data in
            guard let data else { return }
            var server = try JSONDecoder().decode(HAServerConfiguration.self, from: data)
            server.id = id
            servers.save(server)
        })
    }

    /// The refresh token without the short-lived access token. Home Assistant's refresh tokens
    /// do not rotate, so several devices can use one (as the Apple Watch does).
    private func loginItem(local id: UUID, homeID: UUID) -> CloudSyncItem {
        CloudSyncItem(key: Self.key(homeID, "login"), store: keychain, conflictRule: .ask, propagatesDeletion: false, read: { [credentials] in
            try credentials.load(serverID: id).map { try Self.encode(HAWatchContext.transferable($0)) }
        }, write: { [credentials] data in
            if let data {
                try credentials.save(JSONDecoder().decode(HACredentials.self, from: data), serverID: id)
            } else {
                try credentials.delete(serverID: id)
            }
        })
    }

    /// Client certificate and headers. Without them, the sign-in is of no use on a new device.
    private func accessItem(local id: UUID, homeID: UUID) -> CloudSyncItem {
        CloudSyncItem(key: Self.key(homeID, "access"), store: keychain, conflictRule: .ask, read: { [access] in
            try access.load(serverID: id).map { try Self.encode($0) }
        }, write: { [access] data in
            try access.save(data.map { try JSONDecoder().decode(HAServerAccess.self, from: $0) }, serverID: id)
        })
    }

    /// The font size stays per device (iPhone and iPad need different ones).
    private func sshProfileItem(server: HAServerConfiguration, homeID: UUID) -> CloudSyncItem {
        let store = SSHProfileStore()
        let standardSize = SSHProfile(host: "").fontSize
        return CloudSyncItem(key: Self.key(homeID, "ssh.profile"), store: keychain, read: {
            guard UserDefaults.standard.data(forKey: SSHProfileStore.key(serverID: server.id)) != nil else { return nil }
            var profile = store.load(server: server)
            profile.fontSize = standardSize
            return try Self.encode(profile)
        }, write: { data in
            guard let data else { return store.clear(serverID: server.id) }
            var profile = try JSONDecoder().decode(SSHProfile.self, from: data)
            profile.fontSize = store.load(server: server).fontSize
            store.save(profile, serverID: server.id)
        })
    }

    private static func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(value)
    }
}
