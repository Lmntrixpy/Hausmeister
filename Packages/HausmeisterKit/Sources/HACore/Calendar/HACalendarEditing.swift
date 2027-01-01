import Foundation

/// `supported_features` of a calendar.
public struct HACalendarFeatures: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let create = HACalendarFeatures(rawValue: 1)
    public static let delete = HACalendarFeatures(rawValue: 2)
    public static let update = HACalendarFeatures(rawValue: 4)

    public init(_ state: HAEntityState?) {
        self.init(rawValue: state?.isUnavailable == false ? state?.attributes["supported_features"]?.intValue ?? 0 : 0)
    }
}

/// Which events of a series a change applies to.
public enum HARecurrenceRange: String, Sendable {
    case thisEvent = ""
    case thisAndFuture = "THISANDFUTURE"
}

/// The recurrence rules the editor offers (RFC 5545). `init?` returns nil for anything else,
/// which is then kept as it is instead of being simplified.
public struct HARecurrenceRule: Sendable, Equatable, Codable {
    public enum Frequency: String, Sendable, CaseIterable, Codable, Identifiable {
        case daily = "DAILY", weekly = "WEEKLY", monthly = "MONTHLY", yearly = "YEARLY"
        public var id: String { rawValue }

        var component: Calendar.Component {
            switch self {
            case .daily: .day
            case .weekly: .weekOfYear
            case .monthly: .month
            case .yearly: .year
            }
        }
    }

    public enum End: Sendable, Equatable, Codable {
        case never
        case after(Int)
        /// The last day on which the event can take place.
        case on(Date)
    }

    /// RFC 5545 codes in the order of `Calendar`'s weekday numbers (1 = Sunday).
    public static let weekdayCodes = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]

    public var frequency: Frequency
    public var interval: Int
    /// Weekly rules: the weekdays (1 = Sunday). Empty: the weekday of the start.
    public var weekdays: Set<Int>
    public var end: End

    public init(frequency: Frequency, interval: Int = 1, weekdays: Set<Int> = [], end: End = .never) {
        self.frequency = frequency
        self.interval = interval
        self.weekdays = weekdays
        self.end = end
    }

    public init?(_ text: String, timeZone: TimeZone = .current) {
        var frequency: Frequency?
        self.init(frequency: .daily)
        for part in text.replacingOccurrences(of: "RRULE:", with: "").split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard pair.count == 2 else { return nil }
            switch pair[0].uppercased() {
            case "FREQ":
                frequency = Frequency(rawValue: pair[1].uppercased())
            case "INTERVAL":
                guard let value = Int(pair[1]), value > 0 else { return nil }
                interval = value
            case "COUNT":
                guard let value = Int(pair[1]), value > 0 else { return nil }
                end = .after(value)
            case "UNTIL":
                guard let date = Self.until(pair[1], timeZone: timeZone) else { return nil }
                end = .on(date)
            case "BYDAY":
                // "2TU" (second Tuesday) has no control.
                for code in pair[1].split(separator: ",") {
                    guard let index = Self.weekdayCodes.firstIndex(of: code.uppercased()) else { return nil }
                    weekdays.insert(index + 1)
                }
            default:
                return nil
            }
        }
        guard let frequency, weekdays.isEmpty || frequency == .weekly else { return nil }
        self.frequency = frequency
    }

    /// `20270131` or `20270131T180000`, with `Z` in UTC.
    private static func until(_ text: String, timeZone: TimeZone) -> Date? {
        let digits = text.filter(\.isNumber)
        guard digits.count == 8 || digits.count == 14, let number = Int(digits.prefix(8)) else { return nil }
        var parts = DateComponents(year: number / 10000, month: number / 100 % 100, day: number % 100)
        if digits.count == 14, let time = Int(digits.suffix(6)) {
            parts.hour = time / 10000
            parts.minute = time / 100 % 100
            parts.second = time % 100
        }
        return HADay.calendar(text.hasSuffix("Z") ? TimeZone(identifier: "UTC")! : timeZone).date(from: parts)
    }

    /// The rule without `RRULE:`. `UNTIL` has the same type as the event's start: a day, or a
    /// day with the start's time, without a time zone like the start itself.
    public func text(start: Date, isAllDay: Bool, timeZone: TimeZone) -> String {
        var parts = ["FREQ=\(frequency.rawValue)"]
        if interval > 1 { parts.append("INTERVAL=\(interval)") }
        if frequency == .weekly, !weekdays.isEmpty {
            parts.append("BYDAY=" + weekdays.sorted().map { Self.weekdayCodes[$0 - 1] }.joined(separator: ","))
        }
        switch end {
        case .never: break
        case .after(let count): parts.append("COUNT=\(count)")
        case .on(let day):
            let until = HADay.text(day, timeZone: timeZone).replacingOccurrences(of: "-", with: "")
            let time = HACalendarEventDraft.time(start, timeZone: timeZone).replacingOccurrences(of: ":", with: "")
            parts.append("UNTIL=" + until + (isAllDay ? "" : "T" + time))
        }
        return parts.joined(separator: ";")
    }
}

