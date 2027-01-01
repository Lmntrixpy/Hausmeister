import HACore
import HADashboard
import SwiftUI

/// Command buttons of lock, counter, timer, vacuum, lawn mower, update, toggle and button features.
struct CommandFeature: View {
    @Environment(DashboardContext.self) private var context
    let type: String
    let entityID: String
    let state: HAEntityState
    let config: JSONValue
    let tint: Color
    @State private var confirmOpen = false
    @State private var presets: [Double] = []

    var body: some View {
        Group {
            switch type {
            case "toggle":
                FeatureButtonGroup(buttons: [
                    FeatureButton(id: "off", symbol: "power", label: String(localized: "Ausschalten"), isActive: state.state == "off") { run(state.domain, "turn_off") },
                    FeatureButton(id: "on", symbol: "power.circle.fill", label: String(localized: "Einschalten"), isActive: state.state == "on") { run(state.domain, "turn_on") },
                ], tint: tint)
            case "humidifier-toggle":
                FeatureButtonGroup(buttons: [
                    FeatureButton(id: "off", symbol: "power", label: String(localized: "Ausschalten"), isActive: state.state == "off") { run("humidifier", "turn_off") },
                    FeatureButton(id: "on", symbol: "humidifier.and.droplets.fill", label: String(localized: "Einschalten"), isActive: state.state == "on") { run("humidifier", "turn_on") },
                ], tint: tint)
            case "button":
                let service: (String, String) = switch state.domain {
                case "scene": ("scene", "turn_on")
                default: (state.domain, "press")
                }
                FeatureButtonGroup(buttons: [
                    FeatureButton(id: "press", symbol: nil, label: config["action_name"]?.stringValue ?? defaultButtonLabel) {
                        let data = config["data"]?.objectValue ?? [:]
                        if state.domain == "script" {
                            context.runScript(entityID, data: data)
                        } else {
                            context.runFeature(service.0, service.1, entityID: entityID, data: data)
                        }
                    },
                ], tint: tint)
            case "lock-commands":
                FeatureButtonGroup(buttons: [
                    FeatureButton(id: "lock", symbol: "lock.fill", label: String(localized: "Verriegeln"), isActive: state.state == "locked") { run("lock", "lock") },
                    FeatureButton(id: "unlock", symbol: "lock.open.fill", label: String(localized: "Entriegeln"), isActive: state.state == "unlocked") { run("lock", "unlock") },
                ], tint: tint)
            case "lock-open-door":
                FeatureButtonGroup(buttons: [
                    FeatureButton(id: "open", symbol: nil, label: state.state == "open" ? String(localized: "Tür geöffnet") : String(localized: "Tür öffnen"),
                                  isEnabled: state.state != "open" && state.state != "opening") { confirmOpen = true },
                ], tint: tint)
                .confirmationDialog(String(localized: "Tür wirklich öffnen?"), isPresented: $confirmOpen, titleVisibility: .visible) {
                    Button(String(localized: "Tür öffnen"), role: .destructive) { run("lock", "open") }
                }
            case "counter-actions":
                let actions = config["actions"]?.arrayValue?.compactMap(\.stringValue) ?? ["increment", "reset", "decrement"]
                let value = Double(state.state)
                FeatureButtonGroup(buttons: actions.compactMap { action in
                    switch action {
                    case "increment": FeatureButton(id: action, symbol: "plus", label: String(localized: "Erhöhen"),
                                                    isEnabled: value.map { $0 < (state.attributes["maximum"]?.doubleValue ?? .infinity) } ?? true) { run("counter", "increment") }
                    case "decrement": FeatureButton(id: action, symbol: "minus", label: String(localized: "Verringern"),
                                                    isEnabled: value.map { $0 > (state.attributes["minimum"]?.doubleValue ?? -.infinity) } ?? true) { run("counter", "decrement") }
                    case "reset": FeatureButton(id: action, symbol: "arrow.counterclockwise", label: String(localized: "Zurücksetzen")) { run("counter", "reset") }
                    default: nil
                    }
                }, tint: tint)
            case "timer-actions":
                let actions = config["actions"]?.arrayValue?.compactMap(\.stringValue) ?? ["start", "pause", "cancel", "finish"]
                FeatureButtonGroup(buttons: actions.compactMap { action in
                    switch action {
                    case "start": FeatureButton(id: action, symbol: state.state == "active" ? "arrow.clockwise" : "play.fill",
                                                label: state.state == "active" ? String(localized: "Neu starten") : String(localized: "Starten")) { run("timer", "start") }
                    case "pause": FeatureButton(id: action, symbol: "pause.fill", label: String(localized: "Pausieren"), isEnabled: state.state == "active") { run("timer", "pause") }
                    case "cancel": FeatureButton(id: action, symbol: "stop.fill", label: String(localized: "Abbrechen"), isEnabled: state.state != "idle") { run("timer", "cancel") }
                    case "finish": FeatureButton(id: action, symbol: "flag.checkered", label: String(localized: "Beenden"), isEnabled: state.state != "idle") { run("timer", "finish") }
                    default: nil
                    }
                }, tint: tint)
            case "timer-presets":
                let style = config["style"]?.stringValue ?? "buttons"
                if style == "dropdown" {
                    FeatureModeSelector(title: String(localized: "Vorgaben"), options: presets.map { "\(Int($0))" }, current: nil,
                                        label: { Self.duration(Double($0) ?? 0) }, style: "dropdown", tint: tint) { value in
                        context.runFeature("timer", "start", entityID: entityID, data: ["duration": .number(Double(value) ?? 0)])
                    }
                } else {
                    FeatureButtonGroup(buttons: presets.map { seconds in
                        FeatureButton(id: "\(seconds)", symbol: nil, label: Self.duration(seconds)) {
                            context.runFeature("timer", "start", entityID: entityID, data: ["duration": .number(seconds)])
                        }
                    }, tint: tint)
                }
            case "vacuum-commands":
                let commands = config["commands"]?.arrayValue?.compactMap(\.stringValue) ?? ["start_pause", "stop", "return_home"]
                FeatureButtonGroup(buttons: commands.compactMap(vacuumButton), tint: tint)
            case "lawn-mower-commands":
                let commands = config["commands"]?.arrayValue?.compactMap(\.stringValue) ?? ["start_pause", "dock"]
                FeatureButtonGroup(buttons: commands.compactMap(mowerButton), tint: tint)
            case "update-actions":
                let canSkip = state.state == "on" && state.attributes["in_progress"]?.boolValue != true
                FeatureButtonGroup(buttons: [
                    FeatureButton(id: "skip", symbol: nil, label: String(localized: "Überspringen"), isEnabled: canSkip) { run("update", "skip") },
                    FeatureButton(id: "install", symbol: nil, label: String(localized: "Installieren"), isActive: canSkip, isEnabled: canSkip) {
                        let backup = config["backup"]?.stringValue == "yes" && EntityFeature.supports(state, EntityFeature.Update.backup)
                        context.runFeature("update", "install", entityID: entityID, data: EntityFeature.supports(state, EntityFeature.Update.backup) ? ["backup": .bool(backup)] : [:])
                    },
                ], tint: tint)
            default:
                EmptyView()
            }
        }
        .task(id: type == "timer-presets" ? entityID : nil) {
            guard type == "timer-presets" else { return }
            let options = await context.registryOptions(entityID)
            let values = (options?["timer"]?["presets"]?.arrayValue ?? []).compactMap(\.doubleValue).map { $0.rounded(.down) }.filter { $0 > 0 }
            var seen = Set<Double>()
            presets = values.filter { seen.insert($0).inserted }
        }
    }

