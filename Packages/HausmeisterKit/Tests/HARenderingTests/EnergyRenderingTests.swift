import Foundation
import HACore
import HADashboard
import SwiftUI
import Testing
@testable import HARendering

@Suite("Sankey layout")
struct SankeyLayoutTests {
    @Test func scalesNodesAndStacksRibbons() {
        var graph = SankeyGraph()
        graph.nodes = [
            SankeyNode(id: "grid", label: "Netz", value: 3, color: .blue, column: 0),
            SankeyNode(id: "solar", label: "Solar", value: 1, color: .orange, column: 0),
            SankeyNode(id: "home", label: "Haus", value: 4, color: .green, column: 1),
            SankeyNode(id: "zero", label: "Leer", value: 0, color: .gray, column: 1),
        ]
        graph.links = [SankeyLink(source: "grid", target: "home", value: 3), SankeyLink(source: "solar", target: "home", value: 1)]
        let layout = graph.layout(in: CGSize(width: 200, height: 110), gap: 10)
        #expect(layout.frames["zero"] == nil)
        let grid = layout.frames["grid"]!, solar = layout.frames["solar"]!, home = layout.frames["home"]!
        // Column 0 holds 4 units in 100 pt (110 minus one gap): 25 pt per unit.
        #expect(abs(grid.height - 75) < 0.01 && abs(solar.height - 25) < 0.01)
        #expect(abs(home.height - 100) < 0.01)
        #expect(home.minX > grid.maxX)
        // The second ribbon starts where the first one ends on the home node.
        #expect(abs(layout.ribbons[1].to.minY - (home.minY + 75)) < 0.01)
    }

    @Test func timerDurationUsesSelectorFormat() {
        #expect(TimerListCardView.duration(3725) == ["hours": 1, "minutes": 2, "seconds": 5])
    }
}

@Suite("Energy collection periods")
struct EnergyCollectionPeriodTests {
    @Test func intervalsCoverWholePeriods() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = calendar.date(from: DateComponents(year: 2026, month: 5, day: 14, hour: 15))!
        let day = EnergyCollection.interval(.day, containing: date, calendar: calendar)
        #expect(day.start == calendar.date(from: DateComponents(year: 2026, month: 5, day: 14)))
        #expect(day.end.timeIntervalSince(day.start) > 86399)
        let month = EnergyCollection.interval(.month, containing: date, calendar: calendar)
        #expect(month.start == calendar.date(from: DateComponents(year: 2026, month: 5, day: 1)))
        #expect(calendar.component(.day, from: month.end) == 31)
    }
}

@Suite("Detailed history")
struct DetailedHistoryTests {
    private let t0 = Date(timeIntervalSince1970: 1_767_225_600)

    @Test func picksTheClosestRange() {
        #expect(HistoryRange.closest(hours: 24) == .day)
        #expect(HistoryRange.closest(hours: 2) == .hour)
        #expect(HistoryRange.closest(hours: 24 * 5) == .week)
        #expect(HistoryRange.closest(hours: 24 * 90) == .month)
        #expect(HistoryRange.hour.statisticPeriod == nil && HistoryRange.week.statisticPeriod == "hour")
    }

    @Test func looksUpValuesAtATime() {
        let history = [HAHistoryPoint(state: "20.5", lastChanged: t0), HAHistoryPoint(state: "unavailable", lastChanged: t0 + 600),
                       HAHistoryPoint(state: "21", lastChanged: t0 + 1200)]
        #expect(DetailedHistoryChart.value(at: t0 + 300, in: history) == 20.5)
        #expect(DetailedHistoryChart.value(at: t0 + 900, in: history) == nil)
        #expect(DetailedHistoryChart.value(at: t0 - 1, in: history) == nil)
        let points = DetailedHistoryChart.numericPoints(history, end: t0 + 3600)
        #expect(points.map(\.value) == [20.5, 21, 21])
        #expect(points.last?.date == t0 + 3600)
        let rows = [HAStatisticPoint(start: t0, mean: 1), HAStatisticPoint(start: t0 + 300, mean: 2)]
        #expect(DetailedHistoryChart.row(at: t0 + 299, in: rows)?.mean == 1)
        #expect(DetailedHistoryChart.row(at: t0 + 400, in: rows)?.mean == 2)
    }

    @Test func skipsHistoryForStatelessDomains() {
        #expect(MoreInfoContent.hasHistory("sensor"))
        #expect(!MoreInfoContent.hasHistory("scene"))
    }
}

