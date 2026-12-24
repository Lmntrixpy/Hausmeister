import Foundation
import Testing
@testable import HACore

private let hour0 = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01 00:00 UTC
private let hour1 = hour0.addingTimeInterval(3600)

private func rows(_ values: [(Date, Double)]) -> [HAStatisticPoint] {
    values.map { HAStatisticPoint(start: $0.0, change: $0.1) }
}

/// Grid with import/export, solar, one device – the current `energy_sources` format.
private let prefsJSON: JSONValue = [
    "energy_sources": [
        ["type": "solar", "stat_energy_from": "sensor.pv_energy", "config_entry_solar_forecast": ["entry1"], "stat_rate": "sensor.pv_power"],
        ["type": "grid", "stat_energy_from": "sensor.grid_in", "stat_energy_to": "sensor.grid_out",
         "stat_cost": nil, "number_energy_price": 0.3, "power_config": ["stat_rate": "sensor.grid_power"]],
        ["type": "unknown_future_type", "stat_energy_from": "sensor.x"],
    ],
    "device_consumption": [["stat_consumption": "sensor.fridge_energy", "stat_rate": "sensor.fridge_power", "name": "Kühlschrank"]],
    "device_consumption_water": [],
    "device_consumption_gas": [],
]

@Suite("Energy preferences")
struct EnergyPreferencesTests {
    @Test func parsesCurrentFormatAndSkipsUnknownTypes() {
        let prefs = EnergyPreferences(json: prefsJSON)
        #expect(prefs.sources.count == 2)
        #expect(prefs.sources(.grid).first?.statEnergyTo == "sensor.grid_out")
        #expect(prefs.sources(.grid).first?.statRate == "sensor.grid_power")
        #expect(prefs.sources(.solar).first?.solarForecastEntries == ["entry1"])
        #expect(prefs.devices.first?.name == "Kühlschrank")
    }

    @Test func flattensLegacyGridFlows() {
        let prefs = EnergyPreferences(json: ["energy_sources": [[
            "type": "grid",
            "flow_from": [["stat_energy_from": "sensor.in_1"], ["stat_energy_from": "sensor.in_2"]],
            "flow_to": [["stat_energy_to": "sensor.out"]],
        ]]])
        #expect(prefs.sources(.grid).compactMap(\.statEnergyFrom) == ["sensor.in_1", "sensor.in_2"])
        #expect(prefs.sources(.grid).compactMap(\.statEnergyTo) == ["sensor.out"])
    }

    @Test func referencesStatisticsWithCostSensors() {
        let prefs = EnergyPreferences(json: prefsJSON)
        var info = EnergyInfo()
        info = EnergyInfo(json: ["cost_sensors": ["sensor.grid_in": "sensor.grid_in_cost"]])
        let ids = prefs.referencedStatistics(info: info, include: ["grid", "solar", "device"])
        #expect(ids == ["sensor.pv_energy", "sensor.grid_in", "sensor.grid_in_cost", "sensor.grid_out", "sensor.fridge_energy"])
        #expect(prefs.referencedPowerStatistics == ["sensor.pv_power", "sensor.grid_power", "sensor.fridge_power"])
    }
}

@Suite("Energy calculation")
struct EnergyMathTests {
    private let prefs = EnergyPreferences(json: prefsJSON)

    /// Hour 0: 2 kWh from the grid, no sun. Hour 1: 3 kWh sun, 1 kWh exported, 0.5 kWh imported.
    private var sums: EnergySums {
        EnergySums(prefs: prefs, stats: [
            "sensor.grid_in": rows([(hour0, 2), (hour1, 0.5)]),
            "sensor.grid_out": rows([(hour1, 1)]),
            "sensor.pv_energy": rows([(hour1, 3)]),
        ])
    }

    @Test func sumsPerPeriodAndInTotal() {
        #expect(sums.timestamps == [hour0, hour1])
        #expect(sums.total(.fromGrid) == 2.5)
        #expect(sums.total(.solar) == 3)
        #expect(sums.value(.toGrid, at: hour1) == 1)
    }

    @Test func splitsConsumptionBySource() {
        let consumption = EnergyConsumption(sums)
        let second = consumption.perPeriod[hour1]!
        #expect(second.usedTotal == 2.5)          // 0.5 + 3 − 1
        #expect(second.solarToGrid == 1)
        #expect(second.usedSolar == 2)
        #expect(second.usedGrid == 0.5)
        #expect(consumption.total.usedTotal == 4.5)
    }

    @Test func gaugesFollowTheFrontend() {
        // Self-sufficiency: 1 − 2.5 / 4.5
        #expect(abs((EnergyGauges.selfSufficiency(sums) ?? 0) - 44.444) < 0.01)
        // Imported more than exported: 1 − 1 / 2.5
        #expect(abs((EnergyGauges.gridNeutrality(sums) ?? 0) - 0.6) < 0.0001)
        // Solar used at home: 2 of 3 kWh
        #expect(abs((EnergyGauges.solarConsumed(sums, hasBattery: false) ?? 0) - 66.667) < 0.01)
        #expect(EnergyGauges.lowCarbon(sums, fossil: nil) == nil)
        // Fossil 1 kWh of (2.5 + 3 − 1) consumed → 78 % low carbon.
        #expect(EnergyGauges.lowCarbon(sums, fossil: ["a": 1]) == 78)
    }

