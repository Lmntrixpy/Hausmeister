import Foundation
import Testing
@testable import HARendering

@Suite("History time window and date picker spans")
struct HistoryWindowTests {
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
    }

    @Test func presetEndsAtTheGivenTime() {
        let window = HistoryWindow(preset: .week, end: date(10))
        #expect(window.start == date(3))
        #expect(window.statisticPeriod == "hour")
    }

    @Test func chosenSpanPicksAFittingStatisticPeriod() {
        #expect(HistoryWindow(start: date(1, 8), end: date(1, 10)).statisticPeriod == nil)
        #expect(HistoryWindow(start: date(1), end: date(2)).statisticPeriod == "5minute")
        #expect(HistoryWindow(start: date(1), end: date(9)).statisticPeriod == "hour")
        #expect(HistoryWindow(start: date(1), end: date(31)).statisticPeriod == "day")
        #expect(HistoryWindow.statisticPeriod(duration: 500 * 86400) == "month")
    }

    @Test func startAndEndAreOrdered() {
        let window = HistoryWindow(start: date(5), end: date(2))
        #expect(window.start == date(2) && window.end == date(5))
    }

    @Test func wholeDay() {
        let window = HistoryWindow.day(date(4, 15), calendar: calendar, now: date(20))
        #expect(window.start == date(4) && window.end == date(5))
        #expect(window.preset == nil)
    }

    @Test func partOfADay() {
        let window = HistoryWindow.day(date(4), from: DateComponents(hour: 8, minute: 30), to: DateComponents(hour: 12),
                                       calendar: calendar, now: date(20))
        #expect(window.start == date(4, 8, 30) && window.end == date(4, 12))
        // "Bis" before "Von" runs to midnight.
        let late = HistoryWindow.day(date(4), from: DateComponents(hour: 22), to: DateComponents(hour: 2), calendar: calendar, now: date(20))
        #expect(late.end == date(5))
    }

    @Test func todayEndsNow() {
        let window = HistoryWindow.day(date(4), calendar: calendar, now: date(4, 9))
        #expect(window.end == date(4, 9))
    }

    @Test func shiftingKeepsTheSpanAndStopsAtNow() {
        let window = HistoryWindow(start: date(1, 8), end: date(1, 12))
        let earlier = window.shifted(by: -1, now: date(20))
        #expect(earlier.start == date(1, 4) && earlier.end == date(1, 8))
        let later = window.shifted(by: 1, now: date(1, 14))
        #expect(later.end == date(1, 14) && later.duration == 4 * 3600)
    }
}
