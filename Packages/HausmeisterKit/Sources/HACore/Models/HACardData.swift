import Foundation

/// One long-term statistics row (`recorder/statistics_during_period`).
public struct HAStatisticPoint: Sendable, Equatable {
    public let start: Date
    public let mean: Double?
    public let min: Double?
    public let max: Double?
    public let sum: Double?
    public let state: Double?
    public let change: Double?

    public init(start: Date, mean: Double? = nil, min: Double? = nil, max: Double? = nil, sum: Double? = nil, state: Double? = nil, change: Double? = nil) {
        self.start = start
        self.mean = mean
        self.min = min
        self.max = max
        self.sum = sum
        self.state = state
        self.change = change
    }

    public func value(_ type: String) -> Double? {
        switch type {
        case "mean": mean
        case "min": min
        case "max": max
        case "sum": sum
        case "state": state
        case "change": change
        default: nil
        }
    }

    /// `{statistic_id: [{start: ms, mean, …}]}`
    public static func parse(_ json: JSONValue) -> [String: [HAStatisticPoint]] {
        var result: [String: [HAStatisticPoint]] = [:]
        for (id, rows) in json.objectValue ?? [:] {
            result[id] = (rows.arrayValue ?? []).compactMap { row in
                guard let start = HAStatisticPoint.date(row["start"]) else { return nil }
                return HAStatisticPoint(
                    start: start,
                    mean: row["mean"]?.doubleValue, min: row["min"]?.doubleValue, max: row["max"]?.doubleValue,
                    sum: row["sum"]?.doubleValue, state: row["state"]?.doubleValue, change: row["change"]?.doubleValue
                )
            }
        }
        return result
    }

    /// Timestamps come as milliseconds (newer cores) or ISO strings (older ones).
    static func date(_ value: JSONValue?) -> Date? {
        if let ms = value?.doubleValue { return Date(timeIntervalSince1970: ms / 1000) }
        return value?.stringValue.flatMap(HADate.parse)
    }
}

/// A logbook row (`logbook/get_events`).
public struct HALogbookEntry: Sendable, Equatable, Identifiable {
    public let when: Date
    public let entityID: String?
    public let name: String?
    public let state: String?
    public let message: String?
    public var id: String { "\(when.timeIntervalSince1970)|\(entityID ?? "")|\(state ?? message ?? "")" }

    public static func parse(_ json: JSONValue) -> [HALogbookEntry] {
        (json.arrayValue ?? []).compactMap { row in
            guard let seconds = row["when"]?.doubleValue else { return nil }
            return HALogbookEntry(
                when: Date(timeIntervalSince1970: seconds),
                entityID: row["entity_id"]?.stringValue,
                name: row["name"]?.stringValue,
                state: row["state"]?.stringValue,
                message: row["message"]?.stringValue
            )
        }
        .sorted { $0.when > $1.when }
    }
}

/// An item of a to-do list entity (`todo/item/list`).
public struct HATodoItem: Sendable, Equatable, Identifiable {
    public let uid: String
    public let summary: String
    public let isCompleted: Bool
    public let due: String?
    public let description: String?
    public var id: String { uid }

    public init(uid: String, summary: String, isCompleted: Bool, due: String? = nil, description: String? = nil) {
        self.uid = uid
        self.summary = summary
        self.isCompleted = isCompleted
        self.due = due
        self.description = description
    }

    public static func parse(_ json: JSONValue) -> [HATodoItem] {
        (json["items"]?.arrayValue ?? []).compactMap { item in
            guard let uid = item["uid"]?.stringValue, let summary = item["summary"]?.stringValue else { return nil }
            return HATodoItem(
                uid: uid, summary: summary,
                isCompleted: item["status"]?.stringValue == "completed",
                due: item["due"]?.stringValue, description: item["description"]?.stringValue
            )
        }
    }
}

extension HomeAssistantClient {
    /// Long-term statistics (`recorder/statistics_during_period`), as used by the
    /// statistics-graph card. `period`: 5minute, hour, day, week, month.
    public func statistics(ids: [String], start: Date, end: Date? = nil, period: String, types: [String], units: [String: String] = [:]) async throws -> [String: [HAStatisticPoint]] {
        var command: [String: JSONValue] = [
            "type": "recorder/statistics_during_period",
            "start_time": .string(HADate.format(start)),
            "statistic_ids": .array(ids.map(JSONValue.string)),
            "period": .string(period),
            "types": .array(types.map(JSONValue.string)),
        ]
        if let end { command["end_time"] = .string(HADate.format(end)) }
        if !units.isEmpty { command["units"] = .object(units.mapValues(JSONValue.string)) }
        let json = try await send(command)
        return HAStatisticPoint.parse(json)
    }

    /// One aggregated value for a period (`recorder/statistic_during_period`), as used by
    /// the statistic card. `period` is the card's `period` object (calendar / fixed_period /
    /// rolling_window).
    public func statistic(id: String, period: JSONValue, types: [String]) async throws -> JSONValue {
        var command: [String: JSONValue] = [
            "type": "recorder/statistic_during_period",
            "statistic_id": .string(id),
            "types": .array(types.map(JSONValue.string)),
        ]
        for (key, value) in period.objectValue ?? ["calendar": ["period": "day"]] { command[key] = value }
        return try await send(command)
    }

    /// Logbook entries (`logbook/get_events`).
    public func logbook(entityIDs: [String], start: Date, end: Date = Date()) async throws -> [HALogbookEntry] {
        let json = try await send([
            "type": "logbook/get_events",
            "start_time": .string(HADate.format(start)),
            "end_time": .string(HADate.format(end)),
            "entity_ids": .array(entityIDs.map(JSONValue.string)),
        ])
        return HALogbookEntry.parse(json)
    }

    /// Items of a to-do list (`todo/item/list`).
    public func todoItems(entityID: String) async throws -> [HATodoItem] {
        HATodoItem.parse(try await send(["type": "todo/item/list", "entity_id": .string(entityID)]))
    }
}
