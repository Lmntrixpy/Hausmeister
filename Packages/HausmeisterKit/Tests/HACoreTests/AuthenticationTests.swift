import Foundation
import Testing
@testable import HACore

@Suite("Login flow")
struct LoginFlowTests {
    let base = URL(string: "https://ha.example.com")!

    @Test func usesSameOriginClientID() {
        let client = LoginFlowClient(baseURL: base)
        #expect(client.clientID == "https://ha.example.com/hausmeister-ios/")
        #expect(client.redirectURI.hasPrefix("https://ha.example.com/"))
    }

    @Test func parsesProvidersInCurrentAndLegacyFormat() async throws {
        let current = MockHTTPTransport { _ in (200, ["providers": [["name": "Home Assistant Local", "id": nil, "type": "homeassistant"]], "preselect_remember_me": true]) }
        let providers = try await LoginFlowClient(baseURL: base, transport: current).providers()
        #expect(providers == [HAAuthProvider(name: "Home Assistant Local", type: "homeassistant", providerID: nil)])

        let legacy = MockHTTPTransport { _ in (200, [["name": "Trusted", "id": "x", "type": "trusted_networks"]]) }
        #expect(try await LoginFlowClient(baseURL: base, transport: legacy).providers().first?.providerID == "x")
    }

    @Test func runsFlowWithPKCEAndClientID() async throws {
        let transport = MockHTTPTransport { request in
            if request.url?.path == "/auth/login_flow" {
                return (200, ["type": "form", "flow_id": "f1", "step_id": "init", "errors": [:], "data_schema": [
                    ["type": "string", "name": "username", "required": true],
                    ["type": "string", "name": "password", "required": true],
                ]])
            }
            return (200, ["type": "create_entry", "flow_id": "f1", "result": "auth-code"])
        }
        let client = LoginFlowClient(baseURL: base, transport: transport)
        let pkce = PKCE.generate()
        let step = try await client.start(provider: HAAuthProvider(name: "Local", type: "homeassistant", providerID: nil), pkce: pkce)
        guard case .form(let flowID, _, let fields, _) = step else { Issue.record("expected form"); return }
        #expect(fields.map(\.name) == ["username", "password"])
        #expect(fields[1].isSecret)

        let startBody = try #require(transport.requests.first?.jsonBody)
        #expect(startBody["client_id"]?.stringValue == client.clientID)
        #expect(startBody["code_challenge"]?.stringValue == pkce.challenge)
        #expect(startBody["handler"] == ["homeassistant", nil])

        let result = try await client.submit(flowID: flowID, values: ["username": "a", "password": "b"])
        #expect(result == .success(code: "auth-code"))
        #expect(transport.requests[1].url?.path == "/auth/login_flow/f1")
        #expect(transport.requests[1].jsonBody?["client_id"]?.stringValue == client.clientID)
    }

    @Test func parsesErrorsSelectFieldsAndAbort() throws {
        let form = try LoginFlowClient.parseStep(["type": "form", "flow_id": "f", "step_id": "mfa", "errors": ["base": "invalid_code"], "data_schema": [
            ["type": "select", "name": "user", "options": [["u1", "Alice"], ["u2", "Bob"]]],
            ["type": "string", "name": "code"],
        ]])
        guard case .form(_, let step, let fields, let errors) = form else { Issue.record("expected form"); return }
        #expect(step == "mfa")
        #expect(errors == ["base": "invalid_code"])
        #expect(fields[0].kind == .select([LoginFlowOption(value: "u1", label: "Alice"), LoginFlowOption(value: "u2", label: "Bob")]))
        #expect(fields[1].isOneTimeCode)
        #expect(try LoginFlowClient.parseStep(["type": "abort", "reason": "login_expired"]) == .aborted(reason: "login_expired"))
    }
}

@Suite("Authentication manager")
struct AuthenticationManagerTests {
    let serverID = UUID()
    let base = URL(string: "https://ha.example.com")!

