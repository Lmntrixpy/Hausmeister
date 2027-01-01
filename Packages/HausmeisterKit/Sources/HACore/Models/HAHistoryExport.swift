import Foundation

/// History as CSV, like "Download data" of the frontend's history panel: one row per state with
/// `entity_id`, `state` and `last_changed` (UTC). Long-term statistics have their mean as the
/// state, plus the lowest and highest value.
public enum HAHistoryExport {
    public static func csv(entityIDs: [String], history: [String: [HAHistoryPoint]], statistics: [String: [HAStatisticPoint]],
                           start: Date, end: Date) -> String {
        let hasStatistics = entityIDs.contains { !(statistics[$0] ?? []).isEmpty }
        var rows = [["entity_id", "state", "last_changed"] + (hasStatistics ? ["min", "max"] : [])]
        for id in entityIDs {
            for point in statistics[id] ?? [] where point.start <= end {
                guard let value = point.mean ?? point.state ?? point.sum ?? point.change else { continue }
                rows.append([id, number(value), HADate.format(point.start), number(point.min), number(point.max)])
            }
            for point in history[id] ?? [] where point.lastChanged <= end {
                // The first point is the state at the start, which may be much older.
                rows.append([id, point.state, HADate.format(max(point.lastChanged, start))] + (hasStatistics ? ["", ""] : []))
            }
        }
        return rows.map { $0.map(field).joined(separator: ",") + "\n" }.joined()
    }

    /// Quotes fields with a separator, quote or line break (RFC 4180).
    static func field(_ text: String) -> String {
        guard text.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// Always with a decimal point, whatever the device's language.
    private static func number(_ value: Double?) -> String { value.map { JSONValue.number($0).stringCoerced ?? "" } ?? "" }

    /// `history-2026-05-14.csv`, or with both days.
    public static func fileName(start: Date, end: Date, calendar: Calendar = .current) -> String {
        func day(_ date: Date) -> String {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        }
        let last = max(start, end.addingTimeInterval(-1))
        return day(start) == day(last) ? "history-\(day(start)).csv" : "history-\(day(start))_\(day(last)).csv"
    }
}
