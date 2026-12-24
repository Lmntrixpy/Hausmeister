import Foundation
import HACore

/// Visibility conditions of cards, badges and sections
/// (src/panels/lovelace/common/validate-condition.ts).
public indirect enum VisibilityCondition: Sendable, Equatable {
    case state(entity: String?, attribute: String?, states: [String], negated: Bool)
    case numericState(entity: String?, attribute: String?, above: NumericBound?, below: NumericBound?)
    case screen(mediaQuery: String)
    case user(ids: [String])
    case viewColumns(min: Int?, max: Int?)
    case time(after: String?, before: String?, weekdays: [String])
    case and([VisibilityCondition])
    case or([VisibilityCondition])
    case not([VisibilityCondition])
    /// Conditions that need data not available natively (location, sun, zone, template, device …).
    /// They are treated as fulfilled so content is never hidden by mistake.
    case unsupported(String)

    public enum NumericBound: Sendable, Equatable {
        case value(Double)
        /// The bound is another entity's state.
        case entity(String)
    }

    public static func parse(_ list: [JSONValue]) -> [VisibilityCondition] {
        list.compactMap(parse)
    }

    public static func parse(_ json: JSONValue) -> VisibilityCondition? {
        guard json.objectValue != nil else { return nil }
        let entity = json["entity_id"]?.stringValue ?? json["entity"]?.stringValue
        let attribute = json["attribute"]?.stringValue
        func nested() -> [VisibilityCondition] {
            if let list = json["conditions"]?.arrayValue { return parse(list) }
            if let single = json["conditions"].flatMap(parse) { return [single] }
            return []
        }
        func strings(_ value: JSONValue?) -> [String]? {
            if let list = value?.arrayValue { return list.compactMap(\.stringCoerced) }
            return value?.stringCoerced.map { [$0] }
        }
        func bound(_ value: JSONValue?) -> NumericBound? {
            guard let value else { return nil }
            if case .string(let s) = value, Double(s) == nil, s.contains(".") { return .entity(s) }
            return value.doubleValue.map(NumericBound.value)
        }

        switch json["condition"]?.stringValue {
        case "state", nil:
            // `nil`: legacy conditional-card condition `{entity, state | state_not}`.
            if let states = strings(json["state"]) {
                return .state(entity: entity, attribute: attribute, states: states, negated: false)
            }
            if let states = strings(json["state_not"]) {
                return .state(entity: entity, attribute: attribute, states: states, negated: true)
            }
            return json["condition"] == nil ? nil : .unsupported("state")
        case "numeric_state":
            return .numericState(entity: entity, attribute: attribute, above: bound(json["above"]), below: bound(json["below"]))
        case "screen":
            return .screen(mediaQuery: json["media_query"]?.stringValue ?? "")
        case "user":
            return .user(ids: strings(json["users"]) ?? [])
        case "view_columns":
            return .viewColumns(min: json["min"]?.intValue, max: json["max"]?.intValue)
        case "time":
            return .time(after: json["after"]?.stringValue, before: json["before"]?.stringValue, weekdays: strings(json["weekday"] ?? json["weekdays"]) ?? [])
        case "and": return .and(nested())
        case "or": return .or(nested())
        case "not": return .not(nested())
        case let other?: return .unsupported(other)
        }
    }
}

/// Everything a condition can depend on. `state` is a closure so that SwiftUI views can
/// pass a lookup into the observable entity store (reading registers observation).
public struct ConditionContext {
    public var state: (String) -> HAEntityState?
    public var userID: String?
    public var screenWidth: Double
    public var viewColumns: Int?
    /// The card's own entity, used when a state condition omits `entity`.
    public var hostEntity: String?
    public var now: Date
    public var calendar: Calendar

    public init(
        state: @escaping (String) -> HAEntityState?,
        userID: String?,
        screenWidth: Double,
        viewColumns: Int? = nil,
        hostEntity: String? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) {
        self.state = state
        self.userID = userID
        self.screenWidth = screenWidth
        self.viewColumns = viewColumns
        self.hostEntity = hostEntity
        self.now = now
        self.calendar = calendar
    }
}

public extension VisibilityCondition {
    /// All conditions must hold (`checkConditionsMet`).
    static func allMet(_ conditions: [VisibilityCondition], in context: ConditionContext) -> Bool {
        conditions.allSatisfy { $0.isMet(in: context) }
    }

