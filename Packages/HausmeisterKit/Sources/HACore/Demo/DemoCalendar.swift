import Foundation

/// The family calendar of the demo home: weekly events plus whatever the user adds.
struct DemoCalendar: Codable, Equatable, Sendable {
    struct Event: Codable, Equatable, Sendable {
        var uid: String
        var summary: String
        var location: String?
        var description: String?
        var start: Date
        var length: TimeInterval
        var isAllDay: Bool
        var rule: HARecurrenceRule?
        /// Starts of single events that were deleted or changed on their own.
        var exceptions: Set<Date> = []
    }

    var events: [Event] = []

    private static var calendar: Calendar { HADay.calendar(.current) }

    static func initial(_ language: DemoLanguage, now: Date = Date()) -> DemoCalendar {
        // Weekday (1 = Sunday), start hour (nil = all day), hours, title.
        let plan: [(Int, Double?, Double, String)] = [
            (2, 18, 1.5, "‹Sports|Sport|Sport›"), (3, 9, 1, "‹Team meeting|Teammeeting|Réunion d'équipe›"), (4, 16.5, 1, "‹Piano lesson|Klavierstunde|Cours de piano›"),
            (5, 8, 0.5, "‹Waste collection|Müllabfuhr|Collecte des déchets›"), (6, 19.5, 3, "‹Dinner with friends|Essen mit Freunden|Dîner entre amis›"),
            (7, nil, 24, "‹Garden day|Gartentag|Journée jardin›"), (1, 11, 2, "‹Brunch|Brunch|Brunch›"),
        ]
        // The series started about two months ago.
        let first = calendar.date(byAdding: .day, value: -56, to: calendar.startOfDay(for: now)) ?? now
        return DemoCalendar(events: plan.compactMap { weekday, hour, length, title in
            let offset = (weekday - calendar.component(.weekday, from: first) + 7) % 7
            guard let day = calendar.date(byAdding: .day, value: offset, to: first),
                  let start = calendar.date(byAdding: .minute, value: Int((hour ?? 0) * 60), to: day) else { return nil }
            return Event(uid: "demo-\(weekday)", summary: language.resolve(title), start: start, length: length * 3600,
                         isAllDay: hour == nil, rule: HARecurrenceRule(frequency: .weekly))
        })
    }

    // MARK: Reading

    /// The answer of `GET /api/calendars/<entity_id>`.
    func json(from start: Date, to end: Date) -> [JSONValue] {
        events.flatMap { event in
            Self.occurrences(event, until: end).filter { $0.addingTimeInterval(event.length) > start }.map { begin in
                var json: [String: JSONValue] = ["uid": .string(event.uid), "summary": .string(event.summary)]
                json["location"] = event.location.map(JSONValue.string)
                json["description"] = event.description.map(JSONValue.string)
                if event.isAllDay {
                    let days = max(1, Int((event.length / 86400).rounded()))
                    json["start"] = ["date": .string(HADay.text(begin))]
                    json["end"] = ["date": .string(HADay.text(Self.calendar.date(byAdding: .day, value: days, to: begin) ?? begin))]
                } else {
                    json["start"] = ["dateTime": .string(HADate.format(begin))]
                    json["end"] = ["dateTime": .string(HADate.format(begin.addingTimeInterval(event.length)))]
                }
                if let rule = event.rule {
                    json["rrule"] = .string(rule.text(start: event.start, isAllDay: event.isAllDay, timeZone: .current))
                    json["recurrence_id"] = .string(Self.recurrenceID(begin))
                }
                return .object(json)
            }
        }
    }

    private static func recurrenceID(_ date: Date) -> String {
        HADay.text(date).replacingOccurrences(of: "-", with: "") + "T" + HACalendarEventDraft.time(date, timeZone: .current).replacingOccurrences(of: ":", with: "")
    }

