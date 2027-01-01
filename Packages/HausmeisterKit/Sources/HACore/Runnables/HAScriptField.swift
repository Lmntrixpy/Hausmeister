import Foundation

/// What a script field accepts: the `selector` of the field, as far as the app has a control
/// for it. Everything else is entered as text or JSON (`raw`).
public enum HASelector: Sendable, Equatable {
    public struct Option: Sendable, Equatable, Identifiable {
        public let value: String
        public let label: String
        public var id: String { value }

        public init(value: String, label: String) {
            self.value = value
            self.label = label
        }
    }

    /// One entry of an entity selector's `filter`; an entity has to match all of its parts.
    public struct EntityFilter: Sendable, Equatable {
        public var domains: Set<String> = []
        public var deviceClasses: Set<String> = []
        public var integration: String?

        init(_ json: JSONValue) {
            domains = Set(HASelector.strings(json["domain"]))
            deviceClasses = Set(HASelector.strings(json["device_class"]))
            integration = json["integration"]?.stringValue
        }

        var isEmpty: Bool { domains.isEmpty && deviceClasses.isEmpty && integration == nil }

        func matches(_ state: HAEntityState, platform: String?) -> Bool {
            (domains.isEmpty || domains.contains(state.domain))
                && (deviceClasses.isEmpty || deviceClasses.contains(state.attributes["device_class"]?.stringValue ?? ""))
                && (integration == nil || integration == platform)
        }
    }

    public struct EntityRule: Sendable, Equatable {
        public var filters: [EntityFilter] = []
        public var include: Set<String> = []
        public var exclude: Set<String> = []

        /// `platform`: the integration, nil when it is not known.
        public func matches(_ state: HAEntityState, platform: String?) -> Bool {
            if exclude.contains(state.entityID) { return false }
            if !include.isEmpty, !include.contains(state.entityID) { return false }
            return filters.isEmpty || filters.contains { $0.matches(state, platform: platform) }
        }

        /// The domains all filters are limited to; nil if any domain can match.
        public var domains: Set<String>? {
            guard !filters.isEmpty, filters.allSatisfy({ !$0.domains.isEmpty }) else { return nil }
            return filters.reduce(into: []) { $0.formUnion($1.domains) }
        }
    }

    case text(multiline: Bool, password: Bool)
    case number(min: Double?, max: Double?, step: Double, unit: String?)
    case boolean
    case select(options: [Option], multiple: Bool, custom: Bool)
    case entity(EntityRule, multiple: Bool)
    case area(multiple: Bool)
    case device(multiple: Bool)
    case date, time, dateTime
    case raw

    public static func parse(_ json: JSONValue?) -> HASelector {
        guard let (type, options) = json?.objectValue?.first else { return .raw }
        let multiple = options["multiple"]?.boolValue ?? false
        switch type {
        case "text":
            // A list of texts has no control of its own.
            return multiple ? .raw : .text(multiline: options["multiline"]?.boolValue ?? false, password: options["type"]?.stringValue == "password")
        case "template":
            return .text(multiline: true, password: false)
        case "number":
            let step = options["step"]?.doubleValue ?? 1
            return .number(min: options["min"]?.doubleValue, max: options["max"]?.doubleValue, step: step > 0 ? step : 1,
                           unit: options["unit_of_measurement"]?.stringValue)
        case "boolean":
            return .boolean
        case "select":
            let list = (options["options"]?.arrayValue ?? []).compactMap { item -> Option? in
                if let text = item.stringCoerced { return Option(value: text, label: text) }
                guard let value = item["value"]?.stringCoerced else { return nil }
                return Option(value: value, label: item["label"]?.stringCoerced ?? value)
            }
            return .select(options: list, multiple: multiple, custom: options["custom_value"]?.boolValue ?? false)
        case "entity":
            var rule = EntityRule()
            rule.include = Set(strings(options["include_entities"]))
            rule.exclude = Set(strings(options["exclude_entities"]))
            if let filter = options["filter"], !filter.isNull {
                rule.filters = (filter.arrayValue ?? [filter]).map(EntityFilter.init)
            } else {
                // The older form has the filter next to the other options.
                let legacy = EntityFilter(options)
                if !legacy.isEmpty { rule.filters = [legacy] }
            }
            return .entity(rule, multiple: multiple)
        case "area": return .area(multiple: multiple)
        case "device": return .device(multiple: multiple)
        case "date": return .date
        case "time": return .time
        case "datetime": return .dateTime
        default: return .raw
        }
    }

    static func strings(_ json: JSONValue?) -> [String] {
        if let single = json?.stringValue { return [single] }
        return (json?.arrayValue ?? []).compactMap(\.stringValue)
    }
}

/// An input field of a script (`fields` in `get_services`).
public struct HAScriptField: Sendable, Equatable, Identifiable {
    public let key: String
    public let name: String
    public let description: String?
    public let isRequired: Bool
    public let defaultValue: JSONValue?
    public let example: String?
    public let selector: HASelector
    public var id: String { key }

