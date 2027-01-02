import Foundation
import Testing
@testable import HACore

@Suite("Client certificates and headers")
struct ServerAccessTests {
    private let server = HAServerConfiguration(name: "Home", internalURL: URL(string: "http://192.168.1.10:8123"),
                                               externalURL: URL(string: "https://ha.example.com"))

    /// Made for this test only: a self-signed certificate "Example Phone", password "secret".
    static let pkcs12 = Data(base64Encoded: """
        MIIEFAIBAzCCA8IGCSqGSIb3DQEHAaCCA7MEggOvMIIDqzCCAloGCSqGSIb3DQEHBqCCAkswggJHAgEAMIICQAYJKoZIhvcNAQcBMF8GCSqGSI
        b3DQEFDTBSMDEGCSqGSIb3DQEFDDAkBBAuMMXBpLCZhp9L7w0NGB8sAgIIADAMBggqhkiG9w0CCQUAMB0GCWCGSAFlAwQBKgQQC5aKMtOVhq9B
        Kg66tSjDb4CCAdCHRpGBEajhk1GeZxo64aueSiqOsy4G5s2gGWFYHQaFNeocnNQuJPmxnMF6uLwwKc8YC1X2K7i9pCM9NyOtOC14i1HWgdr4G7
        KaF1nX2eAuen2qIbv6ALb6SDY2VT5AuWMKe/947fyAI0/i+zU92aftJIEAbV9xl2+1w3T7AOYOZlkYxxkd4Wq+EuIKUqNTnlTMOTfoo/OrVgiA
        XKh8+sanvBxY+RjnyYkFZOOB+vmQlaTqa5EdGEMOLIoCQR+r41G21LkMlTvM94fhu+uaIZ/Y87zcklKzVcAqV5+PskFBeV3ksODgXCuBnmceDb
        GjiX0aogtwyQ/8d1ktKl16R8pnXCO5IcHrdRDPSLQDUzujm+0aR/BtK0e0cEwxpMiWX+Upt/IBtRHr3dwOLtLJ8CE1PODdTlofBB/adWA+ai7/
        O2bhiJ2QftdTHnE5O3i/m4KKByeSHJ5LX1wVQ+tbqY1/PA+wWOKXEUEb9x/IDyflpkkUna0nIwpG0WUfzB8rdbi1sZcE55p4gOugfd0UOY82DU
        3F05bF2IC+3p3m4H9rdXmDfQSG+HXknNwcDUnyjeIXuLbNDJPP4QWbVNGsnTDnPxpFPXdXhxU2g6o7/R1WGjCCAUkGCSqGSIb3DQEHAaCCAToE
        ggE2MIIBMjCCAS4GCyqGSIb3DQEMCgECoIH3MIH0MF8GCSqGSIb3DQEFDTBSMDEGCSqGSIb3DQEFDDAkBBC6Sya9IylfYbNcJrzJW+eJAgIIAD
        AMBggqhkiG9w0CCQUAMB0GCWCGSAFlAwQBKgQQk/pUns8BfMJHOPj5pBfvbASBkB8mx1NHWmhMeBYes1A8WUymGYjc7WNoVCwIoR8cPGWOZC1/
        LVH/0y6GfEU4gtdo353W/VQqajmBuNIc+Fl1ppO7Z9MXcbGXTyv4NPTT8XaCkVX4fLRqdp4yeQcd6gGnPw8AysJ53XvPwBywm6Jc5SsV+0XmIF
        LGbUe3xUrcm6Fz4+oH6Ph2sD0lpvwvpLkZ2TElMCMGCSqGSIb3DQEJFTEWBBQvgJpAWihjGJ/IuQ09vs+Gh9SJBzBJMDEwDQYJYIZIAWUDBAIB
        BQAEIP/2zVgC8xe5QJF+7X67MMhADtUvB7NzTSSalHqRtTEtBBA3V+bWb9Jn9ZwWWDE1Bd5oAgIIAA==
        """, options: .ignoreUnknownCharacters)!

    private func registry(_ access: HAServerAccess) -> HAServerAccessRegistry {
        HAServerAccessRegistry { [server] in [(server, access)] }
    }

    private let proxy = HAServerAccess(headers: [.init(name: "CF-Access-Client-Id", value: "abc")])