    private var defaultButtonLabel: String {
        switch state.domain {
        case "scene": String(localized: "Aktivieren")
        case "script": String(localized: "Ausführen")
        default: String(localized: "Drücken")
        }
    }

    private func run(_ domain: String, _ service: String) { context.runFeature(domain, service, entityID: entityID) }

    private func vacuumButton(_ command: String) -> FeatureButton? {
        let has = { EntityFeature.supports(state, $0) }
        switch command {
        case "start_pause":
            let cleaning = state.state == "cleaning"
            if has(EntityFeature.Vacuum.pause) || has(EntityFeature.Vacuum.start) {
                return FeatureButton(id: command, symbol: cleaning ? "pause.fill" : "play.fill",
                                     label: cleaning ? String(localized: "Pausieren") : String(localized: "Starten")) {
                    run("vacuum", cleaning ? "pause" : "start")
                }
            }
            return nil
        case "stop": return has(EntityFeature.Vacuum.stop) ? FeatureButton(id: command, symbol: "stop.fill", label: String(localized: "Stopp")) { run("vacuum", "stop") } : nil
        case "clean_spot": return has(EntityFeature.Vacuum.cleanSpot) ? FeatureButton(id: command, symbol: "scope", label: String(localized: "Punktreinigung")) { run("vacuum", "clean_spot") } : nil
        case "locate": return has(EntityFeature.Vacuum.locate) ? FeatureButton(id: command, symbol: "location.fill", label: String(localized: "Orten")) { run("vacuum", "locate") } : nil
        case "return_home": return has(EntityFeature.Vacuum.returnHome) ? FeatureButton(id: command, symbol: "house.fill", label: String(localized: "Zur Basis")) { run("vacuum", "return_to_base") } : nil
        default: return nil
        }
    }

    private func mowerButton(_ command: String) -> FeatureButton? {
        let has = { EntityFeature.supports(state, $0) }
        switch command {
        case "start_pause":
            let mowing = state.state == "mowing"
            return FeatureButton(id: command, symbol: mowing ? "pause.fill" : "play.fill",
                                 label: mowing ? String(localized: "Pausieren") : String(localized: "Mähen starten"),
                                 isEnabled: mowing ? has(EntityFeature.LawnMower.pause) : has(EntityFeature.LawnMower.startMowing)) {
                run("lawn_mower", mowing ? "pause" : "start_mowing")
            }
        case "dock": return has(EntityFeature.LawnMower.dock) ? FeatureButton(id: command, symbol: "house.fill", label: String(localized: "Zur Station")) { run("lawn_mower", "dock") } : nil
        default: return nil
        }
    }

