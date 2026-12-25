import Foundation

/// One readable step of an automation or script: a trigger, condition or action. Nested
/// blocks (`choose`, `if`, `repeat`, `and`/`or`/`not`, …) carry their parts as groups.
public struct HAConfigStep: Identifiable, Sendable, Equatable {
    public let id: String
    public let symbol: String
    public let title: String
    public let detail: String?
    public let disabled: Bool
    public let groups: [HAConfigGroup]
}

public struct HAConfigGroup: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let steps: [HAConfigStep]
}

/// Readable form of an automation (`automation/config`) or script (`script/config`).
public struct HAConfigDescription: Sendable, Equatable {
    public var description: String?
    public var mode: String?
    public var triggers: [HAConfigStep] = []
    public var conditions: [HAConfigStep] = []
    public var actions: [HAConfigStep] = []
}

/// Display names for ids in a config.
public struct HAConfigNames: Sendable {
    public var entity: @Sendable (String) -> String
    public var device: @Sendable (String) -> String
    public var area: @Sendable (String) -> String

    public init(entity: @escaping @Sendable (String) -> String = { $0 },
                device: @escaping @Sendable (String) -> String = { $0 },
                area: @escaping @Sendable (String) -> String = { $0 }) {
        self.entity = entity
        self.device = device
        self.area = area
    }
}

/// Turns automation and script configs into readable steps, after the structure the
/// frontend's automation editor uses (src/data/automation.ts, script.ts). Common trigger,
/// condition and action types get a sentence; anything else shows its type and options,
/// and the YAML view always has the full config.
public struct HAConfigDescriber: Sendable {
    let names: HAConfigNames

    public init(names: HAConfigNames = HAConfigNames()) {
        self.names = names
    }

    public func automation(_ config: JSONValue) -> HAConfigDescription {
        HAConfigDescription(
            description: config["description"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 },
            mode: config["mode"]?.stringValue ?? "single",
            triggers: list(config["triggers"] ?? config["trigger"]).enumerated().map { trigger($1, id: "t\($0)") },
            conditions: list(config["conditions"] ?? config["condition"]).enumerated().map { condition($1, id: "c\($0)") },
            actions: actions(config["actions"] ?? config["action"], id: "a")
        )
    }

    public func script(_ config: JSONValue) -> HAConfigDescription {
        HAConfigDescription(
            description: config["description"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 },
            mode: config["mode"]?.stringValue ?? "single",
            actions: actions(config["sequence"], id: "a")
        )
    }

    // MARK: Triggers

