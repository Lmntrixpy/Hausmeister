import Foundation

/// `supported_features` of a to-do list.
public struct HATodoFeatures: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let create = HATodoFeatures(rawValue: 1)
    public static let delete = HATodoFeatures(rawValue: 2)
    public static let update = HATodoFeatures(rawValue: 4)
    public static let move = HATodoFeatures(rawValue: 8)
    public static let dueDate = HATodoFeatures(rawValue: 16)
    public static let dueDateTime = HATodoFeatures(rawValue: 32)
    public static let description = HATodoFeatures(rawValue: 64)

    public init(_ state: HAEntityState?) {
        self.init(rawValue: state?.isUnavailable == false ? state?.attributes["supported_features"]?.intValue ?? 0 : 0)
    }

    public var supportsDue: Bool { !isDisjoint(with: [.dueDate, .dueDateTime]) }
}

/// When an item is due: a day, or a day with a time.
public struct HATodoDue: Sendable, Equatable {
    public var date: Date
    public var hasTime: Bool

    public init(date: Date, hasTime: Bool) {
        self.date = date
        self.hasTime = hasTime
    }

    /// `2027-01-05` or `2027-01-05T18:00:00+01:00`.
    public init?(_ text: String, calendar: Calendar = .current) {
        if text.contains("T") {
            guard let date = HADate.parse(text) else { return nil }
            self.init(date: date, hasTime: true)
        } else {
            guard let date = HADay.date(text, timeZone: calendar.timeZone) else { return nil }
            self.init(date: date, hasTime: false)
        }
    }

    /// Past its day, or past its time if it has one.
    public func isOverdue(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        hasTime ? date < now : date < calendar.startOfDay(for: now)
    }
}

/// The editable parts of a to-do item, and the service calls that save them.
public struct HATodoDraft: Sendable, Equatable {
    public var summary: String
    public var description: String
    public var due: HATodoDue?

    public init(summary: String = "", description: String = "", due: HATodoDue? = nil) {
        self.summary = summary
        self.description = description
        self.due = due
    }

    public init(_ item: HATodoItem) {
        self.init(summary: item.summary, description: item.description ?? "", due: item.due.flatMap { HATodoDue($0) })
    }

    private var trimmedSummary: String { summary.trimmingCharacters(in: .whitespacesAndNewlines) }
    public var isValid: Bool { !trimmedSummary.isEmpty }

    /// `todo.add_item`, limited to what the list can store.
    public func addCall(list: String, features: HATodoFeatures) -> HAServiceCall {
        var data: [String: JSONValue] = ["item": .string(trimmedSummary)]
        if features.contains(.description), !description.isEmpty { data["description"] = .string(description) }
        if due != nil, let (key, value) = dueField(features) { data[key] = value }
        return HAServiceCall(domain: "todo", service: "add_item", entityID: list, data: data)
    }

    /// `todo.update_item` with only what changed; nil when nothing did.
    public func updateCall(_ item: HATodoItem, list: String, features: HATodoFeatures) -> HAServiceCall? {
        let old = HATodoDraft(item)
        var data: [String: JSONValue] = [:]
        if trimmedSummary != old.summary { data["rename"] = .string(trimmedSummary) }
        if features.contains(.description), description != old.description {
            data["description"] = description.isEmpty ? .null : .string(description)
        }
        if due != old.due, let (key, value) = dueField(features) { data[key] = value }
        guard !data.isEmpty else { return nil }
        data["item"] = .string(item.uid)
        return HAServiceCall(domain: "todo", service: "update_item", entityID: list, data: data)
    }

    /// `due_date` or `due_datetime`, whichever the list supports; null removes it.
    private func dueField(_ features: HATodoFeatures) -> (String, JSONValue)? {
        guard features.supportsDue else { return nil }
        let withTime = features.contains(.dueDateTime) && (due?.hasTime ?? false || !features.contains(.dueDate))
        let key = withTime ? "due_datetime" : "due_date"
        guard let due else { return (key, .null) }
        return (key, .string(withTime ? HADate.format(due.date) : HADay.text(due.date)))
    }
}

/// Plain days (`2027-01-05`).
enum HADay {
    static func text(_ date: Date, timeZone: TimeZone = .current) -> String {
        let parts = calendar(timeZone).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func date(_ text: String, timeZone: TimeZone = .current) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar(timeZone).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}

extension HomeAssistantClient {
    /// Puts an item behind another one, or first (`todo/item/move`).
    public func moveTodoItem(_ uid: String, after previous: String?, list: String) async throws {
        var command: [String: JSONValue] = ["type": "todo/item/move", "entity_id": .string(list), "uid": .string(uid)]
        if let previous { command["previous_uid"] = .string(previous) }
        _ = try await send(command)
    }
}
