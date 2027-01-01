import Foundation

/// Errors surfaced by the Home Assistant client layer.
public enum HAError: Error, Sendable, Equatable, LocalizedError {
    /// No usable credentials exist – the user must sign in (again).
    case notAuthenticated
    /// The refresh token was rejected; credentials were removed and a new login is required.
    case reauthenticationRequired
    /// The WebSocket `auth` step was rejected by the server.
    case authenticationRejected(String)
    /// The server answered a request with an error (`code`, `message`).
    case server(code: String, message: String)
    /// HTTP status other than 2xx.
    case http(status: Int, body: String)
    case invalidURL(String)
    case invalidResponse(String)
    case notConnected
    case connectionLost
    case timeout
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .notAuthenticated: String(localized: "Nicht angemeldet.")
        case .reauthenticationRequired: String(localized: "Die Sitzung ist abgelaufen. Bitte erneut anmelden.")
        case .authenticationRejected(let m): String(localized: "Anmeldung abgelehnt: \(m)")
        case .server(let code, let message): String(localized: "Home Assistant meldet einen Fehler (\(code)): \(message)")
        case .http(let status, _): String(localized: "HTTP-Fehler \(status).")
        case .invalidURL(let url): String(localized: "Ungültige Adresse: \(url)")
        case .invalidResponse(let detail): String(localized: "Unerwartete Antwort von Home Assistant: \(detail)")
        case .notConnected: String(localized: "Keine Verbindung zu Home Assistant.")
        case .connectionLost: String(localized: "Die Verbindung zu Home Assistant wurde unterbrochen.")
        case .timeout: String(localized: "Zeitüberschreitung bei der Anfrage.")
        case .cancelled: String(localized: "Abgebrochen.")
        }
    }
}
