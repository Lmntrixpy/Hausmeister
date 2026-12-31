import Foundation
import Testing
@testable import HACore

@Suite("Entity list query")
struct EntityListQueryTests {
    let registry = HARegistry(
        entitiesForDisplay: ["entities": [
            ["ei": "light.desk", "ai": "office", "pl": "hue"],
            ["ei": "light.lamp", "di": "dev", "pl": "hue"],
            ["ei": "sensor.signal", "ai": "office", "pl": "mqtt", "ec": 1],
        ]],
        devices: [["id": "dev", "name": "Lamp", "area_id": "kitchen"]],
        areas: [["area_id": "office", "name": "Office"], ["area_id": "kitchen", "name": "Kitchen"]]
    )
    let states = [
        state("light.desk", "on", "Desk", 30),
        state("light.lamp", "off", "Ceiling", 10),
        state("sensor.signal", "5", "Signal", 20),
        state("switch.plug", "unavailable", "Äpfel", nil),
    ]

    static func state(_ id: String, _ value: String, _ name: String, _ changed: Double?) -> HAEntityState {
        HAEntityState(entityID: id, state: value, attributes: ["friendly_name": .string(name)],
                      lastChanged: changed.map { Date(timeIntervalSince1970: $0) })
    }

    func ids(_ query: EntityListQuery) -> [String] {
        query.sections(of: states, registry: registry).flatMap(\.entityIDs)
    }

    func filtered(_ change: (inout EntityListFilter) -> Void) -> [String] {
        var filter = EntityListFilter()
        change(&filter)
        #expect(filter.isActive)
        return ids(EntityListQuery(filter: filter, sort: .entityID))
    }

    @Test func sortsFlat() {
        #expect(ids(EntityListQuery()) == ["switch.plug", "light.lamp", "light.desk", "sensor.signal"])
        #expect(ids(EntityListQuery(descending: true)) == ["sensor.signal", "light.desk", "light.lamp", "switch.plug"])
        #expect(ids(EntityListQuery(sort: .entityID)) == ["light.desk", "light.lamp", "sensor.signal", "switch.plug"])
    }

    @Test func undatedEntitiesGoLast() {
        #expect(ids(EntityListQuery(sort: .lastChanged, descending: true)) == ["light.desk", "sensor.signal", "light.lamp", "switch.plug"])
        #expect(ids(EntityListQuery(sort: .lastChanged)) == ["light.lamp", "sensor.signal", "light.desk", "switch.plug"])
    }

    @Test func groupsByAreaWithNoAreaLast() {
        for descending in [false, true] {
            let sections = EntityListQuery(sort: .area, descending: descending).sections(of: states, registry: registry)
            #expect(sections.map(\.id) == (descending ? ["office", "kitchen", ""] : ["kitchen", "office", ""]))
            #expect(sections.first { $0.id == "office" }?.entityIDs == ["light.desk", "sensor.signal"])
        }
    }

    @Test func groupsByLocalizedDomain() {
        let titles = ["light": "Licht", "sensor": "Sensor", "switch": "Aktor"]
        let sections = EntityListQuery(sort: .domain).sections(of: states, registry: registry) { titles[$0] ?? $0 }
        #expect(sections.map(\.id) == ["switch", "light", "sensor"])
    }

    @Test func filters() {
        #expect(filtered { $0.domains = ["light"] } == ["light.desk", "light.lamp"])
        #expect(filtered { $0.areas = ["kitchen"] } == ["light.lamp"])
        #expect(filtered { $0.areas = [EntityListFilter.noArea, "kitchen"] } == ["light.lamp", "switch.plug"])
        #expect(filtered { $0.devices = ["dev"] } == ["light.lamp"])
        #expect(filtered { $0.devices = [EntityListFilter.noDevice] } == ["light.desk", "sensor.signal", "switch.plug"])
        #expect(filtered { $0.platforms = ["mqtt"] } == ["sensor.signal"])
        #expect(filtered { $0.hidesAuxiliary = true } == ["light.desk", "light.lamp", "switch.plug"])
        #expect(filtered { $0.domains = ["light"]; $0.areas = ["office"] } == ["light.desk"])
    }

    @Test func filtersByStatus() {
        // The sensor has no "off": neither active nor inactive.
        #expect(filtered { $0.status = .active } == ["light.desk"])
        #expect(filtered { $0.status = .inactive } == ["light.lamp"])
        #expect(filtered { $0.status = .unavailable } == ["switch.plug"])
    }

    @Test func searchesNameAndID() {
        #expect(ids(EntityListQuery(text: " apfel ")) == ["switch.plug"])
        #expect(ids(EntityListQuery(text: "LIGHT.")) == ["light.lamp", "light.desk"])
        #expect(EntityListQuery(text: "nothing").sections(of: states, registry: registry).isEmpty)
    }
}
