import Foundation
import HACore
import SwiftUI
import Testing
@testable import HARendering

@Suite("History comparison")
struct HistoryComparisonTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func date(_ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    @Test func comparesWithTheSpanBefore() {
        let window = HistoryWindow(start: date(5, 10, 6), end: date(5, 10, 9))
        #expect(HistoryComparison.previous.window(for: window, calendar: calendar) == HistoryWindow(start: date(5, 10, 3), end: date(5, 10, 6)))
        #expect(HistoryComparison.weekEarlier.window(for: window, calendar: calendar) == HistoryWindow(start: date(5, 3, 6), end: date(5, 3, 9)))
        #expect(HistoryComparison.earlier(by: 7200).window(for: window, calendar: calendar).start == date(5, 10, 4))
    }

    /// 29 March 2026 has 23 hours in Berlin.
    @Test func wholeDaysStartAtMidnightAcrossClockChanges() {
        let monday = HistoryWindow(start: date(3, 30), end: date(3, 31))
        #expect(HistoryComparison.previous.window(for: monday, calendar: calendar).start == date(3, 29))
        let sunday = HistoryWindow(start: date(3, 29), end: date(3, 30))
        #expect(HistoryComparison.previous.window(for: sunday, calendar: calendar).start == date(3, 28))
    }

    @Test func movesValuesOntoTheOtherSpan() {
        let start = date(5, 10)
        let data = HistoryData(history: ["a": [HAHistoryPoint(state: "1", lastChanged: start)]],
                               statistics: ["b": [HAStatisticPoint(start: start, mean: 2, min: 1, max: 3)]])
        let shifted = data.shifted(by: 3600)
        #expect(shifted.history["a"]?.first?.lastChanged == start + 3600 && shifted.statistics["b"]?.first?.start == start + 3600)
        #expect(DetailedHistoryChart.line("b", in: shifted, end: start + 7200) == [.init(date: start + 3600, value: 2)])
        #expect(DetailedHistoryChart.line("a", in: shifted, end: start + 7200).map(\.value) == [1, 1])
        #expect(HistoryData().isEmpty && !data.isEmpty)
    }
}

@Suite("Energy distribution layout")
struct EnergyDistributionLayoutTests {
    private func layout(_ sources: JSONValue, width: CGFloat = 340) -> EnergyDistributionLayout {
        let data = EnergyData(start: Date(timeIntervalSince1970: 1_767_225_600), end: nil, period: "hour",
                              prefs: EnergyPreferences(json: ["energy_sources": sources]), info: EnergyInfo())
        return EnergyDistributionLayout(EnergyDistribution(data), width: width)
    }

    private let grid: JSONValue = ["type": "grid", "stat_energy_from": "a", "stat_energy_to": "b"]
    private let solar: JSONValue = ["type": "solar", "stat_energy_from": "c"]
    private let battery: JSONValue = ["type": "battery", "stat_energy_from": "d", "stat_energy_to": "e"]
    private let gas: JSONValue = ["type": "gas", "stat_energy_from": "f"]
    private let water: JSONValue = ["type": "water", "stat_energy_from": "g"]

    @Test func showsOnlyTheRowsInUse() {
        let simple = layout([grid])
        #expect(Set(simple.centers.keys) == [.grid, .home] && Set(simple.lines.keys) == [.gridToHome])
        let full = layout([grid, solar, battery, gas, water])
        #expect(Set(full.centers.keys) == [.solar, .topRight, .grid, .home, .battery, .water])
        #expect(Set(full.lines.keys) == [.solarToGrid, .solarToHome, .solarToBattery, .gridToHome, .batteryToHome, .batteryToGrid, .topRightToHome, .waterToHome])
        #expect(full.size.height > simple.size.height)
    }

    @Test(arguments: [160.0, 340, 900]) func circlesStayInsideAndApart(width: CGFloat) throws {
        let result = layout([grid, solar, battery, gas, water], width: width)
        for center in result.centers.values {
            #expect(center.x - result.radius >= 0 && center.x + result.radius <= width && center.y + result.radius <= result.size.height)
        }
        let left = try #require(result.centers[.grid]), middle = try #require(result.centers[.solar]), right = try #require(result.centers[.home])
        #expect(middle.x - left.x > 2 * result.radius && right.x - middle.x > 2 * result.radius)
    }

    @Test func linesEndAtTheCircles() throws {
        let result = layout([grid, solar, battery])
        let home = try #require(result.centers[.home]), end = try #require(result.lines[.solarToHome]?.currentPoint)
        #expect(abs(hypot(end.x - home.x, end.y - home.y) - result.radius) < 0.5)
    }
}
