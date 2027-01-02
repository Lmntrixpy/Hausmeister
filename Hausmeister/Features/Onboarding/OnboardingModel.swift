import Foundation
import HACore
import Observation

/// Drives the native sign-in: server address → auth provider → login-flow forms
/// (password, MFA, …) → authorization code → OAuth tokens.
@MainActor
@Observable
final class OnboardingModel {
    enum Step: Equatable {
        case server
        case provider([HAAuthProvider])
        case form(flowID: String, stepID: String, fields: [LoginFlowField], errors: [String: String])
        case longLivedToken
    }

    var step: Step = .server
    var externalURLText = ""
    var internalURLText = ""
    var isBusy = false
    var errorMessage: String?

    /// Field values of the current login form, keyed by field name.
    var textValues: [String: String] = [:]
    var boolValues: [String: Bool] = [:]
    var longLivedToken = ""
    /// Client certificate and headers, for a server behind an access proxy.
    var access = HAServerAccess()

    private let existingServer: HAServerConfiguration?
    /// A home from iCloud without a saved sign-in: only the addresses are filled in.
    private var cloudServer: HAServerConfiguration?
    private let transport: any HTTPTransport
    private var loginClient: LoginFlowClient?
    private var pkce: PKCE?

    /// The id of a server that is, or was, signed in on this device.
    private let knownID: (HAServerConfiguration) -> UUID?

    init(existingServer: HAServerConfiguration?, access: HAServerAccess = HAServerAccess(), transport: any HTTPTransport,
         knownID: @escaping (HAServerConfiguration) -> UUID? = { HAServerStore().knownID(for: $0) }) {
        self.knownID = knownID
        self.existingServer = existingServer
        self.transport = transport
        self.access = access
        externalURLText = existingServer?.externalURL?.absoluteString ?? ""
        internalURLText = existingServer?.internalURL?.absoluteString ?? ""
    }

    func prefill(_ server: HAServerConfiguration) {
        cloudServer = server
        externalURLText = server.externalURL?.absoluteString ?? ""
        internalURLText = server.internalURL?.absoluteString ?? ""
    }

    /// Takes over both addresses, so that none of another server is left behind.
    func prefill(_ server: DiscoveredServer) {
        cloudServer = nil
        errorMessage = nil
        externalURLText = server.externalURL?.absoluteString ?? ""
        internalURLText = server.internalURL?.absoluteString ?? ""
    }

    /// What to store with the sign-in. nil when nothing was entered for a server not known to be
    /// here: it may be signed in already, with its own access.
    var enteredAccess: HAServerAccess? {
        var entered = access
        entered.headers.removeAll { !$0.isValid }
        return entered.isEmpty && existingServer == nil ? nil : entered
    }

    var isReauthentication: Bool { existingServer != nil }

    var canConnect: Bool {
        !isBusy && (HAServerConfiguration.normalize(externalURLText) != nil || HAServerConfiguration.normalize(internalURLText) != nil)
    }

    // MARK: - Steps

    func connect() async {
        await run {
            let server = try self.makeServerConfiguration()
            let baseURL = try await self.reachableURL(for: server)
            let client = LoginFlowClient(baseURL: baseURL, transport: self.transport)
            self.loginClient = client
            let providers = try await client.providers()
            switch providers.count {
            case 0: throw OnboardingError.noProviders
            case 1: try await self.start(provider: providers[0])
            default: self.step = .provider(providers)
            }
        }
    }

    func choose(_ provider: HAAuthProvider) async {
        await run { try await self.start(provider: provider) }
    }

    /// Submits the current form. Returns credentials on success.
    func submit() async -> (HAServerConfiguration, HACredentials)? {
        guard case .form(let flowID, _, let fields, _) = step, let client = loginClient else { return nil }
        var values: [String: JSONValue] = [:]
        for field in fields {
            switch field.kind {
            case .boolean:
                values[field.name] = .bool(boolValues[field.name] ?? false)
            case .integer:
                if let number = Int(textValues[field.name] ?? "") { values[field.name] = .number(Double(number)) }
            case .string, .select, .unsupported:
                if let text = textValues[field.name] { values[field.name] = .string(text) }
            }
        }
        var result: (HAServerConfiguration, HACredentials)?
        await run {
            let next = try await client.submit(flowID: flowID, values: values)
            result = try await self.handle(next)
        }
        return result
    }

    func showLongLivedTokenEntry() {
        errorMessage = nil
        step = .longLivedToken
    }

    /// Validates a long-lived access token against `/api/` before accepting it.
    func submitLongLivedToken() async -> (HAServerConfiguration, HACredentials)? {
        var result: (HAServerConfiguration, HACredentials)?
        await run {
            let server = try self.makeServerConfiguration()
            let baseURL = try await self.reachableURL(for: server)
            let token = self.longLivedToken.trimmingCharacters(in: .whitespacesAndNewlines)
            let rest = HARESTClient(transport: self.transport, baseURL: { baseURL }, accessToken: { _ in token })
            do {
                _ = try await rest.apiStatus()
            } catch HAError.http(let status, _) where status == 401 {
                throw OnboardingError.invalidToken
            }
            result = (server, .longLivedToken(token))
        }
        return result
    }

