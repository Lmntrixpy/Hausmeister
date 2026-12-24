import Foundation

/// Parses the timestamp formats Home Assistant emits, e.g.
/// `2024-05-01T12:34:56.123456+00:00`, `2024-05-01T12:34:56+00:00` and `...Z`.
///
/// `ISO8601DateFormatter` only understands up to millisecond precision, so the
/// fractional part is normalised to three digits before parsing.
public enum HADate {
    // Guarded by `lock`; ISO8601DateFormatter is not Sendable.
    nonisolated(unsafe) private static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    nonisolated(unsafe) private static let withoutFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let lock = NSLock()

    public static func parse(_ string: String) -> Date? {
        let normalized = normalizeFraction(string)
        lock.lock()
        defer { lock.unlock() }
        return withFraction.date(from: normalized) ?? withoutFraction.date(from: normalized)
    }

    /// Formats a date the way the REST history endpoint expects it.
    public static func format(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return withFraction.string(from: date)
    }

    static func normalizeFraction(_ string: String) -> String {
        guard let dot = string.firstIndex(of: ".") else { return string }
        let afterDot = string.index(after: dot)
        var end = afterDot
        while end < string.endIndex, string[end].isNumber { end = string.index(after: end) }
        let digits = string[afterDot..<end]
        guard !digits.isEmpty, digits.count != 3 else { return string }
        let fixed = digits.count > 3 ? String(digits.prefix(3)) : digits.padding(toLength: 3, withPad: "0", startingAt: 0)
        return String(string[..<afterDot]) + fixed + String(string[end...])
    }
}
