import AppIntents
import Foundation
import HACore
import HADashboard

nonisolated enum OnOffAction: String, AppEnum {
    case toggle, on, off

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Schaltvorgang"
    static let caseDisplayRepresentations: [OnOffAction: DisplayRepresentation] = [
        .toggle: "Umschalten",
        .on: "Einschalten",
        .off: "Ausschalten",
    ]
}

/// Switches an entity on, off or over (official app: "Turn On/Off").
struct SwitchEntityIntent: nonisolated AppIntent {
    static let title: LocalizedStringResource = "Gerät schalten"
    static let description = IntentDescription("Schaltet ein Gerät in Home Assistant ein, aus oder um.")

    @Parameter(title: "Gerät") var entity: SwitchableAppEntity
    @Parameter(title: "Schaltvorgang", default: .toggle) var action: OnOffAction

    static var parameterSummary: some ParameterSummary { Summary("\(\.$action) \(\.$entity)") }

    init() {}

    init(entityID: String, action: OnOffAction = .toggle) {
        entity = SwitchableAppEntity(id: entityID, name: entityID, icon: nil, area: nil)
        self.action = action
    }

    func perform() async throws -> some IntentResult {
        let target = entity.target
        let call: HAServiceCall
        switch action {
        case .on: call = IntentActions.turn(target.id, on: true)
        case .off: call = IntentActions.turn(target.id, on: false)
        case .toggle:
            let state = try await IntentBackend.state(target)
            call = IntentActions.toggle(target.id, currentState: state.state)
        }
        try await IntentBackend.call(call, for: target)
        return .result()
    }
}

/// Sets a switch-like entity to a target state; the action of toggle controls.
struct SetSwitchStateIntent: nonisolated SetValueIntent {
    static let title: LocalizedStringResource = "Gerät ein- oder ausschalten"
    static let isDiscoverable = false

    /// `HAScopedID`: entity and home.
    @Parameter(title: "Entität") var entityID: String
    @Parameter(title: "Eingeschaltet") var value: Bool

    init() {}

    init(entityID: String) {
        self.entityID = entityID
    }

    func perform() async throws -> some IntentResult {
        let target = HAScopedID(entityID)
        try await IntentBackend.call(IntentActions.turn(target.id, on: value), for: target)
        return .result()
    }
}

struct SetBrightnessIntent: nonisolated AppIntent {
    static let title: LocalizedStringResource = "Helligkeit einstellen"
    static let description = IntentDescription("Stellt die Helligkeit eines Lichts ein. 0 % schaltet es aus.")

    @Parameter(title: "Licht") var light: LightAppEntity
    @Parameter(title: "Helligkeit", default: 50, inclusiveRange: (0, 100)) var brightness: Int

    static var parameterSummary: some ParameterSummary { Summary("\(\.$light) auf \(\.$brightness) % setzen") }

    func perform() async throws -> some IntentResult {
        try await IntentBackend.call(IntentActions.brightness(light.target.id, percent: brightness), for: light.target)
        return .result()
    }
}

struct SetTemperatureIntent: nonisolated AppIntent {
    static let title: LocalizedStringResource = "Temperatur einstellen"
    static let description = IntentDescription("Stellt die Zieltemperatur eines Thermostats ein.")

    @Parameter(title: "Thermostat") var thermostat: ClimateAppEntity
    @Parameter(title: "Temperatur", default: 21) var temperature: Double

    static var parameterSummary: some ParameterSummary { Summary("\(\.$thermostat) auf \(\.$temperature)° setzen") }

    func perform() async throws -> some IntentResult {
        try await IntentBackend.call(IntentActions.temperature(thermostat.target.id, value: temperature), for: thermostat.target)
        return .result()
    }
}

nonisolated enum CoverActionEnum: String, AppEnum {
    case open, close, stop

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Bewegung"
    static let caseDisplayRepresentations: [CoverActionEnum: DisplayRepresentation] = [
        .open: "Öffnen", .close: "Schließen", .stop: "Anhalten",
    ]
}

struct CoverIntent: nonisolated AppIntent {
    static let title: LocalizedStringResource = "Abdeckung bewegen"
    static let description = IntentDescription("Öffnet, schließt oder stoppt Rollläden, Tore und Ventile.")

    @Parameter(title: "Abdeckung") var cover: CoverAppEntity
    @Parameter(title: "Bewegung", default: .open) var action: CoverActionEnum

    static var parameterSummary: some ParameterSummary { Summary("\(\.$cover): \(\.$action)") }

    func perform() async throws -> some IntentResult {
        let mapped = IntentActions.CoverAction(rawValue: action.rawValue) ?? .stop
        try await IntentBackend.call(IntentActions.cover(cover.target.id, mapped), for: cover.target)
        return .result()
    }
}

nonisolated enum LockActionEnum: String, AppEnum {
    case lock, unlock, open

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Schlossaktion"
    static let caseDisplayRepresentations: [LockActionEnum: DisplayRepresentation] = [
        .lock: "Verriegeln", .unlock: "Entriegeln", .open: "Öffnen",
    ]
}

struct LockIntent: nonisolated AppIntent {
    static let title: LocalizedStringResource = "Schloss bedienen"
    static let description = IntentDescription("Verriegelt, entriegelt oder öffnet ein Schloss.")

