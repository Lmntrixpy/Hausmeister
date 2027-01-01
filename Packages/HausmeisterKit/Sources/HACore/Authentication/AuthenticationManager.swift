import Foundation

/// Owns the credentials of one server and hands out valid access tokens.
///
/// - Tokens are refreshed shortly before expiry; concurrent callers share one refresh.
/// - A rejected refresh token deletes the stored credentials and emits
///   `.reauthenticationRequired` so the UI can show the login again.
/// - Network failures during refresh are rethrown without logging the user out.
public actor AuthenticationManager {
    public enum Event: Sendable, Equatable {
        case reauthenticationRequired
    }

    public let serverID: UUID
    private let credentialStore: CredentialStore
    private let tokenEndpoint: TokenEndpoint
    private let baseURL: @Sendable () async throws -> URL
    private var credentials: HACredentials?
    private var refreshTask: Task<HAOAuthTokens, Error>?
    private var eventContinuations: [UUID: AsyncStream<Event>.Continuation] = [:]

    public init(
        serverID: UUID,
        credentialStore: CredentialStore,
        tokenEndpoint: TokenEndpoint,
        baseURL: @escaping @Sendable () async throws -> URL
    ) {
        self.serverID = serverID
        self.credentialStore = credentialStore
        self.tokenEndpoint = tokenEndpoint
        self.baseURL = baseURL
        self.credentials = try? credentialStore.load(serverID: serverID)
    }

    public var hasCredentials: Bool { credentials != nil }

    public func events() -> AsyncStream<Event> {
        let id = UUID()
        return AsyncStream { continuation in
            eventContinuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeContinuation(id) }
            }
        }
    }

    private func removeContinuation(_ id: UUID) {
        eventContinuations[id] = nil
    }

    public func store(_ credentials: HACredentials) throws {
        try credentialStore.save(credentials, serverID: serverID)
        self.credentials = credentials
    }

    /// Returns an access token, refreshing it first if it is about to expire or `forceRefresh` is set
    /// (used after the server rejected the current token).
    public func accessToken(forceRefresh: Bool = false) async throws -> String {
        switch credentials {
        case nil:
            throw HAError.notAuthenticated
        case .longLivedToken(let token):
            return token
        case .oauth(let tokens):
            if !forceRefresh, !tokens.isExpiring() { return tokens.accessToken }
            return try await refreshed(tokens).accessToken
        }
    }

    /// Access token plus its remaining lifetime in seconds, as the frontend's external auth
    /// (`externalAuthSetToken`) expects it. Long-lived tokens report 30 minutes; the frontend
    /// asks again when that runs out.
    public func accessTokenWithLifetime(forceRefresh: Bool = false) async throws -> (token: String, expiresIn: Int) {
        switch credentials {
        case nil:
            throw HAError.notAuthenticated
        case .longLivedToken(let token):
            return (token, 1800)
        case .oauth(var tokens):
            if forceRefresh || tokens.isExpiring() { tokens = try await refreshed(tokens) }
            return (tokens.accessToken, max(0, Int(tokens.expiresAt.timeIntervalSinceNow)))
        }
    }

    private func refreshed(_ tokens: HAOAuthTokens) async throws -> HAOAuthTokens {
        if let refreshTask { return try await refreshTask.value }
        let endpoint = tokenEndpoint
        let baseURL = baseURL
        let task = Task<HAOAuthTokens, Error> {
            try await endpoint.refresh(tokens, baseURL: try await baseURL())
        }
        refreshTask = task
        defer { refreshTask = nil }
        do {
            let updated = try await task.value
            try? store(.oauth(updated))
            HALog.auth.debug("Access token refreshed")
            return updated
        } catch HAError.reauthenticationRequired {
            HALog.auth.error("Refresh token rejected – re-authentication required")
            invalidateCredentials()
            throw HAError.reauthenticationRequired
        }
    }

    /// Called when the server rejects even a freshly refreshed token, or the refresh token itself.
    public func invalidateCredentials() {
        try? credentialStore.delete(serverID: serverID)
        credentials = nil
        for continuation in eventContinuations.values {
            continuation.yield(.reauthenticationRequired)
        }
    }

    /// Removes the local credentials and revokes the refresh token on the server (best effort).
    /// - Parameter revoke: false when other devices use the same token (iCloud sign-in).
    public func signOut(revoke: Bool = true) async {
        if revoke, case .oauth(let tokens) = credentials, let url = try? await baseURL() {
            await tokenEndpoint.revoke(refreshToken: tokens.refreshToken, baseURL: url)
        }
        try? credentialStore.delete(serverID: serverID)
        credentials = nil
    }
}