    func isMet(in context: ConditionContext) -> Bool {
        switch self {
        case .state(let entity, let attribute, let states, let negated):
            guard let id = entity ?? context.hostEntity else { return false }
            let current = value(of: id, attribute: attribute, context: context) ?? HAEntityState.unknown
            // Values may themselves be entity ids, whose state is then compared as well.
            var candidates = states
            for value in states where value.contains(".") {
                if let other = context.state(value)?.state { candidates.append(other) }
            }
            return negated ? !candidates.contains(current) : candidates.contains(current)
        case .numericState(let entity, let attribute, let above, let below):
            guard let id = entity ?? context.hostEntity,
                  let raw = value(of: id, attribute: attribute, context: context),
                  !raw.trimmingCharacters(in: .whitespaces).isEmpty,
                  let number = Double(raw)
            else { return false }
            func resolve(_ bound: NumericBound?) -> Double?? {
                switch bound {
                case nil: return .some(nil)
                case .value(let v): return .some(v)
                case .entity(let other): return context.state(other).flatMap { Double($0.state) }.map { .some($0) } ?? .none
                }
            }
            guard let lower = resolve(above), let upper = resolve(below) else { return false }
            return (lower.map { number > $0 } ?? true) && (upper.map { number < $0 } ?? true)
        case .screen(let query):
            return MediaQuery.matches(query, width: context.screenWidth)
        case .user(let ids):
            guard let user = context.userID else { return false }
            return ids.contains(user)
        case .viewColumns(let minimum, let maximum):
            guard let columns = context.viewColumns else { return true }
            return (minimum.map { columns >= $0 } ?? true) && (maximum.map { columns <= $0 } ?? true)
        case .time(let after, let before, let weekdays):
            return TimeWindow.contains(context.now, after: after, before: before, weekdays: weekdays, calendar: context.calendar)
        case .and(let conditions):
            return conditions.allSatisfy { $0.isMet(in: context) }
        case .or(let conditions):
            return conditions.isEmpty || conditions.contains { $0.isMet(in: context) }
        case .not(let conditions):
            return !conditions.contains { $0.isMet(in: context) }
        case .unsupported:
            return true
        }
    }

    private func value(of entityID: String, attribute: String?, context: ConditionContext) -> String? {
        guard let state = context.state(entityID) else { return nil }
        if let attribute { return state.attributes[attribute]?.stringCoerced }
        return state.state
    }

    /// Entity ids referenced by the condition (useful to know what to observe).
    var referencedEntities: [String] {
        switch self {
        case .state(let e, _, let states, _): return (e.map { [$0] } ?? []) + states.filter { $0.contains(".") }
        case .numericState(let e, _, let a, let b):
            var ids = e.map { [$0] } ?? []
            for bound in [a, b] { if case .entity(let id)? = bound { ids.append(id) } }
            return ids
        case .and(let c), .or(let c), .not(let c): return c.flatMap(\.referencedEntities)
        default: return []
        }
    }
}

/// Minimal CSS media query evaluation for width features, which is what the dashboard
/// editor's screen condition generates, e.g. `(min-width: 768px) and (max-width: 1023px)`.
enum MediaQuery {
    static func matches(_ query: String, width: Double) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return true }
        // A comma list means "or".
        return trimmed.split(separator: ",").contains { part in
            part.components(separatedBy: " and ").allSatisfy { feature in
                let cleaned = feature.trimmingCharacters(in: CharacterSet(charactersIn: "() ")).lowercased()
                let pieces = cleaned.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard pieces.count == 2, let value = Double(pieces[1].replacingOccurrences(of: "px", with: "")) else {
                    return true // unknown features (orientation, hover, …) do not hide content
                }
                switch pieces[0] {
                case "min-width": return width >= value
                case "max-width": return width <= value
                default: return true
                }
            }
        }
    }
}

enum TimeWindow {
    static let weekdayKeys = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

    static func contains(_ date: Date, after: String?, before: String?, weekdays: [String], calendar: Calendar) -> Bool {
        let components = calendar.dateComponents([.weekday, .hour, .minute, .second], from: date)
        if !weekdays.isEmpty, let weekday = components.weekday, !weekdays.contains(weekdayKeys[weekday - 1]) {
            return false
        }
        let now = (components.hour ?? 0) * 3600 + (components.minute ?? 0) * 60 + (components.second ?? 0)
        let start = after.flatMap(seconds)
        let end = before.flatMap(seconds)
        switch (start, end) {
        case (nil, nil): return true
        case (let s?, nil): return now >= s
        case (nil, let e?): return now < e
        case (let s?, let e?): return s <= e ? (now >= s && now < e) : (now >= s || now < e) // crosses midnight
        }
    }

    static func seconds(_ text: String) -> Int? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard (2...3).contains(parts.count) else { return nil }
        return parts[0] * 3600 + parts[1] * 60 + (parts.count == 3 ? parts[2] : 0)
    }
}