    func back() {
        errorMessage = nil
        step = .server
        textValues = [:]
        boolValues = [:]
    }

    // MARK: - Helpers

    private func start(provider: HAAuthProvider) async throws {
        guard let client = loginClient else { return }
        let pkce = PKCE.generate()
        self.pkce = pkce
        _ = try await handle(try await client.start(provider: provider, pkce: pkce))
    }

    private func handle(_ next: LoginFlowStep) async throws -> (HAServerConfiguration, HACredentials)? {
        switch next {
        case .form(let flowID, let stepID, let fields, let errors):
            if case .form(_, let previousStep, _, _) = step, previousStep != stepID {
                textValues = [:]
                boolValues = [:]
            }
            for field in fields where textValues[field.name] == nil {
                if let value = field.defaultValue?.stringCoerced { textValues[field.name] = value }
                if case .select(let options) = field.kind, textValues[field.name] == nil { textValues[field.name] = options.first?.value }
            }
            // Never keep a rejected password or code around.
            if !errors.isEmpty {
                for field in fields where field.isSecret || field.isOneTimeCode { textValues[field.name] = "" }
            }
            step = .form(flowID: flowID, stepID: stepID, fields: fields, errors: errors)
            return nil
        case .aborted(let reason):
            step = .server
            throw OnboardingError.aborted(reason)
        case .success(let code):
            guard let client = loginClient, let pkce else { return nil }
            let tokens = try await TokenEndpoint(transport: transport).exchange(code: code, pkce: pkce, clientID: client.clientID, baseURL: client.baseURL)
            return (try makeServerConfiguration(), .oauth(tokens))
        }
    }

    private func makeServerConfiguration() throws -> HAServerConfiguration {
        let externalURL = HAServerConfiguration.normalize(externalURLText)
        let internalURL = HAServerConfiguration.normalize(internalURLText)
        guard externalURL != nil || internalURL != nil else { throw OnboardingError.invalidURL }
        let name = (externalURL ?? internalURL)?.host ?? "Home Assistant"
        // Another address typed after all: that is not the home from iCloud.
        let cloudID = cloudServer.flatMap { ($0.externalURL ?? $0.internalURL) == (externalURL ?? internalURL) ? $0.id : nil }
        var server = HAServerConfiguration(name: name, internalURL: internalURL, externalURL: externalURL)
        if let id = cloudID ?? existingServer?.id ?? knownID(server) { server.id = id }
        return server
    }

    private func reachableURL(for server: HAServerConfiguration) async throws -> URL {
        HAServerAccessRegistry.shared.setDraft(enteredAccess, for: server.candidateURLs)
        var error = OnboardingError.unreachable
        for url in server.candidateURLs {
            switch await ServerURLResolver.probe(url, transport: transport, timeout: 4) {
            case .homeAssistant: return url
            case .refused(let status): error = .refused(status)
            case .certificateRequired: error = .certificateRequired
            case .unreachable: break
            }
        }
        throw error
    }

    private func run(_ operation: @escaping () async throws -> Void) async {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            try await operation()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Human-readable text for HA login-flow error keys.
    static func describe(errorKey: String) -> String {
        switch errorKey {
        case "invalid_auth": String(localized: "Benutzername oder Passwort ist falsch.")
        case "invalid_code": String(localized: "Der Bestätigungscode ist ungültig.")
        case "invalid_login": String(localized: "Anmeldung ungültig.")
        default: String(localized: "Anmeldung fehlgeschlagen (\(errorKey)).")
        }
    }
}

enum OnboardingError: LocalizedError {
    case invalidURL
    case unreachable
    case refused(Int)
    case certificateRequired
    case noProviders
    case invalidToken
    case aborted(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: String(localized: "Bitte gib eine gültige Adresse ein, z. B. https://ha.example.com oder 192.168.1.10:8123.")
        case .unreachable: String(localized: "Home Assistant ist unter keiner der angegebenen Adressen erreichbar.")
        case .refused(let status): String(localized: "Unter der Adresse antwortet nicht Home Assistant (Status \(status)). Steht ein Zugriffsproxy davor, trage unter „Geschützter Zugang“ ein, was er verlangt.")
        case .certificateRequired: String(localized: "Der Server verlangt ein gültiges Client-Zertifikat. Wähle es unter „Geschützter Zugang“ aus.")
        case .noProviders: String(localized: "Der Server bietet keine Anmeldemethode an.")
        case .invalidToken: String(localized: "Der Token wurde von Home Assistant abgelehnt.")
        case .aborted(let reason):
            switch reason {
            case "login_expired": String(localized: "Die Anmeldung ist abgelaufen. Bitte erneut versuchen.")
            case "not_allowed": String(localized: "Anmeldung von diesem Netzwerk aus nicht erlaubt.")
            default: String(localized: "Anmeldung abgebrochen (\(reason)).")
            }
        }
    }
}
