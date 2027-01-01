import Foundation
import Testing
@testable import HACore

@Suite("NFC tags")
struct TagTests {
    @Test func linkRoundTrip() throws {
        for id in ["5f0ba733-172f-430d-a7f8-e4ad940c88d7", "kitchen counter", "a/b", "Küche"] {
            let url = try #require(HATag.url(for: id))
            #expect(HATag.identifier(from: url) == id)
        }
        #expect(HATag.url(for: "abc")?.absoluteString == "https://www.home-assistant.io/tag/abc")
        #expect(HATag.url(for: "  ") == nil)
    }

    @Test func otherLinksAreNoTags() throws {
        for text in ["https://www.home-assistant.io/tag/", "https://www.home-assistant.io/blog/tag", "https://example.com/tag/abc",
                     "hausmeister://tag/abc", "https://www.home-assistant.io.example.com/tag/abc"] {
            #expect(HATag.identifier(from: try #require(URL(string: text))) == nil, "\(text)")
        }
    }

    @Test func parsesListEntries() {
        #expect(HATag(json: ["id": "a", "name": "Door", "last_scanned": "2026-12-01T10:00:00.123456+00:00"])?.lastScanned != nil)
        #expect(HATag(json: ["tag_id": "b"])?.title == "b")
        #expect(HATag(json: ["name": "x"]) == nil)
    }

    @Test func demoScan() async throws {
        let server = DemoServer(storage: nil, language: .en)
        _ = try await server.command("tag/create", ["tag_id": "new", "name": "New"])
        await #expect(throws: DemoServer.DemoError.self) { try await server.command("tag/create", ["tag_id": "new", "name": "Again"]) }
        _ = try await server.command("tag/update", ["tag_id": "new", "name": "Renamed"])
        let tags = try await server.command("tag/list", [:]).arrayValue?.compactMap(HATag.init(json:)) ?? []
        #expect(tags.count == 3)
        #expect(tags.first { $0.id == "new" }?.name == "Renamed")
        _ = try await server.command("tag/delete", ["tag_id": "new"])
        #expect(try await server.command("tag/list", [:]).arrayValue?.count == 2)
    }
}

@Suite("Zones and beacons")
struct ZoneTests {
    private func zone(_ id: String = "zone.home", _ extra: [String: JSONValue] = [:]) -> HAZone? {
        let attributes: [String: JSONValue] = ["latitude": 52.5, "longitude": 13.4, "radius": 50, "friendly_name": "Work"]
        return HAZone(state: HAEntityState(entityID: id, state: "0", attributes: attributes.merging(extra) { _, new in new }))
    }

    private let uuid = "00000000-0000-4000-8000-000000000001"

    @Test func readsBeacon() {
        let text = uuid
        #expect(zone()?.beacon == nil)
        #expect(zone("zone.home", ["beacon": ["uuid": .string(text), "major": 1, "minor": "20"]])?.beacon
            == HAZoneBeacon(uuid: UUID(uuidString: text)!, major: 1, minor: 20))
        // A minor without a major can't be watched; numbers out of range are ignored.
        #expect(zone("zone.home", ["beacon": ["uuid": .string(text), "minor": 20]])?.beacon?.minor == nil)
        #expect(zone("zone.home", ["beacon": ["uuid": .string(text), "major": 70000]])?.beacon?.major == nil)
        #expect(zone("zone.home", ["beacon": ["uuid": "nonsense"]])?.beacon == nil)
        #expect(zone("zone.home", ["track_ios": false]) == nil)
    }

    @Test func beaconReportsTheZone() {
        #expect(zone()?.location(battery: 80).data == ["gps": [52.5, 13.4], "gps_accuracy": 50, "battery": 80, "location_name": "home"])
        #expect(zone("zone.work")?.location(battery: nil).data["location_name"] == "Work")
    }

    @Test func farAwayFixesWinOverTheBeacon() {
        #expect(zone()?.isPlausible(distance: 250, accuracy: 20) == true)
        #expect(zone()?.isPlausible(distance: 2000, accuracy: 65) == false)
    }

    @Test func regionNames() {
        let home = UUID()
        for isBeacon in [true, false] {
            let id = HAZoneRegionID(zone: HAScopedID("zone.home", serverID: home), isBeacon: isBeacon)
            #expect(HAZoneRegionID(id.text) == id)
        }
        // Regions watched by earlier versions.
        #expect(HAZoneRegionID("zone.home@\(home.uuidString)").isBeacon == false)
    }
}

@Suite("Focus")
struct FocusTests {
    private let home = UUID(), office = UUID()

    @Test func emptyFilterMeansNoFocus() {
        #expect(HAFocus(name: " ", dashboard: nil) == nil)
        #expect(HAFocus(name: " Work ", dashboard: nil)?.name == "Work")
        #expect(HAFocus(name: nil, dashboard: "lovelace")?.name == nil)
    }

    @Test func dashboardBelongsToItsHome() {
        let focus = HAFocus(name: nil, dashboard: HAScopedID("office", serverID: office).text)
        #expect(focus?.dashboard(in: office) == "office")
        #expect(focus?.dashboard(in: home) == nil)
    }

    @Test func sensorsAppearWithTheFirstFocus() {
        var state = HAFocusState()
        #expect(state.apply(nil, openHome: home) == nil)
        #expect(state.sensors.isEmpty)
        _ = state.apply(HAFocus(name: "Work", dashboard: nil), openHome: home)
        #expect(state.sensors.map(\.uniqueID) == ["focus", "focus_name"])
        #expect(state.sensors.map(\.state) == [true, "Work"])
        _ = state.apply(nil, openHome: home)
        #expect(state.sensors.map(\.state) == [false, ""])
    }

    @Test func returnsToThePreviousHome() {
        var state = HAFocusState()
        let focus = HAFocus(name: "Work", dashboard: HAScopedID("lovelace", serverID: office).text)
        #expect(state.apply(focus, openHome: home) == office)
        #expect(state.apply(focus, openHome: office) == nil)
        #expect(state.apply(nil, openHome: office) == home)
        #expect(state.apply(nil, openHome: home) == nil)
        // Chosen by hand in between: stays.
        #expect(state.apply(focus, openHome: home) == office)
        state.homeChosen()
        #expect(state.apply(nil, openHome: office) == nil)
    }
}