    private func request(_ url: String) -> URLRequest { URLRequest(url: URL(string: url)!) }

    // MARK: Headers

    @Test func sendsHeadersOnlyToTheHomeAndOnlyOverHTTPS() {
        let registry = registry(proxy)
        func header(_ url: String) -> String? { registry.prepare(request(url)).value(forHTTPHeaderField: "CF-Access-Client-Id") }
        #expect(header("https://ha.example.com/api/") == "abc")
        #expect(header("https://HA.example.com:443/local/a.png") == "abc")
        #expect(header("wss://ha.example.com/api/websocket") == "abc")
        #expect(header("http://192.168.1.10:8123/api/") == nil)
        #expect(header("http://ha.example.com/api/") == nil)
        #expect(header("https://ha.example.com:8443/api/") == nil)
        #expect(header("https://ha.example.com.evil.example/api/") == nil)
        #expect(header("https://ha.example.com@evil.example/api/") == nil)
    }

    @Test func keepsWhatTheRequestSetsItself() {
        var request = request("https://ha.example.com/api/")
        request.setValue("own", forHTTPHeaderField: "cf-access-client-id")
        #expect(registry(proxy).prepare(request).value(forHTTPHeaderField: "CF-Access-Client-Id") == "own")
    }

    @Test(arguments: [("X-Key", "v", true), ("", "v", false), ("X-Key", "", false), ("X Key", "v", false), ("Authorization", "v", false),
                      ("host", "v", false), ("Sec-WebSocket-Key", "v", false), ("X-Key", "a\r\nHost: b", false), ("X-Key", "a\nb", false)])
    func refusesHeadersThatWouldBreakTheRequest(name: String, value: String, valid: Bool) {
        let header = HAServerAccess.Header(name: name, value: value)
        #expect(header.isValid == valid)
        #expect(registry(HAServerAccess(headers: [header])).headers(for: server.externalURL!).isEmpty == !valid)
    }

    @Test func aRedirectToAnotherServerLosesTheSecrets() {
        let registry = registry(proxy)
        var sent = registry.prepare(request("https://login.example.net/"))
        sent.setValue("abc", forHTTPHeaderField: "CF-Access-Client-Id")
        sent.setValue("Bearer token", forHTTPHeaderField: "Authorization")
        let elsewhere = registry.redirect(sent, from: server.externalURL)
        #expect(elsewhere.value(forHTTPHeaderField: "CF-Access-Client-Id") == nil)
        #expect(elsewhere.value(forHTTPHeaderField: "Authorization") == nil)

        sent.url = URL(string: "https://ha.example.com/other")
        let same = registry.redirect(sent, from: server.externalURL)
        #expect(same.value(forHTTPHeaderField: "CF-Access-Client-Id") == "abc")
        #expect(same.value(forHTTPHeaderField: "Authorization") == "Bearer token")
    }

    // MARK: Registry

    @Test func aHomeBeingSetUpComesFirst() {
        let registry = registry(proxy)
        let url = server.externalURL!
        registry.setDraft(HAServerAccess(headers: [.init(name: "X-Key", value: "new")]), for: [url])
        #expect(registry.headers(for: url) == ["X-Key": "new"])
        // Removing everything while signing in again counts too.
        registry.setDraft(HAServerAccess(), for: [url])
        #expect(registry.headers(for: url).isEmpty)
        #expect(!registry.isProtected(url))
        registry.setDraft(nil, for: [])
        #expect(registry.headers(for: url) == ["CF-Access-Client-Id": "abc"])
        #expect(registry.isProtected(url))
        #expect(!registry.isProtected(server.internalURL!))
    }

    @Test func aLockedKeychainIsAskedAgain() {
        let store = LockedHomes()
        let registry = HAServerAccessRegistry { [server, proxy] in
            guard store.isUnlocked else { throw KeychainError(status: errSecInteractionNotAllowed) }
            return [(server, proxy)]
        }
        #expect(registry.headers(for: server.externalURL!).isEmpty)
        store.isUnlocked = true
        #expect(!registry.headers(for: server.externalURL!).isEmpty)
        // Locked again: what is known stays.
        store.isUnlocked = false
        registry.reload()
        #expect(!registry.headers(for: server.externalURL!).isEmpty)
    }

