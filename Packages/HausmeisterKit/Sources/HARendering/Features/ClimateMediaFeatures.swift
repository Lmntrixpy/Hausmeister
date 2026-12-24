import HACore
import HADashboard
import SwiftUI

// MARK: - Mode features (climate, fan, humidifier, water heater, media, vacuum, select)

/// All `*-modes` / option features: which attribute lists the options, which holds the
/// current value and which service sets it.
struct ModeFeatureSpec {
    let title: String
    let optionsKey: String
    let currentKey: String?
    let configKey: String
    let service: String
    let dataKey: String
    var translationAttribute: String?

    static func spec(for type: String) -> ModeFeatureSpec? {
        switch type {
        case "climate-hvac-modes": ModeFeatureSpec(title: String(localized: "Modus"), optionsKey: "hvac_modes", currentKey: nil, configKey: "hvac_modes", service: "set_hvac_mode", dataKey: "hvac_mode")
        case "climate-fan-modes": ModeFeatureSpec(title: String(localized: "Lüftermodus"), optionsKey: "fan_modes", currentKey: "fan_mode", configKey: "fan_modes", service: "set_fan_mode", dataKey: "fan_mode")
        case "climate-swing-modes": ModeFeatureSpec(title: String(localized: "Schwenkmodus"), optionsKey: "swing_modes", currentKey: "swing_mode", configKey: "swing_modes", service: "set_swing_mode", dataKey: "swing_mode")
        case "climate-swing-horizontal-modes": ModeFeatureSpec(title: String(localized: "Horizontaler Schwenkmodus"), optionsKey: "swing_horizontal_modes", currentKey: "swing_horizontal_mode", configKey: "swing_horizontal_modes", service: "set_swing_horizontal_mode", dataKey: "swing_horizontal_mode")
        case "climate-preset-modes": ModeFeatureSpec(title: String(localized: "Voreinstellung"), optionsKey: "preset_modes", currentKey: "preset_mode", configKey: "preset_modes", service: "set_preset_mode", dataKey: "preset_mode")
        case "fan-preset-modes": ModeFeatureSpec(title: String(localized: "Voreinstellung"), optionsKey: "preset_modes", currentKey: "preset_mode", configKey: "preset_modes", service: "set_preset_mode", dataKey: "preset_mode")
        case "humidifier-modes": ModeFeatureSpec(title: String(localized: "Modus"), optionsKey: "available_modes", currentKey: "mode", configKey: "modes", service: "set_mode", dataKey: "mode")
        case "water-heater-operation-modes": ModeFeatureSpec(title: String(localized: "Betriebsart"), optionsKey: "operation_list", currentKey: nil, configKey: "operation_modes", service: "set_operation_mode", dataKey: "operation_mode")
        case "media-player-source": ModeFeatureSpec(title: String(localized: "Quelle"), optionsKey: "source_list", currentKey: "source", configKey: "sources", service: "select_source", dataKey: "source")
        case "media-player-sound-mode": ModeFeatureSpec(title: String(localized: "Klangmodus"), optionsKey: "sound_mode_list", currentKey: "sound_mode", configKey: "sound_modes", service: "select_sound_mode", dataKey: "sound_mode")
        case "vacuum-fan-speed": ModeFeatureSpec(title: String(localized: "Saugleistung"), optionsKey: "fan_speed_list", currentKey: "fan_speed", configKey: "fan_speeds", service: "set_fan_speed", dataKey: "fan_speed")
        case "select-options": ModeFeatureSpec(title: String(localized: "Option"), optionsKey: "options", currentKey: nil, configKey: "options", service: "select_option", dataKey: "option")
        default: nil
        }
    }
}

struct ModeFeature: View {
    @Environment(DashboardContext.self) private var context
    let type: String
    let spec: ModeFeatureSpec
    let entityID: String
    let state: HAEntityState
    let config: JSONValue
    let tint: Color

