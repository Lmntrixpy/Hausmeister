import Foundation

/// The time span of a history view: one of the presets ending at `end` (1 h … 30 days), or
/// a freely chosen start and end from the date picker.
struct HistoryWindow: Equatable, Sendable {
    /// nil for a chosen span.
    var preset: HistoryRange?
    var start: Date
    var end: Date

    init(preset: HistoryRange, end: Date = Date()) {
        self.preset = preset
        self.start = end.addingTimeInterval(-preset.duration)
        self.end = end
    }

    init(start: Date, end: Date) {
        preset = nil
        self.start = min(start, end)
        self.end = max(start, end)
    }

    var duration: TimeInterval { end.timeIntervalSince(start) }

    /// Statistics period for entities with long-term statistics; nil uses the state history,
    /// which is finer for short spans (the presets keep their period).
    var statisticPeriod: String? {
        if let preset { return preset.statisticPeriod }
        return Self.statisticPeriod(duration: duration)
    }

    nonisolated static func statisticPeriod(duration: TimeInterval) -> String? {
        switch duration {
        case ..<(3 * 3600): nil
        case ..<(3 * 86400): "5minute"
        case ..<(14 * 86400): "hour"
        case ..<(400 * 86400): "day"
        default: "month"
        }
    }

    var isNow: Bool { Date().timeIntervalSince(end) < 60 }

    /// One span earlier or later; never past now.
    func shifted(by steps: Int, now: Date = Date()) -> HistoryWindow {
        let offset = duration * Double(steps)
        var end = self.end.addingTimeInterval(offset)
        if end > now { end = now }
        if let preset { return HistoryWindow(preset: preset, end: end) }
        return HistoryWindow(start: end.addingTimeInterval(-duration), end: end)
    }

    /// The whole of one day, optionally narrowed to a time span on it (`to` before `from`
    /// means until midnight).
    static func day(_ day: Date, from: DateComponents? = nil, to: DateComponents? = nil,
                    calendar: Calendar = .current, now: Date = Date()) -> HistoryWindow {
        let startOfDay = calendar.startOfDay(for: day)
        let nextDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) ?? startOfDay.addingTimeInterval(86400)
        let start = from.flatMap { calendar.date(bySettingHour: $0.hour ?? 0, minute: $0.minute ?? 0, second: 0, of: startOfDay) } ?? startOfDay
        var end = to.flatMap { calendar.date(bySettingHour: $0.hour ?? 0, minute: $0.minute ?? 0, second: 0, of: startOfDay) } ?? nextDay
        if end <= start { end = nextDay }
        return HistoryWindow(start: start, end: min(end, now))
    }
}
