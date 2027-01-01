import HACore
import HADashboard
import SwiftUI

// Entity rows of the entities card beyond toggles and buttons, ported from the frontend's
// entity-rows/ and special-rows/ (create-row-element.ts).

/// The row kind `type: x-entity` forces, as the domain it behaves like (`simple` = state only).
enum EntityRowKind {
    static func domain(type: String?, entityID: String) -> String {
        guard let type, type.hasSuffix("-entity") else { return HAEntityID.domain(of: entityID) }
        return String(type.dropLast("-entity".count)).replacingOccurrences(of: "-", with: "_")
    }

    /// Domains whose row is a plain toggle (DOMAIN_TO_ELEMENT_TYPE → toggle plus fan, group, humidifier).
    static let toggleDomains: Set<String> = ToggleResolver.toggleDomains.union(["alert", "remote", "siren", "vacuum", "toggle"]).subtracting(["valve"])
}

// MARK: - Special rows

/// `type: attribute` – one attribute of an entity, with prefix and suffix.
struct AttributeRowView: View {
    @Environment(DashboardContext.self) private var context
    let row: EntityRowConfig

    var body: some View {
        if let entityID = row.entity, let attribute = row.raw["attribute"]?.stringValue {
            let state = context.entities.state(entityID)
            let value = state?.attributes[attribute]
            let text: String = {
                guard let value, value != .null else { return "—" }
                if let format = row.raw["format"]?.stringValue, let raw = value.stringValue, let date = HADate.parse(raw) {
                    return RowFormat.timestamp(date, format: format)
                }
                if let state { return TileStyle.attributeText(attribute, state: state, translations: context.client.translations) ?? value.stringCoerced ?? "—" }
                return value.stringCoerced ?? "—"
            }()
            SimpleRow(icon: EntityIcon.symbol(icon: row.icon, state: state, entityID: entityID),
                      name: context.name(row.raw["name"], entityID: entityID),
                      value: [row.raw["prefix"]?.stringValue, text, row.raw["suffix"]?.stringValue].compactMap { $0 }.joined(separator: " ")) {
                context.perform(.init(kind: .moreInfo(entity: nil)), entity: entityID)
            }
        }
    }
}

/// `type: text` – a static name and text.
struct TextRowView: View {
    let row: EntityRowConfig

    var body: some View {
        SimpleRow(icon: row.icon.map { EntityIcon.symbol(icon: $0, state: nil, entityID: nil) },
                  name: row.name ?? "", value: row.raw["text"]?.stringValue ?? "")
    }
}

/// `type: button` / `call-service` – a named button running its tap action.
struct ActionButtonRowView: View {
    @Environment(DashboardContext.self) private var context
    let row: EntityRowConfig

    var body: some View {
        let action: CardAction = {
            if let tap = row.raw["tap_action"] { return CardAction.parse(tap, fallback: CardAction(kind: .none)) }
            // Legacy `call-service` rows: `service` + `service_data`/`data`.
            if let service = row.raw["service"]?.stringValue ?? row.raw["action"]?.stringValue {
                return CardAction.parse(["action": "perform-action", "perform_action": .string(service),
                                         "data": row.raw["data"] ?? row.raw["service_data"] ?? [:]], fallback: CardAction(kind: .none))
            }
            return CardAction(kind: .none)
        }()
        HStack(spacing: 12) {
            Image(systemName: EntityIcon.symbol(icon: row.icon ?? "mdi:remote", state: nil, entityID: nil))
                .font(.title3).foregroundStyle(.secondary).frame(width: 30)
            Text(row.name ?? "").lineLimit(1)
            Spacer(minLength: 8)
            Button(row.raw["action_name"]?.stringValue ?? String(localized: "Ausführen")) {
                context.perform(action, entity: row.entity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(minHeight: 40)
    }
}

/// Icon, name and a trailing value, shared by the simple special rows.
struct SimpleRow: View {
    let icon: String?
    let name: String
    let value: String
    var onTap: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon ?? "circle.dashed")
                .font(.title3).symbolRenderingMode(.hierarchical).foregroundStyle(.secondary).frame(width: 30)
                .opacity(icon == nil ? 0 : 1)
            Text(name).lineLimit(1)
            Spacer(minLength: 8)
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
        .frame(minHeight: 40)
        .contentShape(Rectangle())
        .onTapGesture { onTap?() }
    }
}

// MARK: - Formatting

enum RowFormat {
    /// `hui-timestamp-display` formats: relative (default), total, date, time, datetime.
    static func timestamp(_ date: Date, format: String?) -> String {
        switch format {
        case "date": date.formatted(date: .long, time: .omitted)
        case "time": date.formatted(date: .omitted, time: .shortened)
        case "datetime": date.formatted(date: .long, time: .shortened)
        case "total":
            Duration.seconds(abs(date.timeIntervalSinceNow)).formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 2))
        default: date.formatted(.relative(presentation: .named))
        }
    }

    static func duration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// `H:MM:SS` from timer attributes.
    static func seconds(_ text: String?) -> Double? {
        guard let parts = text?.split(separator: ":").compactMap({ Double($0) }), parts.count == 3 else { return nil }
        return parts[0] * 3600 + parts[1] * 60 + parts[2]
    }
}