    var body: some View {
        let all = state.attributes[spec.optionsKey]?.arrayValue?.compactMap(\.stringValue) ?? []
        let options = FeatureOptions.filtered(all, config[spec.configKey])
        let current = spec.currentKey.map { state.attributes[$0]?.stringValue } ?? state.state
        let usesStateTranslation = spec.currentKey == nil
        let style = config["style"]?.stringValue.map { $0 == "buttons" ? "icons" : $0 }
        FeatureModeSelector(
            title: spec.title, options: options, current: current,
            label: { value in
                if type == "media-player-source" || type == "media-player-sound-mode" { return value }
                if usesStateTranslation, let text = context.client.translations.translatedState(value, domain: state.domain, deviceClass: nil) { return text }
                return context.attributeLabel(spec.currentKey ?? spec.dataKey, value: value, domain: state.domain)
            },
            symbol: { ModeSymbols.symbol(type: type, value: $0) },
            style: style ?? (type == "select-options" || type.hasPrefix("media-player") || type == "vacuum-fan-speed" ? "dropdown" : nil),
            tint: tint
        ) { value in
            context.runFeature(state.domain, spec.service, entityID: entityID, data: [spec.dataKey: .string(value)])
        }
    }
}

enum ModeSymbols {
    static func symbol(type: String, value: String) -> String? {
        switch (type, value) {
        case ("climate-hvac-modes", "off"), ("water-heater-operation-modes", "off"): "power"
        case ("climate-hvac-modes", "heat"), ("water-heater-operation-modes", "electric"): "flame.fill"
        case ("climate-hvac-modes", "cool"): "snowflake"
        case ("climate-hvac-modes", "heat_cool"), ("climate-hvac-modes", "auto"): "thermometer.variable"
        case ("climate-hvac-modes", "dry"): "drop.fill"
        case ("climate-hvac-modes", "fan_only"): "fan.fill"
        case ("water-heater-operation-modes", "eco"), ("climate-preset-modes", "eco"): "leaf.fill"
        case ("water-heater-operation-modes", "heat_pump"): "heat.waves"
        case ("water-heater-operation-modes", "gas"): "flame"
        case ("water-heater-operation-modes", "performance"): "bolt.fill"
        case ("water-heater-operation-modes", "high_demand"): "gauge.with.dots.needle.100percent"
        case ("climate-preset-modes", "away"): "figure.walk.departure"
        case ("climate-preset-modes", "home"): "house.fill"
        case ("climate-preset-modes", "sleep"): "bed.double.fill"
        case ("climate-preset-modes", "boost"): "bolt.fill"
        case ("climate-preset-modes", "comfort"): "sofa.fill"
        default: nil
        }
    }
}

// MARK: - Targets

/// `target-temperature`: stepper (or slider) for climate / water heater, single or range.
struct TargetTemperatureFeature: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState
    let config: JSONValue
    let tint: Color

    var body: some View {
        let unit = state.attributes["temperature_unit"]?.stringValue ?? context.client.config?.unitSystem["temperature"] ?? "°C"
        let step = state.attributes["target_temp_step"]?.doubleValue ?? (unit.contains("F") ? 1 : 0.5)
        let range = (state.attributes["min_temp"]?.doubleValue ?? 7)...max((state.attributes["min_temp"]?.doubleValue ?? 7) + step, state.attributes["max_temp"]?.doubleValue ?? 35)
        let slider = config["style"]?.stringValue == "slider"
        HStack(spacing: 8) {
            if let low = state.attributes["target_temp_low"]?.doubleValue, let high = state.attributes["target_temp_high"]?.doubleValue,
               state.attributes["temperature"]?.doubleValue == nil {
                control(value: low, range: range, step: step, unit: unit, slider: slider) { set(["target_temp_low": .number($0), "target_temp_high": .number(high)]) }
                control(value: high, range: range, step: step, unit: unit, slider: slider) { set(["target_temp_low": .number(low), "target_temp_high": .number($0)]) }
            } else {
                control(value: state.attributes["temperature"]?.doubleValue, range: range, step: step, unit: unit, slider: slider) { set(["temperature": .number($0)]) }
            }
        }
    }

    @ViewBuilder
    private func control(value: Double?, range: ClosedRange<Double>, step: Double, unit: String, slider: Bool, commit: @escaping (Double) -> Void) -> some View {
        if slider {
            BarSlider(value: value ?? range.lowerBound, range: range, step: step, tint: tint, height: FeatureMetrics.height, label: String(localized: "Zieltemperatur"), onCommit: commit)
        } else {
            FeatureStepper(value: value, range: range, step: step, unit: unit, label: String(localized: "Zieltemperatur"), tint: tint, commit: commit)
        }
    }

    private func set(_ data: [String: JSONValue]) {
        context.runFeature(state.domain, "set_temperature", entityID: entityID, data: data)
    }
}