    static func duration(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}

/// `alarm-modes`: arm / disarm buttons; asks for the code when the panel needs one.
struct AlarmModesFeature: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState
    let config: JSONValue
    let tint: Color
    @State private var codeFor: String?
    @State private var code = ""

    static let modes: [(mode: String, feature: Int?, service: String, symbol: String)] = [
        ("armed_home", EntityFeature.Alarm.armHome, "alarm_arm_home", "house.fill"),
        ("armed_away", EntityFeature.Alarm.armAway, "alarm_arm_away", "lock.fill"),
        ("armed_night", EntityFeature.Alarm.armNight, "alarm_arm_night", "moon.fill"),
        ("armed_vacation", EntityFeature.Alarm.armVacation, "alarm_arm_vacation", "airplane"),
        ("armed_custom_bypass", EntityFeature.Alarm.armCustomBypass, "alarm_arm_custom_bypass", "shield.lefthalf.filled"),
        ("disarmed", nil, "alarm_disarm", "lock.open.fill"),
    ]

    var body: some View {
        let supported = Self.modes.filter { $0.feature.map { EntityFeature.supports(state, $0) } ?? true }.reversed()
        let configured = config["modes"]?.arrayValue?.compactMap(\.stringValue)
        let shown = supported.filter { configured?.contains($0.mode) ?? true }
        Group {
            if ["triggered", "arming", "pending"].contains(state.state) {
                FeatureButtonGroup(buttons: [
                    FeatureButton(id: "disarm", symbol: nil, label: String(localized: "Deaktivieren")) { request("disarmed") },
                ], tint: tint)
            } else {
                FeatureButtonGroup(buttons: shown.map { mode in
                    FeatureButton(id: mode.mode, symbol: mode.symbol,
                                  label: context.client.translations.translatedState(mode.mode, domain: "alarm_control_panel", deviceClass: nil) ?? mode.mode,
                                  isActive: state.state == mode.mode) { request(mode.mode) }
                }, tint: tint)
            }
        }
        .alert(String(localized: "Code eingeben"), isPresented: Binding(get: { codeFor != nil }, set: { if !$0 { codeFor = nil } })) {
            SecureField(String(localized: "Code"), text: $code)
            #if os(iOS)
                .keyboardType(state.attributes["code_format"]?.stringValue == "number" ? .numberPad : .default)
            #endif
            Button(String(localized: "Abbrechen"), role: .cancel) { code = "" }
            Button(String(localized: "OK")) {
                if let mode = codeFor { send(mode, code: code) }
                code = ""
            }
        }
    }

    private func request(_ mode: String) {
        let needsCode = state.attributes["code_format"]?.stringValue != nil
            && (mode == "disarmed" || state.attributes["code_arm_required"]?.boolValue == true)
        if needsCode { codeFor = mode } else { send(mode, code: nil) }
    }

    private func send(_ mode: String, code: String?) {
        guard let service = Self.modes.first(where: { $0.mode == mode })?.service else { return }
        context.runFeature("alarm_control_panel", service, entityID: entityID, data: code.map { ["code": .string($0)] } ?? [:])
    }
}

/// `date-set`: a native date picker for `date`, `datetime` and `input_datetime` with date.
struct DateSetFeature: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState
    let tint: Color

    var body: some View {
        let current = Self.date(from: state)
        HStack {
            DatePicker(String(localized: "Datum"), selection: Binding(get: { current ?? .now }, set: set), displayedComponents: .date)
                .labelsHidden()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: FeatureMetrics.height)
        .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: FeatureMetrics.cornerRadius, style: .continuous))
    }

    static func date(from state: HAEntityState) -> Date? {
        if state.domain == "datetime" { return try? Date(state.state, strategy: .iso8601) }
        let day = String(state.state.prefix(10))
        return try? Date(day, strategy: Date.ISO8601FormatStyle(timeZone: .current).year().month().day().dateSeparator(.dash))
    }

    private func set(_ date: Date) {
        let day = date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day().dateSeparator(.dash))
        if state.domain == "datetime" {
            // Keep the time of day, change only the date.
            let base = (try? Date(state.state, strategy: .iso8601)) ?? date
            var calendar = Calendar.current
            calendar.timeZone = .current
            let time = calendar.dateComponents([.hour, .minute, .second], from: base)
            let combined = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: date) ?? date
            context.runFeature("datetime", "set_value", entityID: entityID, data: ["datetime": .string(combined.formatted(.iso8601))])
        } else {
            context.runFeature(state.domain, state.domain == "input_datetime" ? "set_datetime" : "set_value", entityID: entityID, data: ["date": .string(day)])
        }
    }
}