    init(key: String, json: JSONValue) {
        self.key = key
        name = json["name"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } ?? key
        description = json["description"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        isRequired = json["required"]?.boolValue ?? false
        defaultValue = json["default"].flatMap { $0.isNull ? nil : $0 }
        example = json["example"]?.stringCoerced
        selector = HASelector.parse(json["selector"])
    }

    /// The fields of one script. Sections are flattened. Home Assistant's order is lost when
    /// its JSON is read, so required fields come first, then by name.
    public static func parse(_ fields: JSONValue?) -> [HAScriptField] {
        (fields?.objectValue ?? [:]).flatMap { key, json -> [HAScriptField] in
            json["fields"]?.objectValue == nil ? [HAScriptField(key: key, json: json)] : parse(json["fields"])
        }
        .sorted {
            if $0.isRequired != $1.isRequired { return $0.isRequired }
            return ($0.name.lowercased(), $0.key) < ($1.name.lowercased(), $1.key)
        }
    }

    /// Scripts (object ids) with their fields, from `get_services`. Scripts without fields are left out.
    static func scripts(in services: JSONValue) -> [String: [HAScriptField]] {
        (services["script"]?.objectValue ?? [:])
            .filter { !["turn_on", "turn_off", "toggle", "reload"].contains($0.key) }
            .mapValues { parse($0["fields"]) }
            .filter { !$0.value.isEmpty }
    }

    /// What the form starts with: the default, and "off" for a required switch.
    public var initialValue: JSONValue? {
        if let defaultValue { return defaultValue }
        if selector == .boolean, isRequired { return false }
        return nil
    }

    /// The value to send; nil when nothing was entered.
    func submitted(_ value: JSONValue?) -> JSONValue? {
        guard let value, !value.isNull else { return nil }
        if let text = value.stringValue, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
        if value.arrayValue?.isEmpty == true { return nil }
        if let text = value.stringValue {
            if selector == .raw { return Self.json(text) }
            // Numbers are typed as text; "2,5" is fine too. Anything else stays and is not accepted.
            if case .number = selector, let number = Double(text.replacingOccurrences(of: ",", with: ".")) { return .number(number) }
        }
        return value
    }

    /// Whether the value is one the field accepts. Nothing entered is fine unless required.
    func accepts(_ value: JSONValue?) -> Bool {
        guard let value = submitted(value) else { return !isRequired }
        if case .number(let min, let max, _, _) = selector {
            guard let number = value.doubleValue else { return false }
            return number >= min ?? -.infinity && number <= max ?? .infinity
        }
        return true
    }

    /// A value typed or spoken as text (Shortcuts); nil when it does not fit the field.
    public func value(from text: String) -> JSONValue? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let value: JSONValue?
        switch selector {
        case .number:
            value = .string(text)
        case .boolean:
            switch text.lowercased() {
            case "ja", "oui", "1": value = true
            case "nein", "non", "0": value = false
            default: value = JSONValue.string(text).boolValue.map(JSONValue.bool)
            }
        case .select(let options, let multiple, let custom):
            func option(_ text: String) -> String? {
                options.first { $0.value == text }?.value
                    ?? options.first { $0.label.localizedCaseInsensitiveCompare(text) == .orderedSame }?.value
                    ?? (custom ? text : nil)
            }
            value = multiple ? Self.list(text).map { $0.compactMap(option) }.map(Self.array) : option(text).map(JSONValue.string)
        case .entity(_, let multiple):
            let ids = (Self.list(text) ?? []).filter(HAEntityID.isValid)
            value = multiple ? Self.array(ids) : ids.first.map(JSONValue.string)
        case .area(let multiple), .device(let multiple):
            value = multiple ? Self.list(text).map(Self.array) : .string(text)
        case .text, .date, .time, .dateTime, .raw:
            value = .string(text)
        }
        guard let value, let result = submitted(value), accepts(result) else { return nil }
        return result
    }

    private static func list(_ text: String) -> [String]? {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func array(_ texts: [String]) -> JSONValue { .array(texts.map(JSONValue.string)) }

    /// JSON as such, any other text as text.
    private static func json(_ text: String) -> JSONValue { (try? JSONValue.parse(text)) ?? .string(text) }
}

/// The filled-in fields of a script.
public struct HAScriptInput: Sendable, Equatable {
    public let fields: [HAScriptField]
    public var values: [String: JSONValue]

    public init(fields: [HAScriptField], values: [String: JSONValue] = [:]) {
        self.fields = fields
        self.values = Dictionary(uniqueKeysWithValues: fields.compactMap { field in field.initialValue.map { (field.key, $0) } })
            .merging(values) { _, given in given }
    }

    /// Fields that are missing or hold a value they do not accept.
    public var invalid: [HAScriptField] { fields.filter { !$0.accepts(values[$0.key]) } }

    /// The script's variables. Fields without a value are left out, so the script can tell.
    /// Values for unknown names stay: a script can use variables it has no field for.
    public var variables: [String: JSONValue] {
        var result = values
        for field in fields { result[field.key] = field.submitted(values[field.key]) }
        return result
    }
}

extension HARunnableKind {
    /// Runs a script with variables. `script.turn_on` returns at once; calling the script's own
    /// action like the frontend would wait until the script has finished.
    public static func runScript(_ entityID: String, variables: [String: JSONValue]) -> HAServiceCall {
        var call = HARunnableKind.script.runCall(entityID)
        if !variables.isEmpty { call.data["variables"] = .object(variables) }
        return call
    }
}

extension HARESTClient {
    /// The fields of a script (`GET /api/services`), for Shortcuts without a live connection.
    public func scriptFields(entityID: String) async throws -> [HAScriptField] {
        let domains = try await request("api/services").arrayValue ?? []
        let scripts = domains.first { $0["domain"]?.stringValue == "script" }?["services"]
        return HAScriptField.parse(scripts?[HAEntityID.objectID(of: entityID)]?["fields"])
    }
}
