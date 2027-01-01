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