    func trigger(_ json: JSONValue, id: String) -> HAConfigStep {
        let type = json["trigger"]?.stringValue ?? json["platform"]?.stringValue ?? ""
        let entities = entityList(json["entity_id"])
        var detail: [String] = []
        if let alias = json["alias"]?.stringValue { detail.append(alias) }
        if let forText = duration(json["for"]) { detail.append(String(localized: "für \(forText)")) }
        let title: String
        let symbol: String
        switch type {
        case "state":
            symbol = "arrow.triangle.2.circlepath"
            let attribute = json["attribute"]?.stringValue
            let subject = attribute.map { String(localized: "\($0) von \(entities)") } ?? entities
            switch (value(json["from"]), value(json["to"])) {
            case let (from?, to?): title = String(localized: "\(subject) wechselt von \(from) zu \(to)")
            case let (nil, to?): title = String(localized: "\(subject) wechselt zu \(to)")
            case let (from?, nil): title = String(localized: "\(subject) wechselt von \(from)")
            default: title = String(localized: "\(subject) ändert sich")
            }
        case "numeric_state":
            symbol = "number"
            title = String(localized: "\(entities) \(threshold(json))")
        case "time":
            symbol = "clock"
            title = String(localized: "Um \(times(json["at"]))")
            if let weekdays = weekdays(json["weekday"]) { detail.append(weekdays) }
        case "time_pattern":
            symbol = "clock.arrow.circlepath"
            let parts = [("hours", String(localized: "Stunden")), ("minutes", String(localized: "Minuten")), ("seconds", String(localized: "Sekunden"))]
                .compactMap { key, label in json[key]?.stringCoerced.map { "\(label) \($0)" } }
            title = String(localized: "Zeitmuster: \(parts.joined(separator: ", "))")
        case "sun":
            symbol = json["event"]?.stringValue == "sunset" ? "sunset" : "sunrise"
            let event = json["event"]?.stringValue == "sunset" ? String(localized: "Sonnenuntergang") : String(localized: "Sonnenaufgang")
            title = String(localized: "Bei \(event)")
            if let offset = json["offset"]?.stringCoerced, offset != "0", offset != "00:00:00" { detail.append(String(localized: "Versatz \(offset)")) }
        case "homeassistant":
            symbol = "house"
            title = json["event"]?.stringValue == "shutdown" ? String(localized: "Wenn Home Assistant beendet wird") : String(localized: "Wenn Home Assistant startet")
        case "event":
            symbol = "bolt"
            title = String(localized: "Ereignis \(json["event_type"]?.stringCoerced ?? "?")")
        case "template":
            symbol = "curlybraces"
            title = String(localized: "Wenn die Vorlage wahr wird")
            if let template = json["value_template"]?.stringValue { detail.append(template) }
        case "zone":
            symbol = "location"
            let zone = names.entity(json["zone"]?.stringValue ?? "")
            title = json["event"]?.stringValue == "leave"
                ? String(localized: "\(entities) verlässt \(zone)") : String(localized: "\(entities) betritt \(zone)")
        case "device":
            symbol = "cpu"
            title = deviceSentence(json)
        case "mqtt":
            symbol = "antenna.radiowaves.left.and.right"
            title = String(localized: "MQTT-Nachricht auf \(json["topic"]?.stringValue ?? "?")")
        case "webhook":
            symbol = "link"
            title = String(localized: "Webhook empfangen")
        case "tag":
            symbol = "tag"
            title = String(localized: "NFC-Tag gescannt")
        case "calendar":
            symbol = "calendar"
            let event = json["event"]?.stringValue == "end" ? String(localized: "Ende") : String(localized: "Beginn")
            title = String(localized: "\(event) eines Termins in \(entities)")
        case "conversation":
            symbol = "text.bubble"
            title = String(localized: "Sprachbefehl: \(list(json["command"]).compactMap(\.stringValue).joined(separator: " / "))")
        default:
            symbol = "bolt.horizontal"
            title = String(localized: "Auslöser „\(type.isEmpty ? "?" : type)“")
        }
        if let triggerID = json["id"]?.stringValue { detail.append(String(localized: "ID \(triggerID)")) }
        return step(id, symbol, title, detail, json)
    }

    // MARK: Conditions