    @Parameter(title: "Schloss") var lock: LockAppEntity
    @Parameter(title: "Schlossaktion", default: .lock) var action: LockActionEnum

    static var parameterSummary: some ParameterSummary { Summary("\(\.$lock): \(\.$action)") }

    func perform() async throws -> some IntentResult {
        let mapped = IntentActions.LockAction(rawValue: action.rawValue) ?? .lock
        try await IntentBackend.call(IntentActions.lock(lock.target.id, mapped), for: lock.target)
        return .result()
    }
}

/// Runs a script, activates a scene, triggers an automation or presses a button.
struct RunEntityIntent: nonisolated AppIntent {
    static let title: LocalizedStringResource = "Skript, Szene oder Automation ausführen"
    static let description = IntentDescription("Führt ein Skript aus, aktiviert eine Szene, löst die Aktionen einer Automation aus oder drückt eine Taste.")

    @Parameter(title: "Ausführen") var target: RunnableAppEntity

    static var parameterSummary: some ParameterSummary { Summary("\(\.$target) ausführen") }

    init() {}

    init(entityID: String) {
        target = RunnableAppEntity(id: entityID, name: entityID, icon: nil, area: nil)
    }

    func perform() async throws -> some IntentResult {
        try await IntentBackend.call(IntentActions.run(target.target.id), for: target.target)
        return .result()
    }
}

/// Runs a script that has input fields. Values can be given as JSON; required ones that are
/// missing are asked for one after the other.
struct RunScriptIntent: nonisolated AppIntent {
    static let title: LocalizedStringResource = "Skript mit Eingaben ausführen"
    static let description = IntentDescription("Führt ein Skript mit Werten für seine Eingabefelder aus. Fehlende Pflichtfelder werden abgefragt.")

    @Parameter(title: "Skript") var script: ScriptAppEntity
    @Parameter(title: "Eingaben (JSON)", description: "Werte nach Feldname, z. B. {\"message\": \"Hallo\"}. Leer lassen, um gefragt zu werden.",
               inputOptions: .init(multiline: true)) var data: String?
    /// Only used to ask for missing fields; not part of the summary.
    @Parameter(title: "Wert") var answer: String?

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$script) mit Eingaben ausführen") {
            \.$data
        }
    }

    func perform() async throws -> some IntentResult {
        let target = script.target
        let values: [String: JSONValue]
        do { values = try IntentActions.object(from: data) } catch { throw IntentError.invalidJSON }
        let session = try await IntentBackend.session(for: target)
        let fields = try await IntentBackend.mapErrors { try await session.rest.scriptFields(entityID: target.id) }
        var input = HAScriptInput(fields: fields, values: values)
        for field in input.invalid {
            input.values[field.key] = try await ask(for: field, target: target, session: session)
        }
        try await IntentBackend.call(HARunnableKind.runScript(target.id, variables: input.variables), session: session)
        return .result()
    }

    /// Offers the possible values where the app knows them, otherwise asks for text.
    private func ask(for field: HAScriptField, target: HAScopedID, session: HAExtensionSession) async throws -> JSONValue {
        let options = await Self.options(for: field, target: target, session: session)
        if !options.isEmpty {
            let choice = try await $answer.requestDisambiguation(among: options.map(\.label), dialog: "\(field.name)")
            guard let option = options.first(where: { $0.label == choice }), let value = field.value(from: option.value) else {
                throw IntentError.invalidField(field.name)
            }
            return value
        }
        let text = try await $answer.requestValue("\(field.name)")
        guard let value = field.value(from: text) else {
            throw IntentError.invalidField(field.name)
        }
        return value
    }

    private static func options(for field: HAScriptField, target: HAScopedID, session: HAExtensionSession) async -> [HASelector.Option] {
        switch field.selector {
        case .boolean:
            return [.init(value: "true", label: String(localized: "Ja")), .init(value: "false", label: String(localized: "Nein"))]
        case .select(let options, _, custom: false):
            return unique(options)
        case .entity(let rule, _):
            // Domains only: the catalogue knows neither device classes nor integrations.
            return unique(IntentBackend.catalog(for: target).entities(domains: rule.domains)
                .filter { !rule.exclude.contains($0.id) && (rule.include.isEmpty || rule.include.contains($0.id)) }
                .map { .init(value: $0.id, label: $0.name) })
        case .area:
            // There is no REST endpoint for areas, but a template knows them.
            let template = "[{% for a in areas() %}{{ [a, area_name(a)] | to_json }}{% if not loop.last %},{% endif %}{% endfor %}]"
            guard let text = try? await session.rest.renderTemplate(template), let areas = try? JSONValue.parse(text).arrayValue else { return [] }
            return unique(areas.compactMap { area in
                guard let id = area[0]?.stringValue else { return nil }
                return .init(value: id, label: area[1]?.stringValue ?? id)
            })
        default:
            return []
        }
    }

    /// The answer is a label, so equal labels get their value added.
    private static func unique(_ options: [HASelector.Option]) -> [HASelector.Option] {
        let counts = Dictionary(grouping: options, by: \.label).mapValues(\.count)
        return options.map { counts[$0.label] == 1 ? $0 : .init(value: $0.value, label: "\($0.label) (\($0.value))") }
    }
}
