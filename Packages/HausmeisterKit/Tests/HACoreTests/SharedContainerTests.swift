import Foundation
import Testing
@testable import HACore

@Suite("Widgets: deep links, catalogue, shared server store")
struct SharedContainerTests {
    @Test func deepLinksRoundTrip() throws {
        let links: [HADeepLink] = [.dashboard("dashboard-home", view: "kitchen"), .dashboard("lovelace", view: nil), .entity("light.living_room"), .open]
        for link in links {
            #expect(HADeepLink(url: link.url) == link)
            let home = UUID()
            #expect(HADeepLink(url: link.url(home: home)) == link)
            #expect(HADeepLink.home(of: link.url(home: home)) == home && HADeepLink.home(of: link.url) == nil)
        }
        #expect(HADeepLink.entity("light.living_room").url.absoluteString == "hausmeister://entity/light.living_room")
        #expect(HADeepLink.dashboard("map", view: nil).url.absoluteString == "hausmeister://dashboard/map")
    }

    @Test func rejectsForeignOrMalformedLinks() {
        #expect(HADeepLink(url: URL(string: "https://example.com/entity/light.a")!) == nil)
        #expect(HADeepLink(url: URL(string: "hausmeister://entity/not-an-entity")!) == nil)
        #expect(HADeepLink(url: URL(string: "hausmeister://dashboard")!) == nil)
        #expect(HADeepLink(url: URL(string: "hausmeister://settings")!) == nil)
    }

    @Test func validatesEntityIDs() {
        #expect(HAEntityID.isValid("sensor.outdoor_temperature_2"))
        #expect(!HAEntityID.isValid("sensor"))
        #expect(!HAEntityID.isValid("Sensor.x"))
        #expect(!HAEntityID.isValid("sensor.a.b"))
        #expect(!HAEntityID.isValid("sensor."))
        #expect(!HAEntityID.isValid("_sensor.a"))
    }

    private func state(_ id: String, _ value: String, _ attributes: [String: JSONValue] = [:]) -> HAEntityState {
        HAEntityState(json: ["entity_id": .string(id), "state": .string(value), "attributes": .object(attributes)])!
    }

    @Test func catalogueKeepsNamesAndStateTextsButNoValues() throws {
        let states = [
            state("light.desk", "on", ["friendly_name": "Desk lamp", "icon": "mdi:desk-lamp"]),
            state("sensor.temp", "21.456", ["friendly_name": "Temperature", "unit_of_measurement": "°C", "device_class": "temperature"]),
        ]
        let translations = HATranslations(language: "de", resources: [
            "component.light.entity_component._.state.on": "An",
            "component.light.title": "Licht",
        ])
        let catalog = HAWidgetCatalog.make(states: states, registry: .empty, translations: translations,
                                           dashboards: [.init(id: "lovelace", title: "Übersicht", icon: nil)])
        #expect(catalog.entity("light.desk")?.name == "Desk lamp")
        #expect(catalog.entity("light.desk")?.icon == "mdi:desk-lamp")
        #expect(catalog.entity("sensor.temp")?.deviceClass == "temperature")
        // Only state texts are kept, not every translation.
        #expect(catalog.translations == ["component.light.entity_component._.state.on": "An"])
        #expect(catalog.stateTranslations.displayState(states[0]) == "An")
        #expect(catalog.entities(domains: ["light"]).map(\.id) == ["light.desk"])
        // The catalogue never stores states.
        let encoded = String(decoding: try JSONEncoder().encode(catalog), as: UTF8.self)
        #expect(!encoded.contains("21.456"))
    }

    @Test func catalogueStoreWritesOnlyChanges() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = HAWidgetCatalogStore(serverID: UUID(), directory: directory)
        let catalog = HAWidgetCatalog(entities: [.init(id: "switch.a", name: "A", icon: nil, area: "Hall", deviceClass: nil, precision: nil)],
                                      dashboards: [], language: "en", translations: [:])
        #expect(store.load() == nil)
        #expect(store.save(catalog))
        #expect(!store.save(catalog))
        #expect(store.load() == catalog)
        store.delete()
        #expect(store.load() == nil)
    }

    @Test func serverStoreMovesLegacyEntryIntoSharedDefaults() throws {
        let sharedName = "test.shared.\(UUID().uuidString)", legacyName = "test.legacy.\(UUID().uuidString)"
        let shared = try #require(UserDefaults(suiteName: sharedName)), legacy = try #require(UserDefaults(suiteName: legacyName))
        defer { shared.removePersistentDomain(forName: sharedName); legacy.removePersistentDomain(forName: legacyName) }
        let server = HAServerConfiguration(name: "Home", internalURL: URL(string: "http://192.168.1.10:8123"), externalURL: nil)
        legacy.set(try JSONEncoder().encode(server), forKey: HAServerStore.key)

        let store = HAServerStore(defaults: { UserDefaults(suiteName: sharedName)! }, legacy: { UserDefaults(suiteName: legacyName)! })
        #expect(store.load() == server)
        #expect(legacy.data(forKey: HAServerStore.key) == nil)
        #expect(shared.data(forKey: HAServerStore.homesKey) != nil)
        store.clear()
        #expect(store.load() == nil)
    }

    @Test func restTemplateEventAndCamera() async throws {
        let transport = MockHTTPTransport { request in
            switch request.url?.path {
            case "/api/template": (200, "21.5")
            case "/api/camera_proxy/camera.door": (200, "jpeg")
            default: (200, ["message": "Event fired."])
            }
        }
        let client = HARESTClient(transport: transport, baseURL: { URL(string: "http://10.0.0.2:8123")! }, accessToken: { _ in "t" })
        #expect(try await client.renderTemplate("{{ 21.5 }}").contains("21.5"))
        try await client.fireEvent("hausmeister_test", data: ["source": "shortcut"])
        #expect(try await !client.cameraImage(entityID: "camera.door").isEmpty)
        let paths = transport.requests.map { $0.url?.path }
        #expect(paths == ["/api/template", "/api/events/hausmeister_test", "/api/camera_proxy/camera.door"])
        #expect(transport.requests[0].jsonBody == ["template": "{{ 21.5 }}"])
        #expect(transport.requests[1].jsonBody == ["source": "shortcut"])
        #expect(transport.requests[2].httpMethod == "GET")
    }
}