    func condition(_ json: JSONValue, id: String) -> HAConfigStep {
        // Shorthand: a template string as condition.
        if let template = json.stringValue {
            return HAConfigStep(id: id, symbol: "curlybraces", title: String(localized: "Vorlage ist wahr"), detail: template, disabled: false, groups: [])
        }
        let type = json["condition"]?.stringValue ?? ""
        let entities = entityList(json["entity_id"])
        var detail: [String] = []
        if let alias = json["alias"]?.stringValue { detail.append(alias) }
        if let forText = duration(json["for"]) { detail.append(String(localized: "seit \(forText)")) }
        var groups: [HAConfigGroup] = []
        let title: String
        let symbol: String
        switch type {
        case "state":
            symbol = "equal.circle"
            let states = value(json["state"]) ?? "?"
            title = json["attribute"]?.stringValue.map { String(localized: "\($0) von \(entities) ist \(states)") }
                ?? String(localized: "\(entities) ist \(states)")
        case "numeric_state":
            symbol = "number"
            title = String(localized: "\(entities) \(threshold(json))")
        case "time":
            symbol = "clock"
            switch (json["after"].map { times($0) }, json["before"].map { times($0) }) {
            case let (after?, before?): title = String(localized: "Zwischen \(after) und \(before)")
            case let (after?, nil): title = String(localized: "Nach \(after)")
            case let (nil, before?): title = String(localized: "Vor \(before)")
            default: title = String(localized: "Zeit")
            }
            if let weekdays = weekdays(json["weekday"]) { detail.append(weekdays) }
        case "sun":
            symbol = "sun.max"
            let words = [("after", String(localized: "nach")), ("before", String(localized: "vor"))].compactMap { key, word -> String? in
                guard let event = json[key]?.stringValue else { return nil }
                return "\(word) \(event == "sunset" ? String(localized: "Sonnenuntergang") : String(localized: "Sonnenaufgang"))"
            }
            title = words.joined(separator: String(localized: " und ")).capitalizedFirst
        case "template":
            symbol = "curlybraces"
            title = String(localized: "Vorlage ist wahr")
            if let template = json["value_template"]?.stringValue { detail.append(template) }
        case "zone":
            symbol = "location"
            title = String(localized: "\(entities) ist in \(names.entity(json["zone"]?.stringValue ?? ""))")
        case "trigger":
            symbol = "bolt"
            title = String(localized: "Ausgelöst durch \(list(json["id"]).compactMap(\.stringCoerced).joined(separator: ", "))")
        case "device":
            symbol = "cpu"
            title = deviceSentence(json)
        case "and", "or", "not":
            symbol = type == "not" ? "exclamationmark.circle" : "list.bullet.indent"
            title = type == "and" ? String(localized: "Alle Bedingungen erfüllt")
                : type == "or" ? String(localized: "Mindestens eine Bedingung erfüllt")
                : String(localized: "Keine der Bedingungen erfüllt")
            groups = [HAConfigGroup(id: id + "g", title: "", steps: list(json["conditions"]).enumerated().map { condition($1, id: "\(id).\($0)") })]
        default:
            symbol = "checkmark.circle"
            title = String(localized: "Bedingung „\(type.isEmpty ? "?" : type)“")
        }
        return HAConfigStep(id: id, symbol: symbol, title: title, detail: detail.isEmpty ? nil : detail.joined(separator: " · "),
                            disabled: json["enabled"]?.boolValue == false, groups: groups)
    }

    // MARK: Actions

    func actions(_ json: JSONValue?, id: String) -> [HAConfigStep] {
        list(json).enumerated().map { action($1, id: "\(id).\($0)") }
    }

