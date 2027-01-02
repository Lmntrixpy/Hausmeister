import Foundation

/// Client for `/auth/token` (code exchange and refresh) and `/auth/revoke`.
public struct TokenEndpoint: Sendable {
    private let transport: any HTTPTransport
    private let now: @Sendable () -> Date

    public init(transport: any HTTPTransport = URLSessionHTTPTransport(), now: @escaping @Sendable () -> Date = Date.init) {
        self.transport = transport
        self.now = now
    }

    public func exchange(code: String, pkce: PKCE, clientID: String, baseURL: URL) async throws -> HAOAuthTokens {
        let json = try await post(baseURL, fields: [
            ("grant_type", "authorization_code"),
            ("code", code),
            ("client_id", clientID),
            ("code_verifier", pkce.verifier),
        ])
        guard let access = json["access_token"]?.stringValue,
              let refresh = json["refresh_token"]?.stringValue
        else { throw HAError.invalidResponse(String(localized: "Token-Antwort unvollständig")) }
        return HAOAuthTokens(
            accessToken: access,
            refreshToken: refresh,
            expiresAt: now().addingTimeInterval(json["expires_in"]?.doubleValue ?? 1800),
            clientID: clientID
        )
    }

    /// Returns new tokens (the refresh token stays the same: HA does not rotate it).
    /// Throws `HAError.reauthenticationRequired` if HA rejects the refresh token.
    public func refresh(_ tokens: HAOAuthTokens, baseURL: URL) async throws -> HAOAuthTokens {
        let json: JSONValue
        do {
            json = try await post(baseURL, fields: [
                ("grant_type", "refresh_token"),
                ("refresh_token", tokens.refreshToken),
                ("client_id", tokens.clientID),
            ])
        } catch HAError.http(let status, let body) where (status == 400 || status == 403) && Self.isFromHomeAssistant(body) {
            // `invalid_grant`: token revoked or user deleted. Retrying will not help.
            throw HAError.reauthenticationRequired
        }
        guard let access = json["access_token"]?.stringValue else {
            throw HAError.invalidResponse(String(localized: "access_token fehlt"))
        }
        var updated = tokens
        updated.accessToken = access
        updated.expiresAt = now().addingTimeInterval(json["expires_in"]?.doubleValue ?? 1800)
        return updated
    }

    /// A proxy in front of the server answers 400 or 403 too, e.g. when the client certificate
    /// has expired. That must not delete the sign-in.
    private static func isFromHomeAssistant(_ body: String) -> Bool {
        (try? JSONValue.parse(Data(body.utf8)))?["error"]?.stringValue != nil
    }

    public func revoke(refreshToken: String, baseURL: URL) async {
        let request = URLRequest.form(baseURL.appending(path: "auth/revoke"), fields: [("token", refreshToken)])
        _ = try? await transport.send(request)
    }

    private func post(_ baseURL: URL, fields: [(String, String)]) async throws -> JSONValue {
        let request = URLRequest.form(baseURL.appending(path: "auth/token"), fields: fields)
        let (data, response) = try await transport.send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw HAError.http(status: response.statusCode, body: String(decoding: data, as: UTF8.self))
        }
        return try JSONValue.parse(data)
    }
}
