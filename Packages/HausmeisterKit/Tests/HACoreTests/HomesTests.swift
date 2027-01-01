import Foundation
import Testing
@testable import HACore

@Suite("Several homes")
struct HomesTests {
    private let suite = "homes-\(UUID().uuidString)"
    private var store: HAServerStore {
        HAServerStore(defaults: { [suite] in UserDefaults(suiteName: suite)! }, legacy: { nil })
    }
    private let first = HAServerConfiguration(name: "Home", internalURL: URL(string: "http://192.168.1.10:8123"), externalURL: URL(string: "https://ha.example.com"))
    private let second = HAServerConfiguration(name: "Cabin", internalURL: URL(string: "http://192.168.1.10:8123"), externalURL: URL(string: "https://cabin.example.com"))

    @Test func addingKeepsTheOpenHomeAndActivatingSwitches() {
        store.save(first)
        #expect(store.load() == first)
        store.save(second)
        #expect(store.homes() == [first, second] && store.load() == first)
        store.activate(second.id)
        #expect(store.load() == second)
        var renamed = first
        renamed.name = "Flat"
        store.save(renamed)
        #expect(store.homes() == [renamed, second] && store.load() == second)
    }

    @Test func configuredEntitiesKeepTheirHome() {
        store.save(first)
        store.save(second)
        store.activate(second.id)
        // Without a home: configured when there was only the first one.
        #expect(store.server(for: nil) == first)
        #expect(store.server(for: second.id) == second)
        store.remove(first.id)
        // Never another home with entities of the same name.
        #expect(store.server(for: first.id) == nil)
        store.setDemoActive(true)
        #expect(store.server(for: second.id) == .demo)
    }

    @Test func removingTheOpenHomeOpensTheNext() {
        store.save(first)
        store.save(second)
        store.activate(second.id)
        store.remove(second.id)
        #expect(store.load() == first)
        store.remove(first.id)
        #expect(store.load() == nil && store.homes().isEmpty)
    }

    @Test func signingInAgainFindsTheOldID() {
        store.save(first)
        func typed(_ external: String?, _ local: String? = nil) -> HAServerConfiguration {
            HAServerConfiguration(name: "x", internalURL: local.flatMap(URL.init(string:)), externalURL: external.flatMap(URL.init(string:)))
        }
        #expect(store.knownID(for: typed("https://HA.example.com")) == first.id)
        #expect(store.knownID(for: typed(nil, "http://192.168.1.10:8123")) == first.id)
        // Same local address in another home.
        #expect(store.knownID(for: second) == nil)
        store.remove(first.id)
        #expect(store.knownID(for: typed("https://ha.example.com")) == first.id)
        store.clear()
        #expect(store.knownID(for: typed("https://ha.example.com")) == nil)
    }

    @Test func signingOutOfAHomeThatIsNotOpenRevokesItsToken() async throws {
        let credentials = CredentialStore(store: InMemorySecureStore())
        for home in [first, second] {
            try credentials.save(.oauth(HAOAuthTokens(accessToken: "a", refreshToken: "refresh-\(home.name)", expiresAt: .distantFuture,
                                                      clientID: "https://ha.example.com/hausmeister-ios/")), serverID: home.id)
        }
        let transport = MockHTTPTransport { request in
            request.url?.host() == "cabin.example.com" ? (200, .null) : (502, .null)
        }
        await HAExtensionSession(server: second, credentialStore: credentials, transport: transport).auth.signOut(revoke: true)
        let revoked = transport.requests.filter { $0.url?.path() == "/auth/revoke" }
        #expect(revoked.map { $0.formFields["token"] } == ["refresh-Cabin"])
        #expect(try credentials.load(serverID: second.id) == nil)
        #expect(try credentials.load(serverID: first.id) != nil)
    }

    @Test func scopedIDsRoundTripAndReadPlainOnes() {
        let scoped = HAScopedID("light.desk", serverID: first.id)
        #expect(HAScopedID(scoped.text) == scoped)
        #expect(HAScopedID("light.desk") == HAScopedID("light.desk", serverID: nil))
        #expect(HAScopedID("odd@path").id == "odd@path")
    }

    @Test func catalogueOfEarlierVersionsIsAdopted() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func catalog(_ title: String) -> HAWidgetCatalog {
            .make(states: [], registry: .empty, translations: .empty, dashboards: [.init(id: "d", title: title, icon: nil)])
        }
        // The demo was running: the main file is the demo's, the own one was set aside.
        try JSONEncoder().encode(catalog("Demo")).write(to: directory.appending(path: "widget-catalog.json"))
        try JSONEncoder().encode(catalog("Own")).write(to: directory.appending(path: "widget-catalog-home.json"))
        HAWidgetCatalogStore(serverID: first.id, directory: directory).adoptLegacyFile()
        #expect(HAWidgetCatalogStore(serverID: first.id, directory: directory).load() == catalog("Own"))
        #expect(HAWidgetCatalogStore(serverID: second.id, directory: directory).load() == nil)
    }

    @Test func notificationsNameTheirHome() {
        #expect(HANotification(json: ["message": "x", "home": .string(first.id.uuidString)]).home == first.id)
        #expect(HANotification(json: ["message": "x"]).home == nil)
    }

    @Test func watchFavouritesMoveToTheirHome() throws {
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(["light.desk"], forKey: HAWatchFavorites.legacyKey)
        #expect(HAWatchFavorites.load(home: first.id, defaults: defaults) == ["light.desk"])
        HAWatchFavorites.save(["light.desk"], home: first.id, defaults: defaults)
        HAWatchFavorites.save([], home: second.id, defaults: defaults)
        #expect(HAWatchFavorites.load(home: first.id, defaults: defaults) == ["light.desk"])
        #expect(HAWatchFavorites.load(home: second.id, defaults: defaults).isEmpty)
    }
}