@Suite("Energy sources and groups")
struct EnergyGroupingTests {
    @Test func combinesSourcesOfOneKind() {
        typealias Row = EnergySourcesTableCardView.Row
        func row(_ id: String, _ kind: Row.Kind, _ energy: Double?, cost: Double? = nil) -> Row {
            Row(id: id, kind: kind, name: id, color: .red, energy: energy, compareEnergy: nil, unit: "kWh", cost: cost)
        }
        let rows = EnergySourcesTableCardView.combined([row("roof", .solar, 3), row("garage", .solar, 2), row("day", .gridImport, 1, cost: 0.3),
                                                        row("night", .gridImport, nil, cost: 0.2), row("export", .gridExport, 4)])
        #expect(rows.map(\.energy) == [5, 1, 4])
        #expect(abs((rows[1].cost ?? 0) - 0.5) < 0.0001 && rows[0].cost == nil)
        #expect(rows[2].name == "export")
        let t = Date(timeIntervalSince1970: 0)
        let bars = EnergyBar.combined([EnergyBar(series: "a", date: t, value: 1), EnergyBar(series: "b", date: t, value: 2),
                                       EnergyBar(series: "b", date: t + 3600, value: 4)], as: "Solar")
        #expect(bars.map(\.value) == [3, 4])
    }

    @Test func groupsDevicesByFloorAndArea() {
        let registry = HARegistry(
            entitiesForDisplay: ["entities": [["ei": "sensor.oven", "ai": "kitchen"], ["ei": "sensor.tv", "ai": "living"],
                                              ["ei": "sensor.pc", "ai": "office"], ["ei": "sensor.pump", "ai": "garden"]]],
            devices: [],
            areas: [["area_id": "kitchen", "name": "Kitchen", "floor_id": "ground"], ["area_id": "living", "name": "Living", "floor_id": "ground"],
                    ["area_id": "office", "name": "Office", "floor_id": "upper"], ["area_id": "garden", "name": "Garden"]],
            floors: [["floor_id": "ground", "name": "Ground", "level": 0], ["floor_id": "upper", "name": "Upper", "level": 1]])
        let devices = ["oven", "tv", "pc", "pump", "loose"].enumerated().map { (id: $0.element, entityID: "sensor.\($0.element)", value: Double($0.offset + 1)) }
        let full = SankeyGrouping(devices, registry: registry, byFloor: true, byArea: true)
        #expect(full.groups.map(\.id) == ["floor:upper", "area:office", "floor:ground", "area:living", "area:kitchen", "area:garden"])
        #expect(full.groups.first { $0.id == "floor:ground" }?.value == 3)
        #expect(full.groups.last?.parent == nil && full.levels == 2)
        #expect(full.parents["tv"] == "area:living" && full.parents["loose"] == nil)
        #expect(full.order == ["pc", "tv", "oven", "pump", "loose"])
        let floors = SankeyGrouping(devices, registry: registry, byFloor: true, byArea: false)
        #expect(floors.parents["tv"] == "floor:ground" && floors.parents["pump"] == nil && floors.levels == 1)
        #expect(SankeyGrouping(devices, registry: registry, byFloor: false, byArea: false).levels == 0)
        #expect(SankeyGrouping(devices, registry: registry, byFloor: false, byArea: true).groups.allSatisfy { $0.level == 0 && $0.parent == nil })
    }

    @Test func labelsDoNotOverlap() {
        func label(_ id: String, _ center: CGFloat, _ value: Double) -> SankeyLabel { SankeyLabel(id: id, center: center, size: 80, value: value) }
        #expect(SankeyLabel.spread([label("a", 40, 1), label("b", 200, 1)], length: 360) == ["a": 40, "b": 200])
        #expect(SankeyLabel.spread([label("a", 170, 1), label("b", 180, 1), label("c", 350, 1)], length: 360) == ["a": 135, "b": 215, "c": 320])
        #expect(SankeyLabel.spread([label("a", 10, 5), label("b", 20, 1), label("c", 30, 3)], length: 170) == ["a": 40, "c": 120])
    }

    @Test func limitsTextLength() {
        let limits = TextLimits(HAEntityState(entityID: "input_text.note", state: "", attributes: ["min": 2, "max": 4], lastChanged: nil, lastUpdated: nil))
        #expect(!limits.allow("a") && limits.allow("ab") && !limits.allow("abcde"))
    }
}
