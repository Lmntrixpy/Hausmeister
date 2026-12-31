import Foundation

/// Credentials for one server, persisted as a single Keychain item.
public enum HACredentials: Codable, Sendable, Equatable {
    /// OAuth tokens from the `/auth/token` endpoint. `clientID` must be replayed on refresh.
    case oauth(HAOAuthTokens)
    /// A long-lived access token created in the user's HA profile. It cannot be refreshed.
    case longLivedToken(String)
}

public struct HAOAuthTokens: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date
    public var clientID: String

    public init(accessToken: String, refreshToken: String, expiresAt: Date, clientID: String) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.clientID = clientID
    }

    /// True if the access token expires within `leeway` seconds.
    public func isExpiring(within leeway: TimeInterval = 60, now: Date = Date()) -> Bool {
        expiresAt.timeIntervalSince(now) <= leeway
    }
}

/// Persists `HACredentials` per server id in a `SecureStore`.
public struct CredentialStore: Sendable {
    private let store: any SecureStore

    public init(store: any SecureStore = KeychainStore()) {
        self.store = store
    }

    private func account(_ serverID: UUID) -> String { "server.\(serverID.uuidString)" }

    public func load(serverID: UUID) throws -> HACredentials? {
        // The demo home accepts everyone; nothing is stored for it.
        if serverID == HAServerConfiguration.demo.id { return .longLivedToken("demo") }
        guard let data = try store.load(account: account(serverID)) else { return nil }
        return try JSONDecoder().decode(HACredentials.self, from: data)
    }

    public func save(_ credentials: HACredentials, serverID: UUID) throws {
        try store.save(JSONEncoder().encode(credentials), account: account(serverID))
    }

    public func delete(serverID: UUID) throws {
        try store.delete(account: account(serverID))
    }
}
