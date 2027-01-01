import Foundation
import Testing
@testable import HACore

private let t0 = Date(timeIntervalSince1970: 1_767_225_600)
private let t1 = t0 + 3600

private func rows(_ values: Double...) -> [HAStatisticPoint] {
    values.enumerated().map { HAStatisticPoint(start: t0 + Double($0.offset) * 3600, change: $0.element) }
}

@Suite("Energy by source")
struct EnergySourcesTests {
    private let prefs = EnergyPreferences(json: ["energy_sources": [
        ["type": "grid", "name": "Day", "stat_energy_from": "day", "stat_energy_to": "export", "stat_rate": "p_day"],
        ["type": "grid", "name": "Night", "stat_energy_from": "night", "stat_rate": "p_night"],
        ["type": "solar", "stat_energy_from": "sun", "stat_rate": "p_sun"],
        ["type": "battery", "stat_energy_from": "out", "stat_energy_to": "in", "stat_rate": "p_bat"],
    ]])

    private func series(_ stats: [String: [HAStatisticPoint]], combine: Bool = false, prefs: EnergyPreferences? = nil) -> [EnergyUsageSeries] {
        EnergyUsageSeries.build(prefs: prefs ?? self.prefs, stats: stats, combine: combine)
    }

    @Test func keepsGridSourcesApart() {
        let all = series(["day": rows(2, 0), "night": rows(1, 3), "export": rows(0, 0), "sun": rows(1, 1), "in": rows(0, 0), "out": rows(0, 0)])
        #expect(all.filter { $0.kind == .fromGrid }.map(\.values) == [[t0: 2, t1: 0], [t0: 1, t1: 3]])
        #expect(all.filter { $0.kind == .fromGrid }.map { $0.source?.name } == ["Day", "Night"])
        #expect(!all.contains { $0.kind == .usedGrid })
        #expect(all.first { $0.kind == .usedSolar }?.values == [t0: 1, t1: 1])
    }

    @Test func combinesGridSources() {
        let all = series(["day": rows(2, 0), "night": rows(1, 3), "out": rows(0, 0)], combine: true)
        let grid = all.filter { $0.kind == .fromGrid }
        #expect(grid.count == 1 && grid[0].index == nil && grid[0].values == [t0: 3, t1: 3])
    }

    /// Two grids charge the battery: nobody knows whose energy that was.
    @Test func ambiguousPeriodsAreShownTogether() {
        let all = series(["day": rows(2, 4), "night": rows(2, 0), "in": rows(1, 1), "out": rows(0, 0)])
        #expect(all.filter { $0.kind == .fromGrid }.map(\.values) == [[t1: 3]])
        #expect(all.first { $0.kind == .usedGrid }?.values == [t0: 3])
        #expect(all.first { $0.kind == .toBattery }?.values == [t0: -1, t1: -1])
    }

    @Test func separateSourcesAddUpToTheCombinedOnes() {
        let stats = ["day": rows(2, 4, 0.5), "night": rows(2, 0, 1), "in": rows(1, 1, 0), "out": rows(0, 0, 0.7), "sun": rows(0, 3, 1), "export": rows(0, 1, 0.2)]
        func total(_ all: [EnergyUsageSeries]) -> Double { all.reduce(0) { $0 + $1.values.values.reduce(0, +) } }
        #expect(abs(total(series(stats)) - total(series(stats, combine: true))) < 0.000_1)
        #expect(abs(total(series(stats)) - (EnergyConsumption(EnergySums(prefs: prefs, stats: stats)).total.usedTotal - 2 - 1.2)) < 0.000_1)
    }

    @Test func measuredBatteriesShowWhatReachedTheHome() {
        let prefs = EnergyPreferences(json: ["energy_sources": [
            ["type": "grid", "stat_energy_from": "grid"],
            ["type": "battery", "stat_energy_from_grid": "gb", "stat_energy_from_solar": "sb", "stat_energy_to_home": "bh", "stat_energy_to_grid": "bg"],
            ["type": "battery", "stat_energy_from": "out", "stat_energy_to": "in"],
        ]])
        let all = series(["grid": rows(3), "gb": rows(1), "sb": rows(0), "bh": rows(0.5), "bg": rows(0), "out": rows(0.4), "in": rows(0)], prefs: prefs)
        #expect(all.filter { $0.kind == .fromBattery }.map { $0.values[t0] } == [0.5, 0.4])
        #expect(all.first { $0.kind == .toBattery }?.values == [t0: -1])
        #expect(all.first { $0.kind == .fromGrid }?.values == [t0: 2])
    }

