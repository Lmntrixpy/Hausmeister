import AppIntents
import HACore
import HADashboard
import SwiftUI
import WidgetKit

// Control Center / lock screen / Action button controls (iOS 18), as the official app's
// Light, Switch, Fan and Cover controls. The configured entity's state comes from the server.

@available(iOS 18.0, *)
nonisolated struct ToggleControlValue: Sendable {
    let entityID: String?
    let name: String
    let isOn: Bool
    let symbolOn: String
    let symbolOff: String
}

@available(iOS 18.0, *)
nonisolated enum ToggleControlLoader {
    static func value(entityID: String?, fallbackName: String, onSymbol: String, offSymbol: String) async -> ToggleControlValue {
        guard let entityID else {
            return ToggleControlValue(entityID: nil, name: fallbackName, isOn: false, symbolOn: onSymbol, symbolOff: offSymbol)
        }
        let target = HAScopedID(entityID)
        let entry = IntentBackend.catalog(for: target).entity(target.id)
        let state = try? await IntentBackend.state(target)
        let name = state?.friendlyName ?? entry?.name ?? target.id
        let icon = entry?.icon
        let symbol = icon.flatMap(EntityIcon.mdi)
        return ToggleControlValue(entityID: entityID, name: name, isOn: IntentActions.isOn(state),
                                  symbolOn: symbol ?? onSymbol, symbolOff: symbol ?? offSymbol)
    }
}

@available(iOS 18.0, *)
struct ToggleControlContent: ControlWidgetTemplate {
    let value: ToggleControlValue

    var body: some ControlWidgetTemplate {
        ControlWidgetToggle(isOn: value.isOn, action: SetSwitchStateIntent(entityID: value.entityID ?? "")) {
            Text(value.name)
        } valueLabel: { isOn in
            Label(isOn ? "Ein" : "Aus", systemImage: isOn ? value.symbolOn : value.symbolOff)
        }
        .disabled(value.entityID == nil)
    }
}

// MARK: - Light

@available(iOS 18.0, *)
struct LightControlConfiguration: nonisolated ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Licht"
    @Parameter(title: "Licht") var entity: LightAppEntity?
}

@available(iOS 18.0, *)
nonisolated struct LightControlProvider: AppIntentControlValueProvider {
    func previewValue(configuration: LightControlConfiguration) -> ToggleControlValue {
        ToggleControlValue(entityID: configuration.entity?.id, name: configuration.entity?.name ?? String(localized: "Licht"),
                           isOn: true, symbolOn: "lightbulb.fill", symbolOff: "lightbulb")
    }

    func currentValue(configuration: LightControlConfiguration) async throws -> ToggleControlValue {
        await ToggleControlLoader.value(entityID: configuration.entity?.id, fallbackName: String(localized: "Licht"),
                                        onSymbol: "lightbulb.fill", offSymbol: "lightbulb")
    }
}

@available(iOS 18.0, *)
struct LightControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "control.light", provider: LightControlProvider()) { value in
            ToggleControlContent(value: value)
        }
        .displayName("Licht")
        .description("Schaltet ein Licht ein und aus.")
        .promptsForUserConfiguration()
    }
}

// MARK: - Switch

@available(iOS 18.0, *)
struct SwitchControlConfiguration: nonisolated ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Schalter"
    @Parameter(title: "Schalter") var entity: SwitchAppEntity?
}

@available(iOS 18.0, *)
nonisolated struct SwitchControlProvider: AppIntentControlValueProvider {
    func previewValue(configuration: SwitchControlConfiguration) -> ToggleControlValue {
        ToggleControlValue(entityID: configuration.entity?.id, name: configuration.entity?.name ?? String(localized: "Schalter"),
                           isOn: true, symbolOn: "power.circle.fill", symbolOff: "power.circle")
    }

    func currentValue(configuration: SwitchControlConfiguration) async throws -> ToggleControlValue {
        await ToggleControlLoader.value(entityID: configuration.entity?.id, fallbackName: String(localized: "Schalter"),
                                        onSymbol: "power.circle.fill", offSymbol: "power.circle")
    }
}

@available(iOS 18.0, *)
struct SwitchControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "control.switch", provider: SwitchControlProvider()) { value in
            ToggleControlContent(value: value)
        }
        .displayName("Schalter")
        .description("Schaltet einen Schalter oder Helfer ein und aus.")
        .promptsForUserConfiguration()
    }
}

// MARK: - Fan

@available(iOS 18.0, *)
struct FanControlConfiguration: nonisolated ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Ventilator"
    @Parameter(title: "Ventilator") var entity: FanAppEntity?
}

@available(iOS 18.0, *)
nonisolated struct FanControlProvider: AppIntentControlValueProvider {
    func previewValue(configuration: FanControlConfiguration) -> ToggleControlValue {
        ToggleControlValue(entityID: configuration.entity?.id, name: configuration.entity?.name ?? String(localized: "Ventilator"),
                           isOn: true, symbolOn: "fan.fill", symbolOff: "fan")
    }

    func currentValue(configuration: FanControlConfiguration) async throws -> ToggleControlValue {
        await ToggleControlLoader.value(entityID: configuration.entity?.id, fallbackName: String(localized: "Ventilator"),
                                        onSymbol: "fan.fill", offSymbol: "fan")
    }
}

@available(iOS 18.0, *)
struct FanControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "control.fan", provider: FanControlProvider()) { value in
            ToggleControlContent(value: value)
        }
        .displayName("Ventilator")
        .description("Schaltet einen Ventilator ein und aus.")
        .promptsForUserConfiguration()
    }
}

// MARK: - Cover

@available(iOS 18.0, *)
struct CoverControlConfiguration: nonisolated ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Abdeckung"
    @Parameter(title: "Abdeckung") var entity: CoverAppEntity?
}

@available(iOS 18.0, *)
nonisolated struct CoverControlProvider: AppIntentControlValueProvider {
    func previewValue(configuration: CoverControlConfiguration) -> ToggleControlValue {
        ToggleControlValue(entityID: configuration.entity?.id, name: configuration.entity?.name ?? String(localized: "Abdeckung"),
                           isOn: false, symbolOn: "blinds.horizontal.open", symbolOff: "blinds.horizontal.closed")
    }

    func currentValue(configuration: CoverControlConfiguration) async throws -> ToggleControlValue {
        await ToggleControlLoader.value(entityID: configuration.entity?.id, fallbackName: String(localized: "Abdeckung"),
                                        onSymbol: "blinds.horizontal.open", offSymbol: "blinds.horizontal.closed")
    }
}

@available(iOS 18.0, *)
struct CoverControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "control.cover", provider: CoverControlProvider()) { value in
            ControlWidgetToggle(isOn: value.isOn, action: SetSwitchStateIntent(entityID: value.entityID ?? "")) {
                Text(value.name)
            } valueLabel: { isOn in
                Label(isOn ? "Offen" : "Geschlossen", systemImage: isOn ? value.symbolOn : value.symbolOff)
            }
            .disabled(value.entityID == nil)
        }
        .displayName("Abdeckung")
        .description("Öffnet und schließt Rollläden, Tore und Ventile.")
        .promptsForUserConfiguration()
    }
}
