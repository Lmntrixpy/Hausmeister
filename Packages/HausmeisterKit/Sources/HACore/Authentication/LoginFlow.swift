import Foundation

/// An authentication provider offered by `/auth/providers`
/// (e.g. `homeassistant`, `trusted_networks`, `command_line`).
public struct HAAuthProvider: Sendable, Hashable, Identifiable {
    public let name: String
    public let type: String
    public let providerID: String?
    public var id: String { "\(type):\(providerID ?? "")" }

    public init(name: String, type: String, providerID: String?) {
        self.name = name
        self.type = type
        self.providerID = providerID
    }
}

/// One field of a login-flow form (`data_schema` entry, voluptuous-serialised).
public struct LoginFlowField: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable {
        case string
        case integer
        case boolean
        /// Options as (value, label) pairs.
        case select([LoginFlowOption])
        case unsupported(String)
    }

    public let name: String
    public let kind: Kind
    public let isRequired: Bool
    public let defaultValue: JSONValue?
    public var id: String { name }

    /// Password and OTP fields should be rendered as secure/one-time-code inputs.
    public var isSecret: Bool { name == "password" }
    public var isOneTimeCode: Bool { name == "code" }
}

public struct LoginFlowOption: Sendable, Hashable {
    public let value: String
    public let label: String
}

/// The state a login flow is in after a request.
public enum LoginFlowStep: Sendable, Equatable {
    /// Show a form. `errors` maps field names (or `base`) to HA error keys such as `invalid_auth`.
    case form(flowID: String, stepID: String, fields: [LoginFlowField], errors: [String: String])
    /// Authentication succeeded; `code` is an authorization code for `/auth/token`.
    case success(code: String)
    case aborted(reason: String)
}

/// Client for HA's native login flow (`/auth/providers`, `/auth/login_flow`).
///
/// This is the same flow the HA web frontend's `/auth/authorize` page runs. Running it
/// natively allows a fully native sign-in screen while still obtaining standard OAuth2
/// authorization codes (with PKCE) and refresh tokens.
public struct LoginFlowClient: Sendable {
    public let baseURL: URL
    private let transport: any HTTPTransport

    /// The OAuth `client_id`. HA accepts a client id on the server's own origin together with a
    /// redirect URI on the same origin without fetching any external page (IndieAuth same-host rule);
    /// the frontend itself uses this. A dedicated path keeps this app's tokens distinguishable in the
    /// user's HA profile ("Refresh tokens" list).
    public var clientID: String { "\(baseURL.originString)/hausmeister-ios/" }
    public var redirectURI: String { "\(baseURL.originString)/hausmeister-ios/auth-callback" }

    public init(baseURL: URL, transport: any HTTPTransport = URLSessionHTTPTransport()) {
        self.baseURL = baseURL
        self.transport = transport
    }

    public func providers() async throws -> [HAAuthProvider] {
        let request = URLRequest(url: baseURL.appending(path: "auth/providers"), timeoutInterval: 10)
        let json = try await perform(request)
        // Since HA 2024.x the response is `{providers: [...], preselect_remember_me}`; older versions return the array.
        let list = json["providers"]?.arrayValue ?? json.arrayValue ?? []
        return list.compactMap { item in
            guard let type = item["type"]?.stringValue else { return nil }
            return HAAuthProvider(name: item["name"]?.stringValue ?? type, type: type, providerID: item["id"]?.stringValue)
        }
    }

    public func start(provider: HAAuthProvider, pkce: PKCE) async throws -> LoginFlowStep {
        let body: JSONValue = [
            "client_id": .string(clientID),
            "handler": [.string(provider.type), provider.providerID.map(JSONValue.string) ?? .null],
            "redirect_uri": .string(redirectURI),
            "code_challenge": .string(pkce.challenge),
            "code_challenge_method": .string(pkce.method),
        ]
        let request = try URLRequest.json(baseURL.appending(path: "auth/login_flow"), body: body)
        return try Self.parseStep(try await perform(request))
    }

    public func submit(flowID: String, values: [String: JSONValue]) async throws -> LoginFlowStep {
        var payload = values
        payload["client_id"] = .string(clientID)
        let url = baseURL.appending(path: "auth/login_flow").appending(path: flowID)
        let request = try URLRequest.json(url, body: .object(payload))
        return try Self.parseStep(try await perform(request))
    }

    private func perform(_ request: URLRequest) async throws -> JSONValue {
        let (data, response) = try await transport.send(request)
        let json = (try? JSONValue.parse(data)) ?? .null
        guard (200..<300).contains(response.statusCode) else {
            let message = json["message"]?.stringValue ?? String(decoding: data, as: UTF8.self)
            throw HAError.http(status: response.statusCode, body: message)
        }
        return json
    }

    static func parseStep(_ json: JSONValue) throws -> LoginFlowStep {
        switch json["type"]?.stringValue {
        case "form":
            guard let flowID = json["flow_id"]?.stringValue else { throw HAError.invalidResponse(String(localized: "flow_id fehlt")) }
            let fields = (json["data_schema"]?.arrayValue ?? []).compactMap(parseField)
            var errors: [String: String] = [:]
            for (key, value) in json["errors"]?.objectValue ?? [:] {
                errors[key] = value.stringCoerced ?? "unknown"
            }
            return .form(flowID: flowID, stepID: json["step_id"]?.stringValue ?? "init", fields: fields, errors: errors)
        case "create_entry":
            guard let code = json["result"]?.stringValue else { throw HAError.invalidResponse(String(localized: "Autorisierungscode fehlt")) }
            return .success(code: code)
        case "abort":
            return .aborted(reason: json["reason"]?.stringValue ?? "unknown")
        default:
            throw HAError.invalidResponse(String(localized: "Unbekannter Login-Flow-Typ"))
        }
    }

    static func parseField(_ json: JSONValue) -> LoginFlowField? {
        guard let name = json["name"]?.stringValue else { return nil }
        let kind: LoginFlowField.Kind
        switch json["type"]?.stringValue {
        case "string": kind = .string
        case "integer", "float": kind = .integer
        case "boolean": kind = .boolean
        case "select":
            // `options` is serialised either as [[value, label], ...] or as {value: label}.
            var options: [LoginFlowOption] = []
            if let pairs = json["options"]?.arrayValue {
                for pair in pairs {
                    if let value = pair[0]?.stringCoerced {
                        options.append(LoginFlowOption(value: value, label: pair[1]?.stringCoerced ?? value))
                    }
                }
            } else if let dict = json["options"]?.objectValue {
                options = dict.map { LoginFlowOption(value: $0.key, label: $0.value.stringCoerced ?? $0.key) }
                    .sorted { $0.label < $1.label }
            }
            kind = .select(options)
        case let other: kind = .unsupported(other ?? "unknown")
        }
        return LoginFlowField(
            name: name,
            kind: kind,
            isRequired: json["required"]?.boolValue ?? false,
            defaultValue: json["default"]
        )
    }
}