    @Test func batteryChargedFromSolarIsCountedWhenUsedLater() {
        let json: JSONValue = ["energy_sources": [
            ["type": "solar", "stat_energy_from": "sensor.pv"],
            ["type": "battery", "stat_energy_from": "sensor.bat_out", "stat_energy_to": "sensor.bat_in"],
        ]]
        let prefs = EnergyPreferences(json: json)
        // Hour 0: 2 kWh sun, all into the battery. Hour 1: 2 kWh out of the battery to the home.
        let sums = EnergySums(prefs: prefs, stats: [
            "sensor.pv": rows([(hour0, 2)]), "sensor.bat_in": rows([(hour0, 2)]), "sensor.bat_out": rows([(hour1, 2)]),
        ])
        #expect(EnergyGauges.solarConsumed(sums, hasBattery: true) == 100)
        #expect(EnergyConsumption(sums).perPeriod[hour0]?.solarToBattery == 2)
    }

    @Test func infersGridChargingBeforeSolar() {
        // 3 kWh from the grid, 1 kWh used: 2 kWh must have gone into the battery.
        let flows = EnergyFlows.compute(.init(fromGrid: 3, toGrid: 0, solar: 0, toBattery: 2, fromBattery: 0))
        #expect(flows.gridToBattery == 2)
        #expect(flows.usedGrid == 1)
    }

    @Test func suggestsStatisticPeriods() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let day = calendar.date(from: DateComponents(year: 2026, month: 3, day: 1))!
        let endOfDay = day.addingTimeInterval(86400 - 0.001)
        #expect(EnergyPeriod.suggested(start: day, end: endOfDay, calendar: calendar) == "hour")
        #expect(EnergyPeriod.suggested(start: day, end: day.addingTimeInterval(7 * 86400), calendar: calendar) == "day")
        let endOfYear = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23, minute: 59))!
        let jan = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1))!
        #expect(EnergyPeriod.suggested(start: jan, end: endOfYear, calendar: calendar) == "month")
        #expect(EnergyPeriod.suggested(start: day, end: endOfDay, fine: true, calendar: calendar) == "5minute")
    }

    @Test func comparesWithThePreviousPeriod() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let day = calendar.date(from: DateComponents(year: 2026, month: 3, day: 10))!
        let (start, end) = HomeAssistantClient.compareRange(start: day, end: day.addingTimeInterval(86400 - 0.001), mode: .previous, calendar: calendar)
        #expect(start == day.addingTimeInterval(-86400))
        #expect(end < day)
        let march = calendar.date(from: DateComponents(year: 2026, month: 3, day: 1))!
        let endMarch = calendar.date(from: DateComponents(year: 2026, month: 3, day: 31, hour: 23, minute: 59))!
        #expect(HomeAssistantClient.compareRange(start: march, end: endMarch, mode: .previous, calendar: calendar).0
                == calendar.date(from: DateComponents(year: 2026, month: 2, day: 1)))
    }

    @Test func formatsEnergyAndPower() {
        let locale = Locale(identifier: "de_DE")
        #expect(EnergyFormat.energy(0.5, locale: locale) == "500 Wh")
        #expect(EnergyFormat.energy(1234, locale: locale) == "1,23 MWh")
        #expect(EnergyFormat.power(850, locale: locale) == "850 W")
        #expect(EnergyFormat.watts(1.5, unit: "kW") == 1500)
        #expect(abs(EnergyFormat.litersPerMinute(1, unit: "m³/h") - 16.667) < 0.001)
    }
}

@Suite("Timer list")
struct TimerListTests {
    private let now = Date(timeIntervalSince1970: 1_767_225_600)

    private func timer(_ id: String, status: String, finishesIn: Double? = nil, paused: Double? = nil, endedAgo: Double? = nil) -> JSONValue {
        var json: [String: JSONValue] = ["timer_id": .string(id), "name": .string(id), "status": .string(status),
                                         "created_duration": 300, "total_duration": 300, "created_at": "2026-01-01T00:00:00+00:00"]
        if let finishesIn { json["finishes_at"] = .string(ISO8601DateFormatter().string(from: now.addingTimeInterval(finishesIn))) }
        if let paused { json["paused_remaining"] = .number(paused) }
        if let endedAgo { json["ended_at"] = .string(ISO8601DateFormatter().string(from: now.addingTimeInterval(-endedAgo))) }
        return .object(json)
    }

    @Test func appliesSubscriptionMessages() {
        var timers = HATimerListTimer.apply(["type": "timers", "timers": [timer("a", status: "active", finishesIn: 120)]], to: [])
        #expect(timers.map(\.id) == ["a"])
        timers = HATimerListTimer.apply(["type": "change", "event_type": "created", "timer": timer("b", status: "paused", paused: 30)], to: timers)
        #expect(timers.map(\.id) == ["a", "b"])
        timers = HATimerListTimer.apply(["type": "change", "event_type": "paused", "timer": timer("a", status: "paused", paused: 100)], to: timers)
        #expect(timers.first?.status == .paused)
        timers = HATimerListTimer.apply(["type": "change", "event_type": "removed", "timer": timer("b", status: "cancelled")], to: timers)
        #expect(timers.map(\.id) == ["a"])
    }

    @Test func computesRemainingVisibilityAndOrder() {
        let active = HATimerListTimer(json: timer("a", status: "active", finishesIn: 125))!
        let paused = HATimerListTimer(json: timer("p", status: "paused", paused: 30))!
        let recent = HATimerListTimer(json: timer("f", status: "finished", endedAgo: 60))!
        let old = HATimerListTimer(json: timer("o", status: "finished", endedAgo: 600))!
        #expect(abs(active.remaining(at: now) - 125) < 1)
        #expect(paused.remaining(at: now) == 30)
        #expect(recent.isVisible(at: now) && !old.isVisible(at: now))
        #expect(HATimerListTimer.sorted([paused, active, recent], at: now).map(\.id) == ["f", "a", "p"])
        #expect(HATimerListTimer.format(593) == "9:53")
        #expect(HATimerListTimer.format(3725) == "1:02:05")
        #expect(HATimerListTimer.format(34.2) == "0:35")
    }
}