    func action(_ json: JSONValue, id: String) -> HAConfigStep {
        var detail: [String] = []
        var groups: [HAConfigGroup] = []
        let title: String
        let symbol: String
        let service = json["action"]?.stringValue ?? json["service"]?.stringValue
        if let service, json["action"]?.objectValue == nil {
            symbol = "play.circle"
            title = service
            let targets = targetText(json["target"] ?? json["data"] ?? .null, fallback: json["entity_id"])
            if !targets.isEmpty { detail.append(targets) }
            if let data = json["data"]?.objectValue?.filter({ !["entity_id", "device_id", "area_id"].contains($0.key) }), !data.isEmpty {
                detail.append(data.keys.sorted().map { "\($0): \(data[$0]?.stringCoerced ?? "…")" }.joined(separator: ", "))
            }
        } else if let delay = json["delay"] {
            symbol = "hourglass"
            title = String(localized: "Warten: \(duration(delay) ?? delay.stringCoerced ?? "?")")
        } else if let template = json["wait_template"]?.stringValue {
            symbol = "hourglass"
            title = String(localized: "Warten, bis die Vorlage wahr ist")
            detail.append(template)
            if let timeout = duration(json["timeout"]) { detail.append(String(localized: "höchstens \(timeout)")) }
        } else if let triggers = json["wait_for_trigger"] {
            symbol = "hourglass"
            title = String(localized: "Auf Auslöser warten")
            groups = [HAConfigGroup(id: id + "w", title: "", steps: list(triggers).enumerated().map { trigger($1, id: "\(id).w\($0)") })]
            if let timeout = duration(json["timeout"]) { detail.append(String(localized: "höchstens \(timeout)")) }
        } else if let scene = json["scene"]?.stringValue {
            symbol = "theatermasks"
            title = String(localized: "Szene \(names.entity(scene)) aktivieren")
        } else if let event = json["event"]?.stringValue {
            symbol = "bolt"
            title = String(localized: "Ereignis \(event) auslösen")
        } else if json["condition"] != nil {
            return condition(json, id: id)
        } else if let options = json["choose"] {
            symbol = "arrow.triangle.branch"
            title = String(localized: "Auswählen")
            groups = list(options).enumerated().map { index, option in
                HAConfigGroup(id: "\(id).o\(index)", title: String(localized: "Option \(index + 1)"),
                              steps: list(option["conditions"]).enumerated().map { condition($1, id: "\(id).o\(index).c\($0)") }
                                + actions(option["sequence"], id: "\(id).o\(index).s"))
            }
            if let fallback = json["default"] {
                groups.append(HAConfigGroup(id: "\(id).d", title: String(localized: "Sonst"), steps: actions(fallback, id: "\(id).d")))
            }
        } else if let conditions = json["if"] {
            symbol = "arrow.triangle.branch"
            title = String(localized: "Wenn – dann")
            groups = [HAConfigGroup(id: "\(id).if", title: String(localized: "Wenn"), steps: list(conditions).enumerated().map { condition($1, id: "\(id).if\($0)") }),
                      HAConfigGroup(id: "\(id).then", title: String(localized: "Dann"), steps: actions(json["then"], id: "\(id).then"))]
            if let otherwise = json["else"] {
                groups.append(HAConfigGroup(id: "\(id).else", title: String(localized: "Sonst"), steps: actions(otherwise, id: "\(id).else")))
            }
        } else if let repeatJSON = json["repeat"] {
            symbol = "repeat"
            if let count = repeatJSON["count"]?.stringCoerced {
                title = String(localized: "\(count)× wiederholen")
            } else if repeatJSON["for_each"] != nil {
                title = String(localized: "Für jedes Element wiederholen")
            } else if let conditions = repeatJSON["while"] {
                title = String(localized: "Wiederholen, solange")
                groups.append(HAConfigGroup(id: "\(id).while", title: String(localized: "Solange"), steps: list(conditions).enumerated().map { condition($1, id: "\(id).wh\($0)") }))
            } else {
                title = String(localized: "Wiederholen, bis")
                groups.append(HAConfigGroup(id: "\(id).until", title: String(localized: "Bis"), steps: list(repeatJSON["until"]).enumerated().map { condition($1, id: "\(id).un\($0)") }))
            }
            groups.append(HAConfigGroup(id: "\(id).seq", title: String(localized: "Aktionen"), steps: actions(repeatJSON["sequence"], id: "\(id).seq")))
        } else if let parallel = json["parallel"] {
            symbol = "rectangle.split.3x1"
            title = String(localized: "Gleichzeitig ausführen")
            groups = [HAConfigGroup(id: "\(id).p", title: "", steps: list(parallel).enumerated().map { index, item in
                item["sequence"] != nil ? action(item, id: "\(id).p\(index)") : action(item, id: "\(id).p\(index)")
            })]
        } else if let sequence = json["sequence"] {
            symbol = "list.number"
            title = String(localized: "Nacheinander ausführen")
            groups = [HAConfigGroup(id: "\(id).s", title: "", steps: actions(sequence, id: "\(id).s"))]
        } else if json["stop"] != nil {
            symbol = "stop.circle"
            title = String(localized: "Stoppen")
            if let reason = json["stop"]?.stringValue, !reason.isEmpty { detail.append(reason) }
        } else if let variables = json["variables"]?.objectValue {
            symbol = "x.squareroot"
            title = String(localized: "Variablen setzen: \(variables.keys.sorted().joined(separator: ", "))")
        } else if json["device_id"] != nil {
            symbol = "cpu"
            title = deviceSentence(json)
        } else {
            symbol = "questionmark.circle"
            title = String(localized: "Aktion")
        }
        if let alias = json["alias"]?.stringValue { detail.insert(alias, at: 0) }
        if json["continue_on_error"]?.boolValue == true { detail.append(String(localized: "bei Fehler weiter")) }
        return HAConfigStep(id: id, symbol: symbol, title: title, detail: detail.isEmpty ? nil : detail.joined(separator: " · "),
                            disabled: json["enabled"]?.boolValue == false, groups: groups)
    }

    // MARK: Helpers

    private func step(_ id: String, _ symbol: String, _ title: String, _ detail: [String], _ json: JSONValue) -> HAConfigStep {
        HAConfigStep(id: id, symbol: symbol, title: title, detail: detail.isEmpty ? nil : detail.joined(separator: " · "),
                     disabled: json["enabled"]?.boolValue == false, groups: [])
    }