    /// The starts of an event up to `limit`.
    private static func occurrences(_ event: Event, until limit: Date) -> [Date] {
        guard let rule = event.rule else { return event.start < limit ? [event.start] : [] }
        var last = limit
        var count = 2000
        switch rule.end {
        case .never: break
        case .after(let number): count = min(count, number)
        case .on(let day): last = min(limit, calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day)) ?? limit)
        }
        var result: [Date] = []
        var index = 0
        while result.count < count, index < 5000 {
            guard let base = calendar.date(byAdding: rule.frequency.component, value: index * rule.interval, to: event.start) else { break }
            index += 1
            var starts = [base]
            if rule.frequency == .weekly, !rule.weekdays.isEmpty {
                let weekday = calendar.component(.weekday, from: base)
                // Weeks start on Monday, as RFC 5545 has it by default.
                let position = { (day: Int) in (day + 5) % 7 }
                starts = rule.weekdays.sorted { position($0) < position($1) }
                    .compactMap { calendar.date(byAdding: .day, value: position($0) - position(weekday), to: base) }
                    .filter { $0 >= event.start }
            } else if [.monthly, .yearly].contains(rule.frequency), calendar.component(.day, from: base) != calendar.component(.day, from: event.start) {
                // No 31st in this month.
                starts = []
            }
            if let first = starts.first, first >= last { break }
            result += starts.filter { $0 < last }.prefix(count - result.count)
        }
        return result.filter { !event.exceptions.contains($0) }
    }

    // MARK: Editing

    mutating func create(_ json: JSONValue, uid: String = UUID().uuidString) throws {
        events.append(try Self.event(json, uid: uid, old: nil))
    }

    mutating func update(_ message: JSONValue) throws {
        let json = message["event"] ?? [:]
        let (index, begin) = try find(message)
        let old = events[index]
        guard let begin else {
            events[index] = try Self.event(json, uid: old.uid, old: old)
            return
        }
        let following = message["recurrence_range"]?.stringValue == HARecurrenceRange.thisAndFuture.rawValue
        var new = try Self.event(json, uid: UUID().uuidString, old: old)
        if !following { new.rule = nil }
        remove(index, from: begin, following: following)
        events.append(new)
    }

    mutating func delete(_ message: JSONValue) throws {
        let (index, begin) = try find(message)
        guard let begin else {
            events.remove(at: index)
            return
        }
        remove(index, from: begin, following: message["recurrence_range"]?.stringValue == HARecurrenceRange.thisAndFuture.rawValue)
    }

    private mutating func remove(_ index: Int, from begin: Date, following: Bool) {
        if !following {
            events[index].exceptions.insert(begin)
        } else if begin <= events[index].start {
            events.remove(at: index)
        } else {
            events[index].rule?.end = .on(Self.calendar.date(byAdding: .day, value: -1, to: begin) ?? begin)
        }
    }

    /// The event and, for one of a series, its start.
    private func find(_ message: JSONValue) throws -> (Int, Date?) {
        guard let index = events.firstIndex(where: { $0.uid == message["uid"]?.stringValue }) else {
            throw DemoServer.DemoError.notFound("Event not found")
        }
        guard let id = message["recurrence_id"]?.stringValue, !id.isEmpty else { return (index, nil) }
        let digits = id.filter(\.isNumber)
        let day = [digits.prefix(4), digits.dropFirst(4).prefix(2), digits.dropFirst(6).prefix(2)].joined(separator: "-")
        guard let date = Self.date(day + "T" + digits.dropFirst(8)) else { throw DemoServer.DemoError.notFound("Event not found") }
        return (index, date)
    }

    private static func event(_ json: JSONValue, uid: String, old: Event?) throws -> Event {
        guard let summary = json["summary"]?.stringValue, let first = json["dtstart"]?.stringValue, let last = json["dtend"]?.stringValue,
              let start = date(first), let end = date(last), end > start else {
            throw DemoServer.DemoError(code: "invalid_format", message: "Invalid event")
        }
        func text(_ key: String, _ old: String?) -> String? {
            guard let new = json[key]?.stringValue else { return old }
            return new.isEmpty ? nil : new
        }
        return Event(uid: uid, summary: summary, location: text("location", old?.location), description: text("description", old?.description),
                     start: start, length: end.timeIntervalSince(start), isAllDay: !first.contains("T"),
                     rule: json["rrule"]?.stringValue.flatMap { HARecurrenceRule($0) } ?? old?.rule)
    }

    /// `2027-01-05` or `2027-01-05T18:00:00` (with or without colons) in local time.
    private static func date(_ text: String) -> Date? {
        let parts = text.split(separator: "T")
        guard let first = parts.first, let day = HADay.date(String(first)) else { return nil }
        guard parts.count > 1, let time = Int(parts[1].filter(\.isNumber)) else { return day }
        return calendar.date(bySettingHour: time / 10000, minute: time / 100 % 100, second: time % 100, of: day)
    }
}