    @Test func onlyAChangeStartsANewSession() {
        let registry = registry(proxy)
        registry.reload()
        let session = registry.session
        registry.reload()
        #expect(registry.session === session)
        registry.setDraft(proxy, for: [URL(string: "https://other.example.com")!])
        #expect(registry.session !== session)
    }

    // MARK: Certificates

    @Test func readsACertificateFile() throws {
        let certificate = try HAClientCertificate(data: Self.pkcs12, passphrase: "secret")
        #expect(certificate.name == "Example Phone")
        #expect(try #require(certificate.expiresAt) > Date(timeIntervalSince1970: 4_000_000_000))
        #expect(throws: HAClientCertificate.ImportError.wrongPassphrase) { try HAClientCertificate(data: Self.pkcs12, passphrase: "other") }
        #expect(throws: HAClientCertificate.ImportError.unreadable) { try HAClientCertificate(data: Data("no".utf8), passphrase: "") }
    }

    @Test func offersTheCertificateOnlyToTheHome() throws {
        let registry = registry(HAServerAccess(certificate: try HAClientCertificate(data: Self.pkcs12, passphrase: "secret")))
        #expect(registry.credential(host: "ha.example.com", port: 443)?.identity != nil)
        #expect(registry.credential(host: "ha.example.com", port: 8443) == nil)
        #expect(registry.credential(host: "other.example.com", port: 443) == nil)
        #expect(registry.credential(host: "192.168.1.10", port: 8123) == nil)
    }

    // MARK: Storage

    @Test func storesPerHomeAndDeletesEmptyAccess() throws {
        let store = HAServerAccessStore(store: InMemorySecureStore())
        let access = HAServerAccess(headers: proxy.headers, certificate: try HAClientCertificate(data: Self.pkcs12, passphrase: "secret"))
        try store.save(access, serverID: server.id)
        #expect(try store.load(serverID: server.id) == access)
        #expect(try store.load(serverID: UUID()) == nil)
        try store.save(HAServerAccess(), serverID: server.id)
        #expect(try store.load(serverID: server.id) == nil)
    }

    @Test func theWatchGetsItAndUnderstandsOlderPhones() throws {
        let home = HAWatchContext.Home(server: server, credentials: .longLivedToken("t"), favorites: [], access: proxy)
        let context = HAWatchContext(homes: [home], activeID: server.id)
        #expect(HAWatchContext(dictionary: try context.dictionary())?.homes.first?.access == proxy)

        var json = try JSONValue.parse(JSONEncoder().encode(home)).objectValue ?? [:]
        json["access"] = nil
        #expect(try JSONDecoder().decode(HAWatchContext.Home.self, from: JSONEncoder().encode(JSONValue.object(json))).access == nil)
    }

    // MARK: Answers of a proxy

    @Test func tellsAProxyFromHomeAssistant() async {
        func probe(_ status: Int) async -> ServerURLResolver.Answer {
            await ServerURLResolver.probe(server.externalURL!, transport: MockHTTPTransport { _ in (status, .null) }, timeout: 1)
        }
        #expect(await probe(200) == .homeAssistant)
        #expect(await probe(401) == .homeAssistant)
        #expect(await probe(403) == .refused(status: 403))
        let noCertificate = MockHTTPTransport { _ in throw URLError(.clientCertificateRequired) }
        #expect(await ServerURLResolver.probe(server.externalURL!, transport: noCertificate, timeout: 1) == .certificateRequired)
    }

    /// nginx answers 400 without a client certificate; that is not Home Assistant's `invalid_grant`.
    @Test func aProxyRefusingTheTokenRequestKeepsTheSignIn() async {
        let tokens = HAOAuthTokens(accessToken: "a", refreshToken: "r", expiresAt: .distantPast, clientID: "c")
        let transport = MockHTTPTransport { _ in (400, "No required SSL certificate was sent") }
        await #expect(throws: HAError.http(status: 400, body: "\"No required SSL certificate was sent\"")) {
            try await TokenEndpoint(transport: transport).refresh(tokens, baseURL: server.externalURL!)
        }
    }
}

private final class LockedHomes: @unchecked Sendable {
    var isUnlocked = false
}