    func list(_ json: JSONValue?) -> [JSONValue] {
        guard let json, json != .null else { return [] }
        return json.arrayValue ?? [json]
    }

    func entityList(_ json: JSONValue?) -> String {
        let ids = list(json).compactMap(\.stringValue)
        return ids.isEmpty ? "?" : ids.map(names.entity).formatted(.list(type: .or))
    }

    func value(_ json: JSONValue?) -> String? {
        guard let json, json != .null else { return nil }
        let values = list(json).compactMap(\.stringCoerced)
        return values.isEmpty ? nil : values.map { "„\($0)“" }.formatted(.list(type: .or))
    }

    func threshold(_ json: JSONValue) -> String {
        let attribute = json["attribute"]?.stringValue.map { String(localized: "(\($0)) ") } ?? ""
        switch (json["above"]?.stringCoerced.map(name), json["below"]?.stringCoerced.map(name)) {
        case let (above?, below?): return attribute + String(localized: "zwischen \(above) und \(below)")
        case let (above?, nil): return attribute + String(localized: "über \(above)")
        case let (nil, below?): return attribute + String(localized: "unter \(below)")
        default: return attribute + String(localized: "ändert sich")
        }
    }

    /// A threshold can also be an entity id.
    private func name(_ value: String) -> String {
        HAEntityID.isValid(value) ? names.entity(value) : value
    }

    func times(_ json: JSONValue?) -> String {
        list(json).compactMap { item -> String? in
            if let text = item.stringValue { return HAEntityID.isValid(text) ? names.entity(text) : String(text.prefix(5)) }
            if let entity = item["entity_id"]?.stringValue { return names.entity(entity) }
            return nil
        }.formatted(.list(type: .or))
    }

    func weekdays(_ json: JSONValue?) -> String? {
        let order = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
        let days = list(json).compactMap(\.stringValue).compactMap { order.firstIndex(of: $0) }
        guard !days.isEmpty else { return nil }
        let symbols = Calendar.current.shortWeekdaySymbols
        // Calendar weekday symbols start with Sunday.
        return days.map { symbols[($0 + 1) % 7] }.joined(separator: ", ")
    }

    /// `for`, `delay`, `timeout`: "00:05:00", seconds, or `{hours, minutes, seconds}`.
    func duration(_ json: JSONValue?) -> String? {
        guard let json, json != .null else { return nil }
        var seconds: Double?
        if let object = json.objectValue {
            let parts: [(String, Double)] = [("days", 86400), ("hours", 3600), ("minutes", 60), ("seconds", 1), ("milliseconds", 0.001)]
            seconds = parts.reduce(0) { sum, part in sum + (object[part.0]?.doubleValue ?? 0) * part.1 }
        } else if let number = json.doubleValue {
            seconds = number
        } else if let text = json.stringValue {
            let components = text.split(separator: ":").compactMap { Double($0) }
            if components.count == 3 { seconds = components[0] * 3600 + components[1] * 60 + components[2] }
            else if components.count == 2 { seconds = components[0] * 3600 + components[1] * 60 }
            else { return text }
        }
        guard let seconds, seconds > 0 else { return nil }
        return Duration.seconds(seconds).formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .abbreviated))
    }

    func targetText(_ json: JSONValue, fallback: JSONValue?) -> String {
        var parts: [String] = []
        let entities = list(json["entity_id"] ?? fallback).compactMap(\.stringValue).filter { $0 != "all" }
        parts += entities.map(names.entity)
        parts += list(json["device_id"]).compactMap(\.stringValue).map(names.device)
        parts += list(json["area_id"]).compactMap(\.stringValue).map(names.area)
        return parts.formatted(.list(type: .and))
    }

    func deviceSentence(_ json: JSONValue) -> String {
        let device = json["device_id"]?.stringValue.map(names.device) ?? "?"
        let type = (json["type"]?.stringValue ?? json["domain"]?.stringValue ?? "").replacingOccurrences(of: "_", with: " ")
        if let entity = json["entity_id"]?.stringValue, HAEntityID.isValid(entity) {
            return "\(device): \(names.entity(entity)) \(type)"
        }
        return "\(device): \(type)"
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
