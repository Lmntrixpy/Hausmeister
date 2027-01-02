import Foundation

/// Short-lived REST access for processes without a live connection: widgets, controls and
/// App Intents. Reads the server from the shared `HAServerStore` and the token from the
/// shared Keychain group; refreshes the access token like the app does (HA refresh tokens
/// do not rotate, so app and extension refreshing at the same time is harmless).
public final class HAExtensionSession: Sendable {
    public let server: HAServerConfiguration
    public let rest: HARESTClient
    public let auth: AuthenticationManager

    public init(server: HAServerConfiguration, credentialStore: CredentialStore = CredentialStore(),
                transport: any HTTPTransport = URLSessionHTTPTransport()) {
        self.server = server
        let resolver = ServerURLResolver(candidates: server.candidateURLs, transport: transport)
        let baseURL: @Sendable () async throws -> URL = { try await resolver.activeURL() }
        let auth = AuthenticationManager(
            serverID: server.id,
            credentialStore: credentialStore,
            tokenEndpoint: TokenEndpoint(transport: transport),
            baseURL: baseURL
        )
        self.auth = auth
        rest = HARESTClient(transport: transport, baseURL: baseURL) { force in
            try await auth.accessToken(forceRefresh: force)
        }
    }

    /// The session for the server in use (the active home or the demo), or
    /// `HAError.notAuthenticated` when there is none or it has no credentials.
    public static func current(serverStore: HAServerStore = HAServerStore(),
                               credentialStore: CredentialStore = CredentialStore()) async throws -> HAExtensionSession {
        try await open(serverStore.load(), credentialStore: credentialStore)
    }

    /// The session for the home of a configured entity (`HAServerStore.server(for:)`).
    public static func home(_ id: UUID?, serverStore: HAServerStore = HAServerStore(),
                            credentialStore: CredentialStore = CredentialStore()) async throws -> HAExtensionSession {
        try await open(serverStore.server(for: id), credentialStore: credentialStore)
    }

    private static func open(_ server: HAServerConfiguration?, credentialStore: CredentialStore) async throws -> HAExtensionSession {
        guard let server else { throw HAError.notAuthenticated }
        // This process may be older than the last change in the app.
        HAServerAccessRegistry.shared.reload()
        let session = HAExtensionSession(server: server, credentialStore: credentialStore)
        guard await session.auth.hasCredentials else { throw HAError.notAuthenticated }
        return session
    }

    /// States of the given entities, fetched one by one (`/api/states/<id>`), so a widget with
    /// three entities does not download the whole instance. Missing entities are left out.
    public func states(_ entityIDs: [String]) async throws -> [String: HAEntityState] {
        let unique = Array(Set(entityIDs))
        if unique.count > 25 {
            let all = try await rest.states()
            return Dictionary(all.filter { unique.contains($0.entityID) }.map { ($0.entityID, $0) }) { a, _ in a }
        }
        return try await withThrowingTaskGroup(of: HAEntityState?.self) { group in
            for id in unique { group.addTask { try await self.rest.state(entityID: id) } }
            var result: [String: HAEntityState] = [:]
            for try await state in group { if let state { result[state.entityID] = state } }
            return result
        }
    }
}