// MARK: - Domain controls

/// Trailing control of an entity row for domains beyond toggle/button/lock.
struct DomainRowControl: View {
    @Environment(DashboardContext.self) private var context
    let row: EntityRowConfig
    let entityID: String
    let domain: String
    let state: HAEntityState

    var body: some View {
        switch domain {
        case "climate", "water_heater": climate
        case "number", "input_number": NumberRowControl(entityID: entityID, state: state)
        case "select", "input_select": select
        case "text", "input_text": TextRowControl(entityID: entityID, state: state)
        case "date", "time", "datetime", "input_datetime": DateTimeRowControl(entityID: entityID, domain: domain, state: state)
        case "timer": timer
        case "valve", "cover": openClose
        case "media_player": media
        case "weather": weather
        case "event": event
        case "sensor" where state.deviceClass == "timestamp" || state.deviceClass == "uptime":
            if let date = HADate.parse(state.state) {
                value(RowFormat.timestamp(date, format: row.raw["format"]?.stringValue ?? (state.deviceClass == "uptime" ? "total" : nil)))
            } else {
                value(context.client.displayState(state))
            }
        default: value(context.client.displayState(state))
        }
    }

    private func value(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).multilineTextAlignment(.trailing).contentTransition(.numericText())
    }

    private func run(_ domain: String, _ service: String, _ data: [String: JSONValue] = [:]) {
        context.run(HAServiceCall(domain: domain, service: service, entityID: entityID, data: data), entity: entityID)
    }

    /// `ha-climate-state`: mode/action with target, current temperature below.
    private var climate: some View {
        let attributes = state.attributes
        let unit = context.client.config?.unitSystem["temperature"] ?? "°C"
        func temp(_ key: String) -> String? { attributes[key]?.doubleValue.map { "\($0.formatted(.number.precision(.fractionLength(0...1)))) \(unit)" } }
        let target: String? = temp("temperature") ?? {
            guard let low = temp("target_temp_low"), let high = temp("target_temp_high") else { return nil }
            return "\(low) – \(high)"
        }()
        let mode = attributes["hvac_action"]?.stringValue.map { context.attributeLabel("hvac_action", value: $0, domain: domain) }
            ?? context.client.displayState(state)
        return VStack(alignment: .trailing, spacing: 1) {
            Text([mode, target].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(.secondary)
            if let current = temp("current_temperature") {
                Text(String(format: String(localized: "Aktuell %@"), current)).font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    private var select: some View {
        let options = state.attributes["options"]?.arrayValue?.compactMap(\.stringValue) ?? []
        return Menu {
            ForEach(options, id: \.self) { option in
                Button {
                    run(domain, "select_option", ["option": .string(option)])
                } label: {
                    if option == state.state { Label(option, systemImage: "checkmark") } else { Text(option) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(context.client.displayState(state)).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
        }
        .disabled(state.isUnavailable)
    }

    private var timer: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let remaining: Double? = {
                switch state.state {
                case "active": HADate.parse(state.attributes["finishes_at"]?.stringValue ?? "").map { $0.timeIntervalSince(timeline.date) }
                case "paused": RowFormat.seconds(state.attributes["remaining"]?.stringValue)
                default: nil
                }
            }()
            value(remaining.map { RowFormat.duration($0) + (state.state == "paused" ? " (\(context.client.displayState(state)))" : "") }
                  ?? context.client.displayState(state))
        }
    }

    private var openClose: some View {
        let isValve = domain == "valve"
        return HStack(spacing: 4) {
            Button { run(domain, isValve ? "open_valve" : "open_cover") } label: { Image(systemName: isValve ? "arrow.up.circle" : "chevron.up") }
                .accessibilityLabel(String(localized: "Öffnen"))
            Button { run(domain, isValve ? "stop_valve" : "stop_cover") } label: { Image(systemName: "stop.fill") }
                .accessibilityLabel(String(localized: "Stopp"))
            Button { run(domain, isValve ? "close_valve" : "close_cover") } label: { Image(systemName: isValve ? "arrow.down.circle" : "chevron.down") }
                .accessibilityLabel(String(localized: "Schließen"))
        }
        .buttonStyle(.bordered).controlSize(.small)
        .disabled(state.isUnavailable)
    }

    private var media: some View {
        let isOff = state.state == "off" || state.state == "standby"
        return HStack(spacing: 4) {
            if isOff {
                Button { run("media_player", "turn_on") } label: { Image(systemName: "power") }
                    .accessibilityLabel(String(localized: "Einschalten"))
            } else {
                Button { run("media_player", "media_play_pause") } label: {
                    Image(systemName: state.state == "playing" ? "pause.fill" : "play.fill")
                }
                .accessibilityLabel(state.state == "playing" ? String(localized: "Pausieren") : String(localized: "Abspielen"))
                if state.state == "playing" {
                    Button { run("media_player", "media_next_track") } label: { Image(systemName: "forward.fill") }
                        .accessibilityLabel(String(localized: "Nächster Titel"))
                }
            }
        }
        .buttonStyle(.bordered).controlSize(.small)
        .disabled(state.isUnavailable)
    }

    private var weather: some View {
        let unit = state.attributes["temperature_unit"]?.stringValue ?? ""
        return HStack(spacing: 6) {
            Image(systemName: EntityIcon.symbol(icon: nil, state: state, entityID: entityID)).symbolRenderingMode(.multicolor)
            if let temperature = state.attributes["temperature"]?.doubleValue {
                Text("\(temperature.formatted(.number.precision(.fractionLength(0...1)))) \(unit)").foregroundStyle(.secondary)
            }
        }
    }

    private var event: some View {
        let type = state.attributes["event_type"]?.stringValue.map { context.attributeLabel("event_type", value: $0, domain: "event") }
        let date = HADate.parse(state.state)
        return VStack(alignment: .trailing, spacing: 1) {
            Text(type ?? "—").foregroundStyle(.secondary)
            if let date { Text(date.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(.tertiary) }
        }
    }
}

/// Number row: slider (mode slider, or auto with at most 256 steps) or a value field.
struct NumberRowControl: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState
    @State private var draft: Double?
    @State private var text = ""

    var body: some View {
        let attributes = state.attributes
        let minimum = attributes["min"]?.doubleValue ?? 0, maximum = attributes["max"]?.doubleValue ?? 100
        let step = attributes["step"]?.doubleValue ?? 1
        let mode = attributes["mode"]?.stringValue ?? "slider"
        let current = Double(state.state)
        let slider = mode == "slider" || (mode == "auto" && (maximum - minimum) / step <= 256)
        let unit = attributes["unit_of_measurement"]?.stringValue
        if slider, maximum > minimum, let current {
            HStack(spacing: 8) {
                Slider(value: Binding(get: { draft ?? current }, set: { draft = $0 }), in: minimum...maximum, step: step) { editing in
                    if !editing, let value = draft { set(value); draft = nil }
                }
                .frame(minWidth: 90, maxWidth: 160)
                Text(draft.map { Self.format($0, step: step) + (unit.map { " \($0)" } ?? "") } ?? context.client.displayState(state))
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).frame(minWidth: 50, alignment: .trailing)
            }
            .disabled(state.isUnavailable)
        } else {
            HStack(spacing: 4) {
                TextField(String(localized: "Wert"), text: $text)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 90)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .onSubmit { if let value = Double(text.replacingOccurrences(of: ",", with: ".")) { set(min(max(value, minimum), maximum)) } }
                if let unit { Text(unit).foregroundStyle(.secondary) }
            }
            .onAppear { text = state.state }
            .onChange(of: state.state) { _, new in text = new }
            .disabled(state.isUnavailable)
        }
    }

    static func format(_ value: Double, step: Double) -> String {
        let digits = step < 1 ? max(0, -Int(log10(step).rounded(.down))) : 0
        return value.formatted(.number.precision(.fractionLength(digits)))
    }

    private func set(_ value: Double) {
        let domain = HAEntityID.domain(of: entityID)
        context.run(HAServiceCall(domain: domain, service: "set_value", entityID: entityID, data: ["value": .number(value)]), entity: entityID)
    }
}

/// Text row: a field (secure for `mode: password`) that sends on submit.
struct TextRowControl: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState
    @State private var text = ""

    var body: some View {
        Group {
            if state.attributes["mode"]?.stringValue == "password" {
                SecureField(String(localized: "Wert"), text: $text)
            } else {
                TextField(String(localized: "Wert"), text: $text)
            }
        }
        .multilineTextAlignment(.trailing)
        .frame(maxWidth: 180)
        .onSubmit {
            let domain = HAEntityID.domain(of: entityID)
            context.run(HAServiceCall(domain: domain, service: "set_value", entityID: entityID, data: ["value": .string(text)]), entity: entityID)
        }
        .onAppear { text = state.isUnavailable ? "" : state.state }
        .onChange(of: state.state) { _, new in text = new }
        .disabled(state.isUnavailable)
    }
}

/// Date, time and date-time rows with the native compact picker.
struct DateTimeRowControl: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let domain: String
    let state: HAEntityState

    var body: some View {
        let (hasDate, hasTime) = Self.parts(domain: domain, state: state)
        let components: DatePickerComponents = hasDate && hasTime ? [.date, .hourAndMinute] : hasDate ? .date : .hourAndMinute
        DatePicker(context.name(nil, entityID: entityID), selection: Binding(get: { current() ?? .now }, set: { send($0, hasDate: hasDate, hasTime: hasTime) }),
                   displayedComponents: components)
            .labelsHidden()
            .disabled(state.isUnavailable)
    }

    /// What the entity stores: a date, a time of day or both.
    static func parts(domain: String, state: HAEntityState) -> (date: Bool, time: Bool) {
        (date: domain == "date" || domain == "datetime" || (domain == "input_datetime" && state.attributes["has_date"]?.boolValue == true),
         time: domain == "time" || domain == "datetime" || (domain == "input_datetime" && state.attributes["has_time"]?.boolValue == true))
    }

    private static let posix = Locale(identifier: "en_US_POSIX")

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = posix
        formatter.dateFormat = format
        return formatter
    }

    /// The state as local date: `YYYY-MM-DD`, `HH:MM:SS`, `YYYY-MM-DD HH:MM:SS` or ISO with offset.
    private func current() -> Date? {
        if domain == "datetime" { return HADate.parse(state.state) }
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd", "HH:mm:ss"] {
            if let date = Self.formatter(format).date(from: state.state) {
                if format == "HH:mm:ss" {
                    let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
                    return Calendar.current.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: parts.second ?? 0, of: .now)
                }
                return date
            }
        }
        return nil
    }

    private func send(_ date: Date, hasDate: Bool, hasTime: Bool) {
        let day = Self.formatter("yyyy-MM-dd").string(from: date), time = Self.formatter("HH:mm:ss").string(from: date)
        let call: HAServiceCall = switch domain {
        case "date": HAServiceCall(domain: "date", service: "set_value", entityID: entityID, data: ["date": .string(day)])
        case "time": HAServiceCall(domain: "time", service: "set_value", entityID: entityID, data: ["time": .string(time)])
        case "datetime": HAServiceCall(domain: "datetime", service: "set_value", entityID: entityID, data: ["datetime": .string(ISO8601DateFormatter().string(from: date))])
        default: HAServiceCall(domain: "input_datetime", service: "set_datetime", entityID: entityID,
                               data: hasDate && hasTime ? ["datetime": .string("\(day) \(time)")] : hasDate ? ["date": .string(day)] : ["time": .string(time)])
        }
        context.run(call, entity: entityID)
    }
}
