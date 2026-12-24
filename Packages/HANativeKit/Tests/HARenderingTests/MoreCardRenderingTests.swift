import Foundation
import HACore
import HADashboard
import Testing
@testable import HARendering

@Suite("Entity filter state filters")
struct StateFilterTests {
    private let light = HAEntityState(entityID: "light.a", state: "on", attributes: ["brightness": 120])
    private let temp = HAEntityState(entityID: "sensor.t", state: "21.5")

    @Test func matchesPlainAndOperatorFilters() {
        #expect(StateFilter.matches(light, filter: "on"))
        #expect(!StateFilter.matches(light, filter: "off"))
        #expect(StateFilter.matches(temp, filter: ["operator": ">", "value": 20]))
        #expect(!StateFilter.matches(temp, filter: ["operator": "<=", "value": "20"]))
        #expect(StateFilter.matches(light, filter: ["operator": "in", "value": ["on", "unavailable"]]))
        #expect(StateFilter.matches(light, filter: ["operator": "not in", "value": ["off"]]))
        #expect(StateFilter.matches(light, filter: ["attribute": "brightness", "operator": ">=", "value": 100]))
        #expect(StateFilter.matches(temp, filter: ["operator": "regex", "value": "^21"]))
        #expect(!StateFilter.matches(temp, filter: ["operator": "regex", "value": "["]))
    }
}

@Suite("Statistics defaults")
struct StatisticsDefaultsTests {
    @Test func picksPeriodAndTypesLikeTheFrontend() {
        #expect(StatisticsGraphCardView.period(nil, days: 3) == "hour")
        #expect(StatisticsGraphCardView.period("auto", days: 30) == "day")
        #expect(StatisticsGraphCardView.period(nil, days: 365) == "month")
        #expect(StatisticsGraphCardView.period("week", days: 3) == "week")
        #expect(StatisticsGraphCardView.statTypes("mean") == ["mean"])
        #expect(StatisticsGraphCardView.statTypes(nil) == ["change", "state", "sum", "min", "max", "mean"])
    }

    @Test func barsShowChangeAndLinesShowMean() {
        let rows = [HAStatisticPoint(start: .now, mean: 2, sum: 5, change: 1)]
        #expect(StatisticsGraphCardView.primaryType(rows, chartType: "bar", allowed: ["change", "sum", "mean"]) == "change")
        #expect(StatisticsGraphCardView.primaryType(rows, chartType: "line", allowed: ["change", "sum", "mean"]) == "mean")
        #expect(StatisticsGraphCardView.primaryType(rows, chartType: "line", allowed: ["sum"]) == "sum")
    }

    @Test func describesStatisticPeriods() {
        #expect(StatisticCardView.periodText(["calendar": ["period": "month"]], statType: "change") == "Änderung diesen Monat")
        #expect(StatisticCardView.periodText(["calendar": ["period": "day", "offset": -1]], statType: "max") == "Maximum gestern")
    }
}

@Suite("Picture elements layout")
struct PictureElementLayoutTests {
    @Test func readsPercentAndPixelPositions() {
        let size = CGSize(width: 200, height: 100)
        #expect(PictureElementLayout.position(["left": "25%", "top": "50%"], in: size) == CGPoint(x: 50, y: 50))
        #expect(PictureElementLayout.position(["left": "10px", "top": "20px"], in: size) == CGPoint(x: 10, y: 20))
        #expect(PictureElementLayout.position(nil, in: size) == CGPoint(x: 100, y: 50))
    }
}