    func manager(transport: MockHTTPTransport, credentials: HACredentials?) throws -> (AuthenticationManager, CredentialStore) {
        let store = CredentialStore(store: InMemorySecureStore())
        if let credentials { try store.save(credentials, serverID: serverID) }
        let base = base
        let manager = AuthenticationManager(serverID: serverID, credentialStore: store, tokenEndpoint: TokenEndpoint(transport: transport), baseURL: { base })
        return (manager, store)
    }

    func tokens(expiresIn: TimeInterval) -> HAOAuthTokens {
        HAOAuthTokens(accessToken: "old", refreshToken: "refresh", expiresAt: Date().addingTimeInterval(expiresIn), clientID: "https://ha.example.com/hausmeister-ios/")
    }

    @Test func returnsValidTokenWithoutNetwork() async throws {
        let transport = MockHTTPTransport { _ in Issue.record("unexpected request"); return (500, .null) }
        let (manager, _) = try manager(transport: transport, credentials: .oauth(tokens(expiresIn: 1000)))
        #expect(try await manager.accessToken() == "old")
    }

    @Test func refreshesExpiringTokenOnceForConcurrentCallers() async throws {
        let transport = MockHTTPTransport { request in
            try await Task.sleep(for: .milliseconds(50))
            #expect(request.formFields["grant_type"] == "refresh_token")
            #expect(request.formFields["client_id"] == "https://ha.example.com/hausmeister-ios/")
            return (200, ["access_token": "new", "expires_in": 1800, "token_type": "Bearer"])
        }
        let (manager, store) = try manager(transport: transport, credentials: .oauth(tokens(expiresIn: 10)))
        async let a = manager.accessToken()
        async let b = manager.accessToken()
        async let c = manager.accessToken()
        let results = try await [a, b, c]
        #expect(results == ["new", "new", "new"])
        #expect(transport.requests.count == 1)
        guard case .oauth(let saved)? = try store.load(serverID: serverID) else { Issue.record("not saved"); return }
        #expect(saved.accessToken == "new")
        #expect(saved.refreshToken == "refresh")
    }

    @Test func rejectedRefreshTokenRequiresReauthentication() async throws {
        let transport = MockHTTPTransport { _ in (400, ["error": "invalid_grant"]) }
        let (manager, store) = try manager(transport: transport, credentials: .oauth(tokens(expiresIn: -5)))
        let events = await manager.events()
        await #expect(throws: HAError.reauthenticationRequired) { try await manager.accessToken() }
        #expect(try store.load(serverID: serverID) == nil)
        var iterator = events.makeAsyncIterator()
        #expect(await iterator.next() == .reauthenticationRequired)
    }

    @Test func networkErrorDuringRefreshKeepsCredentials() async throws {
        let transport = MockHTTPTransport { _ in throw URLError(.notConnectedToInternet) }
        let (manager, store) = try manager(transport: transport, credentials: .oauth(tokens(expiresIn: -5)))
        await #expect(throws: URLError.self) { try await manager.accessToken() }
        #expect(try store.load(serverID: serverID) != nil)
    }

    @Test func longLivedTokenIsReturnedAsIs() async throws {
        let transport = MockHTTPTransport { _ in (500, .null) }
        let (manager, _) = try manager(transport: transport, credentials: .longLivedToken("llat"))
        #expect(try await manager.accessToken(forceRefresh: true) == "llat")
    }

    @Test func exchangesAuthorizationCodeWithVerifier() async throws {
        let pkce = PKCE.generate()
        let transport = MockHTTPTransport { request in
            #expect(request.formFields["grant_type"] == "authorization_code")
            #expect(request.formFields["code"] == "abc")
            #expect(request.formFields["code_verifier"] == pkce.verifier)
            return (200, ["access_token": "a", "refresh_token": "r", "expires_in": 1800, "token_type": "Bearer"])
        }
        let tokens = try await TokenEndpoint(transport: transport).exchange(code: "abc", pkce: pkce, clientID: "cid", baseURL: base)
        #expect(tokens.accessToken == "a")
        #expect(tokens.refreshToken == "r")
        #expect(tokens.clientID == "cid")
        #expect(!tokens.isExpiring())
    }
}
