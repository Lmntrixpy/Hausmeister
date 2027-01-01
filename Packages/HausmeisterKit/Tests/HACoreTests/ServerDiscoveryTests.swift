import Foundation
import Testing
@testable import HACore

@Suite("Server discovery")
struct ServerDiscoveryTests {
    @Test func readsTheAnnouncement() throws {
        let server = try #require(DiscoveredServer(serviceName: "Home", txt: [
            "location_name": "My Home", "uuid": "abc", "version": "2026.12.0",
            "internal_url": "http://192.168.1.10:8123", "external_url": "https://ha.example.com/",
            "base_url": "https://ha.example.com", "requires_api_password": "True",
        ]))
        #expect(server.id == "abc" && server.name == "My Home")
        #expect(server.internalURL == URL(string: "http://192.168.1.10:8123"))
        #expect(server.externalURL == URL(string: "https://ha.example.com"))
    }

    @Test func emptyValuesCountAsMissing() throws {
        let server = try #require(DiscoveredServer(serviceName: "Home", txt: [
            "location_name": "", "internal_url": "http://192.168.1.10:8123", "external_url": "",
        ]))
        #expect(server.id == "Home" && server.name == "Home" && server.externalURL == nil)
    }

    @Test func skipsServersWithoutAnAddress() {
        #expect(DiscoveredServer(serviceName: "Home", txt: ["uuid": "abc", "internal_url": "", "external_url": ""]) == nil)
    }

    @Test func listsEachInstallationOnceByName() {
        let servers = [("b", "cabin"), ("a", "Home"), ("c", "Attic"), ("a", "Home")].compactMap { id, name in
            DiscoveredServer(serviceName: name, txt: ["uuid": id, "internal_url": "http://192.168.1.10:8123"])
        }
        #expect(DiscoveredServer.list(servers).map(\.name) == ["Attic", "cabin", "Home"])
    }
}