/// `target-humidity`: humidifier or climate target humidity.
struct TargetHumidityFeature: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState
    let config: JSONValue
    let tint: Color

    var body: some View {
        let range = (state.attributes["min_humidity"]?.doubleValue ?? 0)...max(1, state.attributes["max_humidity"]?.doubleValue ?? 100)
        let value = state.attributes[state.domain == "climate" ? "humidity" : "humidity"]?.doubleValue
        let commit: (Double) -> Void = { context.runFeature(state.domain, "set_humidity", entityID: entityID, data: ["humidity": .number($0.rounded())]) }
        if config["style"]?.stringValue == "slider" {
            BarSlider(value: value ?? range.lowerBound, range: range, tint: tint, height: FeatureMetrics.height, label: String(localized: "Zielfeuchtigkeit"), onCommit: commit)
        } else {
            FeatureStepper(value: value, range: range, step: 1, unit: "%", label: String(localized: "Zielfeuchtigkeit"), tint: tint, commit: commit)
        }
    }
}

/// `numeric-input`: `number` / `input_number` as stepper or slider (`set_value`).
struct NumericInputFeature: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState
    let config: JSONValue
    let tint: Color

    var body: some View {
        let minValue = state.attributes["min"]?.doubleValue ?? 0
        let range = minValue...max(minValue + 1, state.attributes["max"]?.doubleValue ?? 100)
        let step = state.attributes["step"]?.doubleValue ?? 1
        let value = Double(state.state)
        let commit: (Double) -> Void = { context.runFeature(state.domain, "set_value", entityID: entityID, data: ["value": .number($0)]) }
        let style = config["style"]?.stringValue ?? (state.attributes["mode"]?.stringValue == "slider" ? "slider" : "buttons")
        if style == "slider" {
            BarSlider(value: value ?? range.lowerBound, range: range, step: step, tint: tint, height: FeatureMetrics.height, label: state.friendlyName, onCommit: commit)
        } else {
            FeatureStepper(value: value, range: range, step: step, unit: state.unitOfMeasurement ?? "", label: state.friendlyName, tint: tint, commit: commit)
        }
    }
}

// MARK: - Media

/// `media-player-playback`: power, previous, play/pause, next (the configured controls).
struct MediaPlaybackFeature: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState
    let config: JSONValue
    let tint: Color

    var body: some View {
        let configured = config["controls"]?.arrayValue?.compactMap(\.stringValue)
        let controls = configured ?? ["power", "media_previous_track", "media_play_pause", "media_next_track"]
        let buttons = MediaPlayerControls.mediaButtons(state, controls: controls.flatMap { $0 == "power" ? ["turn_on", "turn_off"] : [$0] })
        FeatureButtonGroup(buttons: buttons.map { button in
            FeatureButton(id: button.id, symbol: button.symbol, label: button.service) {
                context.run(HAServiceCall(domain: "media_player", service: button.service, entityID: entityID, data: button.data), entity: entityID)
            }
        }, tint: tint)
    }
}

/// `media-player-volume-slider` / `media-player-volume-buttons`.
struct MediaVolumeFeature: View {
    let entityID: String
    let state: HAEntityState
    let config: JSONValue
    let slider: Bool
    let tint: Color

    var body: some View {
        let showMute = config["show_mute_button"]?.boolValue ?? false
        let controls = (slider ? ["volume_set"] : ["volume_buttons"]) + (showMute ? ["volume_mute"] : [])
        VolumeControls(entityID: entityID, volume: MediaPlayerControls.volume(state, controls: controls), tint: tint, height: FeatureMetrics.height)
    }
}