    @Test func sankeySplitsFlowsByShare() throws {
        let stats = ["day": rows(3, 0), "night": rows(1, 2), "sun": rows(2, 0), "export": rows(0, 0), "in": rows(0, 0), "out": rows(0, 0)]
        let split = EnergyFlowGraph(prefs: prefs, stats: stats, combine: false)
        #expect(split.nodes.filter { $0.kind == .grid }.map(\.id) == ["grid:day", "grid:night"])
        #expect(split.nodes.first { $0.kind == .solar }?.id == "solar")
        func link(_ source: String) -> Double { split.links.first { $0.source == source && $0.target == "home" }?.value ?? 0 }
        #expect(link("grid:day") == 3 && link("grid:night") == 3 && link("solar") == 2)
        let combined = EnergyFlowGraph(prefs: prefs, stats: stats, combine: true)
        #expect(combined.nodes.first { $0.kind == .grid }?.value == 6)
        #expect(combined.links.first { $0.source == "grid" }?.value == 6 && combined.homeValue == 8)
    }

    @Test func powerSankeySplitsLiveValues() {
        let readings = ["p_day": 300.0, "p_night": -100, "p_sun": 500, "p_bat": 0]
        let watts: (String) -> Double = { readings[$0] ?? 0 }
        let power = EnergyLivePower(prefs: prefs, watts: watts)
        #expect(power.fromGrid == 300 && power.toGrid == 100 && power.flows.usedTotal == 700)
        let graph = EnergyFlowGraph(prefs: prefs, power: power, combine: false, watts: watts)
        #expect(graph.nodes.filter { $0.value > 0 }.map(\.id).sorted() == ["grid:p_day", "grid_return:p_night", "solar"])
        #expect(graph.links.first { $0.target == "grid_return:p_night" }?.value == 100)
        #expect(EnergyFlowGraph(prefs: prefs, power: power, combine: true, watts: watts).links.first { $0.source == "grid" }?.value == 300)
    }
}

@Suite("Energy distribution")
struct EnergyDistributionTests {
    private func data(_ prefs: JSONValue, _ stats: [String: [HAStatisticPoint]]) -> EnergyData {
        var data = EnergyData(start: t0, end: nil, period: "hour", prefs: EnergyPreferences(json: ["energy_sources": prefs]), info: EnergyInfo())
        data.stats = stats
        return data
    }

    @Test func onlyHasWhatIsConfigured() {
        let result = EnergyDistribution(data([["type": "grid", "stat_energy_from": "grid"], ["type": "gas", "stat_energy_from": "gas"]], ["grid": rows(2), "gas": rows(1)]))
        #expect(result.fromGrid == 2 && result.toGrid == nil && result.solar == nil && result.fromBattery == nil && result.gas == 1 && result.water == nil)
        #expect(result.ring.map(\.part) == [.grid] && result.ring[0].share == 1 && result.unit == "kWh")
    }

    @Test func ringSharesAddUpToOne() {
        var input = data([["type": "grid", "stat_energy_from": "grid", "stat_energy_to": "export"], ["type": "solar", "stat_energy_from": "sun"]],
                         ["grid": rows(4, 0), "export": rows(0, 2), "sun": rows(0, 6)])
        input.co2SignalEntity = "sensor.co2"
        input.fossil = ["x": 1]
        let result = EnergyDistribution(input)
        #expect(result.ring.map(\.part) == [.solar, .lowCarbon, .grid] && result.ring.map(\.share) == [0.5, 0.375, 0.125])
        #expect(result.lowCarbon == 3 && result.homeToGrid == 0)
        #expect(result.duration(0) == 6 && result.duration(5) == 3.5)
        #expect(EnergyDistribution(data([["type": "grid", "stat_energy_from": "grid"]], [:])).ring.isEmpty)
    }

    @Test func exportWithoutAKnownSourceComesFromTheHome() {
        let result = EnergyDistribution(data([["type": "grid", "stat_energy_from": "grid", "stat_energy_to": "export"]], ["grid": rows(1), "export": rows(3)]))
        #expect(result.homeToGrid == 3 && EnergyDistribution.isFlowing(result.homeToGrid) && !EnergyDistribution.isFlowing(0.000_4))
    }

    @Test func weighsBatteriesByCapacity() {
        let prefs = EnergyPreferences(json: ["energy_sources": [
            ["type": "battery", "stat_soc": "a", "capacity": 10], ["type": "battery", "stat_soc": "b", "entity_capacity": "cap"], ["type": "battery", "stat_soc": "c"],
        ]])
        let readings: [String: (Double, String?)] = ["a": (100, "%"), "b": (0, "%"), "cap": (30000, "Wh")]
        #expect(EnergyDistribution.stateOfCharge(prefs) { readings[$0].map { (value: $0.0, unit: $0.1) } } == 25)
        #expect(EnergyDistribution.stateOfCharge(prefs) { _ in nil } == nil)
    }

    @Test func formatsInACommonUnit() {
        let english = Locale(identifier: "en_US")
        #expect(EnergyFormat.energy(0.25, in: EnergyFormat.energyUnit(12), locale: english) == "0.25 kWh")
        #expect(EnergyFormat.energy(0.25, in: EnergyFormat.energyUnit(0.3), locale: english) == "250 Wh" && EnergyFormat.energyUnit(2500) == "MWh")
    }
}
