import Foundation
import Testing
@testable import HACore

@Suite("Home summary")
struct HomeSummaryTests {
    private func sources(_ states: [HAEntityState], registry: HARegistry = .empty) -> HomeSummary.Sources {
        let byID = Dictionary(uniqueKeysWithValues: states.map { ($0.entityID, $0) })
        return HomeSummary.Sources(entityIDs: byID.keys.sorted(), state: { byID[$0] }, registry: registry)
    }

    private func state(_ id: String, _ value: String, _ attributes: [String: JSONValue] = [:]) -> HAEntityState {
        HAEntityState(entityID: id, state: value, attributes: attributes)
    }

    @Test func countsLightsWithoutDoubleCountingGroups() {
        let lights = sources([
            state("light.kitchen", "on"), state("light.desk", "on"), state("light.hall", "off"),
            state("light.group", "on", ["entity_id": ["light.kitchen", "light.desk"]]),
        ])
        #expect(HomeSummary.light.text(lights) == "2 ein")
        #expect(HomeSummary.light.text(sources([state("light.hall", "off")])) == "Alle aus")
    }

    @Test func skipsConfigAndHiddenEntities() {
        let registry = HARegistry(entitiesForDisplay: [
            "entity_categories": ["0": "config", "1": "diagnostic"],
            "entities": [["ei": "light.indicator", "ec": 0], ["ei": "light.hidden", "hb": true]],
        ], devices: [], areas: [])
        let s = sources([state("light.indicator", "on"), state("light.hidden", "on")], registry: registry)
        #expect(HomeSummary.light.text(s) == "Alle aus")
    }

    @Test func showsTheTemperatureRangeOfAreaSensors() {
        let registry = HARegistry(entitiesForDisplay: ["entities": []], devices: [], areas: [
            ["area_id": "a", "name": "Büro", "temperature_entity_id": "sensor.t1"],
            ["area_id": "b", "name": "Küche", "temperature_entity_id": "sensor.t2"],
            ["area_id": "c", "name": "Flur"],
        ])
        let s = sources([state("sensor.t1", "19.44"), state("sensor.t2", "22.1")], registry: registry)
        #expect(HomeSummary.climate.text(s) == "19,4 - 22,1°")
        #expect(HomeSummary.climate.text(sources([])) == nil)
    }

    @Test func reportsSecurityLikeTheFrontend() {
        #expect(HomeSummary.security.text(sources([state("lock.front", "locked")])) == "Alles sicher")
        #expect(HomeSummary.security.text(sources([state("lock.front", "unlocked"), state("lock.back", "locked")])) == "1 entriegelt")
        #expect(HomeSummary.security.text(sources([state("alarm_control_panel.home", "disarmed")])) == "1 deaktiviert")
        let window = state("binary_sensor.window", "on", ["device_class": "window"])
        let s = sources([state("lock.front", "locked"), window])
        #expect(HomeSummary.security.text(s, alerts: [.init(entity: "binary_sensor.window")]) == "1 Warnung")
        #expect(HomeSummary.security.text(sources([window])) == nil)
    }

    @Test func countsAlertsMediaAndPersons() {
        let s = sources([
            state("binary_sensor.smoke", "on", ["device_class": "smoke"]), state("binary_sensor.water", "off"),
            state("media_player.tv", "playing"), state("media_player.radio", "paused"),
            state("person.a", "home"), state("person.b", "not_home"),
        ])
        let alerts = HomeSummary.AlertEntity.list(["binary_sensor.smoke", ["entity": "binary_sensor.water", "severity": "warning"]])
        #expect(HomeSummary.alerts.text(s, alerts: alerts) == "1 aktiver Alarm")
        #expect(HomeSummary.alerts.text(s) == nil)
        #expect(HomeSummary.mediaPlayers.text(s) == "1 Wiedergabe")
        #expect(HomeSummary.persons.text(s) == "1 Person zuhause")
        #expect(HomeSummary.persons.text(sources([state("person.a", "work")])) == "Niemand zuhause")
    }

    @Test func summarisesMaintenance() {
        let battery: [String: JSONValue] = ["device_class": "battery"]
        let s = sources([
            state("sensor.remote_battery", "12", battery), state("sensor.door_battery", "80", battery),
            state("sensor.old_battery", "unavailable", battery),
            state("binary_sensor.pump_problem", "on", ["device_class": "problem"]),
        ])
        #expect(HomeSummary.maintenance.text(s) == "1 niedriger Batteriestand, 1 Problem, 1 nicht verfügbares Gerät")
        #expect(HomeSummary.maintenance.text(sources([state("sensor.door_battery", "80", battery)])) == "Alles in Ordnung")
    }

    @Test func ignoresLowBatteriesWhileCharging() {
        let registry = HARegistry(entitiesForDisplay: ["entities": [
            ["ei": "sensor.phone_battery", "di": "phone"], ["ei": "binary_sensor.phone_charging", "di": "phone"],
        ]], devices: [], areas: [])
        let s = sources([
            state("sensor.phone_battery", "5", ["device_class": "battery"]),
            state("binary_sensor.phone_charging", "on", ["device_class": "battery_charging"]),
        ], registry: registry)
        #expect(HomeSummary.maintenance.text(s) == "Alles in Ordnung")
    }

    @Test func formatsEnergyShort() {
        #expect(HomeSummary.consumptionShort(4.687) == "4,69 kWh")
        #expect(HomeSummary.consumptionShort(0.5) == "500 Wh")
        #expect(HomeSummary.consumptionShort(1234) == "1,23 MWh")
        #expect(HomeSummary.energy.text(sources([]), energyUsed: 12.34) == "12,3 kWh")
    }
}

/// Optional: summaries of a real instance (`HAUSMEISTER_SUMMARY_FIXTURE` with states and
/// registries). Prints the texts; such exports are private and never committed.
@Suite("Home summary fixture")
struct HomeSummaryFixtureTests {
    @Test func printsSummariesOfARealInstance() throws {
        guard let path = ProcessInfo.processInfo.environment["HAUSMEISTER_SUMMARY_FIXTURE"] else { return }
        let json = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        let states = (json["states"]?.arrayValue ?? []).compactMap(HAEntityState.init(json:))
        let byID = Dictionary(states.map { ($0.entityID, $0) }, uniquingKeysWith: { a, _ in a })
        let registry = HARegistry(entitiesForDisplay: json["ents"] ?? [:], devices: json["devs"] ?? [], areas: json["areas"] ?? [])
        let sources = HomeSummary.Sources(entityIDs: byID.keys.sorted(), state: { byID[$0] }, registry: registry)
        for summary in HomeSummary.allCases where summary != .energy && summary != .alerts {
            print("SUMMARY \(summary.label): \(summary.text(sources) ?? "—")")
        }
    }
}
