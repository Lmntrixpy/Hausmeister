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
