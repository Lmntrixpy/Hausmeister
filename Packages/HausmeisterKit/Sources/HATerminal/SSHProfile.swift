import Foundation
import HACore

/// How the shell signs in: with a password or with a private key ("passwordless").
public enum SSHAuthenticationKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case password
    case publicKey

    public var id: String { rawValue }
}

/// Connection settings for the SSH shell of one Home Assistant server. Secrets (password,
/// private key, passphrase) are not part of it; they live in the Keychain (`SSHSecrets`).
public struct SSHProfile: Codable, Equatable, Sendable {
    public var host: String
    public var port: Int
    public var username: String
    public var authentication: SSHAuthenticationKind
    /// A `TerminalTheme` id, or `TerminalTheme.automaticID`.
    public var themeID: String
    public var fontSize: Double

    public static let defaultPort = 22
    public static let fontSizes: ClosedRange<Double> = 9...24

    public init(host: String, port: Int = defaultPort, username: String = "root",
                authentication: SSHAuthenticationKind = .password,
                themeID: String = TerminalTheme.automaticID, fontSize: Double = 13) {
        self.host = host
        self.port = port
        self.username = username
        self.authentication = authentication
        self.themeID = themeID
        self.fontSize = fontSize
    }

    /// Defaults for a server: the Home Assistant host (local address first) on port 22 as
    /// `root`, which is what the "Terminal & SSH" add-on uses.
    public init(server: HAServerConfiguration) {
        self.init(host: server.internalURL?.host() ?? server.externalURL?.host() ?? "")
    }

    public var isComplete: Bool {
        !host.trimmingCharacters(in: .whitespaces).isEmpty
            && !username.trimmingCharacters(in: .whitespaces).isEmpty
            && (1...65535).contains(port)
    }

    /// `user@host` (with `:port` when it is not 22).
    public var displayAddress: String {
        "\(username)@\(host)" + (port == Self.defaultPort ? "" : ":\(port)")
    }

    /// Key of the remembered host key.
    public var knownHostKey: String {
        "\(host.lowercased()):\(port)"
    }

    private enum CodingKeys: String, CodingKey {
        case host, port, username, authentication, themeID, fontSize
    }

    /// Lenient: settings written by later versions with missing fields still load.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        host = try container.decodeIfPresent(String.self, forKey: .host) ?? ""
        port = try container.decodeIfPresent(Int.self, forKey: .port) ?? Self.defaultPort
        username = try container.decodeIfPresent(String.self, forKey: .username) ?? "root"
        authentication = (try? container.decodeIfPresent(SSHAuthenticationKind.self, forKey: .authentication)) ?? .password
        themeID = try container.decodeIfPresent(String.self, forKey: .themeID) ?? TerminalTheme.automaticID
        fontSize = try container.decodeIfPresent(Double.self, forKey: .fontSize) ?? 13
    }
}

/// Stores the profile per server in the app's defaults (not the App Group: widgets don't need it).
public struct SSHProfileStore: Sendable {
    private let defaults: @Sendable () -> UserDefaults

    public init(defaults: @escaping @Sendable () -> UserDefaults = { .standard }) {
        self.defaults = defaults
    }

    public static func key(serverID: UUID) -> String { "Hausmeister.ssh.profile.\(serverID.uuidString)" }

    public func load(server: HAServerConfiguration) -> SSHProfile {
        guard let data = defaults().data(forKey: Self.key(serverID: server.id)),
              let profile = try? JSONDecoder().decode(SSHProfile.self, from: data)
        else { return SSHProfile(server: server) }
        return profile
    }

    public func save(_ profile: SSHProfile, serverID: UUID) {
        if let data = try? JSONEncoder().encode(profile) {
            defaults().set(data, forKey: Self.key(serverID: serverID))
        }
    }

    public func clear(serverID: UUID) {
        defaults().removeObject(forKey: Self.key(serverID: serverID))
    }
}

/// Password, private key and key passphrase of a server's shell, in the Keychain
/// (this device only, not shared with the extensions).
public struct SSHSecrets: Sendable {
    public enum Item: String, CaseIterable, Sendable {
        case password, privateKey, passphrase
    }

    private let store: any SecureStore
    private let serverID: UUID

    public init(serverID: UUID, store: any SecureStore = KeychainStore(service: "Hausmeister.ssh", accessGroup: nil)) {
        self.serverID = serverID
        self.store = store
    }

    private func account(_ item: Item) -> String { "\(serverID.uuidString).\(item.rawValue)" }

    public func load(_ item: Item) -> String? {
        guard let data = try? store.load(account: account(item)),
              let text = String(data: data, encoding: .utf8), !text.isEmpty
        else { return nil }
        return text
    }

    /// Saves the value; `nil` or empty removes it.
    public func save(_ value: String?, for item: Item) throws {
        if let value, !value.isEmpty {
            try store.save(Data(value.utf8), account: account(item))
        } else {
            try store.delete(account: account(item))
        }
    }

    // MARK: iCloud

    /// All secrets as one value, so a key and its passphrase always belong together. Throws
    /// when the Keychain cannot be read (locked device); nil when nothing is stored.
    public func exported() throws -> Data? {
        var values: [String: String] = [:]
        for item in Item.allCases {
            guard let data = try store.load(account: account(item)), !data.isEmpty else { continue }
            values[item.rawValue] = String(decoding: data, as: UTF8.self)
        }
        guard !values.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(values)
    }

    /// Replaces all secrets with an exported value; nil removes them.
    public func replace(with data: Data?) throws {
        let values = try data.map { try JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        for item in Item.allCases { try save(values[item.rawValue], for: item) }
    }

    public func clear() {
        for item in Item.allCases { try? store.delete(account: account(item)) }
    }
}