/// An event being created or changed.
public struct HACalendarEventDraft: Sendable, Equatable {
    public var calendar: String
    public var summary = ""
    public var location = ""
    public var description = ""
    public var isAllDay = false
    public var start: Date
    /// All-day events: the last day (Home Assistant stores the day after it).
    public var end: Date
    public var recurrence: HARecurrenceRule?
    /// A rule the editor cannot show; sent back unchanged.
    public private(set) var customRule: String?

    /// A new event: the next full hour on `day`, one hour long.
    public init(calendar: String, now: Date = Date()) {
        self.calendar = calendar
        let hour = Calendar.current.dateInterval(of: .hour, for: now)
        start = hour?.end ?? now
        end = start.addingTimeInterval(3600)
    }

    /// - Parameter timeZone: the server's time zone, in which its rules are meant.
    public init(_ event: HACalendarEvent, timeZone: TimeZone = .current) {
        calendar = event.calendar
        summary = event.summary
        location = event.location ?? ""
        description = event.description ?? ""
        isAllDay = event.isAllDay
        start = event.start
        end = event.isAllDay ? max(event.start, Calendar.current.date(byAdding: .day, value: -1, to: event.end) ?? event.end) : event.end
        if let rule = event.rrule, !rule.isEmpty {
            let zone = event.isAllDay ? .current : timeZone
            recurrence = HARecurrenceRule(rule, timeZone: zone)
            if recurrence == nil { customRule = rule }
            // Only the start's own weekday: follows the start when it is moved.
            if recurrence?.weekdays == [HADay.calendar(zone).component(.weekday, from: event.start)] { recurrence?.weekdays = [] }
        }
    }

    public var isValid: Bool {
        !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && hasValidDates
    }

    public var hasValidDates: Bool {
        isAllDay ? Calendar.current.startOfDay(for: end) >= Calendar.current.startOfDay(for: start) : end > start
    }

    /// Moves the start and keeps the duration.
    public mutating func moveStart(to date: Date) {
        end = date.addingTimeInterval(end.timeIntervalSince(start))
        start = date
    }

    /// The `event` of `calendar/event/create` and `update`. Times are the server's local time
    /// without an offset, so that a series keeps its time of day across daylight saving.
    /// - Parameters:
    ///   - updating: also sends empty texts, which would otherwise keep their old value.
    ///   - withRule: false for a single event of a series, which cannot have a rule.
    func payload(timeZone: TimeZone, updating: Bool, withRule: Bool = true) -> JSONValue {
        var event: [String: JSONValue] = ["summary": .string(summary.trimmingCharacters(in: .whitespacesAndNewlines))]
        if isAllDay {
            let dayAfter = Calendar.current.date(byAdding: .day, value: 1, to: end) ?? end.addingTimeInterval(86400)
            event["dtstart"] = .string(HADay.text(start))
            event["dtend"] = .string(HADay.text(dayAfter))
        } else {
            event["dtstart"] = .string(HADay.text(start, timeZone: timeZone) + "T" + Self.time(start, timeZone: timeZone))
            event["dtend"] = .string(HADay.text(end, timeZone: timeZone) + "T" + Self.time(end, timeZone: timeZone))
        }
        if updating || !location.isEmpty { event["location"] = .string(location) }
        if updating || !description.isEmpty { event["description"] = .string(description) }
        if withRule, let rule = recurrence?.text(start: start, isAllDay: isAllDay, timeZone: isAllDay ? .current : timeZone) ?? customRule {
            event["rrule"] = .string(rule)
        }
        return .object(event)
    }

    static func time(_ date: Date, timeZone: TimeZone) -> String {
        let parts = HADay.calendar(timeZone).dateComponents([.hour, .minute, .second], from: date)
        return String(format: "%02d:%02d:%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
    }
}

extension HACalendarEvent {
    /// One event of a series. Like the frontend: what identifies it is the recurrence id.
    public var isRecurring: Bool { !(recurrenceID ?? "").isEmpty }

    /// Fields that tell Home Assistant which event is meant.
    func reference(_ type: String, range: HARecurrenceRange) -> [String: JSONValue] {
        var command: [String: JSONValue] = ["type": .string(type), "entity_id": .string(calendar), "uid": .string(uid ?? "")]
        if isRecurring {
            command["recurrence_id"] = .string(recurrenceID ?? "")
            command["recurrence_range"] = .string(range.rawValue)
        }
        return command
    }
}

extension HomeAssistantClient {
    /// The server's time zone, in which it stores events.
    public var serverTimeZone: TimeZone { config?.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current }

    public func createCalendarEvent(_ draft: HACalendarEventDraft) async throws {
        _ = try await send(["type": "calendar/event/create", "entity_id": .string(draft.calendar),
                            "event": draft.payload(timeZone: serverTimeZone, updating: false)])
    }

    public func updateCalendarEvent(_ event: HACalendarEvent, to draft: HACalendarEventDraft, range: HARecurrenceRange) async throws {
        var command = event.reference("calendar/event/update", range: range)
        command["event"] = draft.payload(timeZone: serverTimeZone, updating: true, withRule: !event.isRecurring || range == .thisAndFuture)
        _ = try await send(command)
    }

    public func deleteCalendarEvent(_ event: HACalendarEvent, range: HARecurrenceRange) async throws {
        _ = try await send(event.reference("calendar/event/delete", range: range))
    }
}
