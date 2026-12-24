import HACore
import HADashboard
import SwiftUI

/// Square tinted control button (Mushroom `mushroom-button`).
struct ControlButton: View {
    let symbol: String
    var tint: Color = .secondary
    var isActive = false
    var height: CGFloat = 42
    var label: String = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
                .foregroundStyle(isActive ? tint : .primary)
                .background((isActive ? tint : Color.secondary).opacity(isActive ? 0.22 : 0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(label.isEmpty ? symbol : label)
    }
}

/// Slight scale on press for custom buttons.
struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

/// A row of service buttons for the card's entity.
struct ServiceButtonRow: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let domain: String
    let buttons: [EntityControlButton]
    var tint: Color = .accentColor
    var height: CGFloat = 42

    var body: some View {
        HStack(spacing: 8) {
            ForEach(buttons) { button in
                ControlButton(symbol: button.symbol, tint: tint, height: height, label: button.service) {
                    context.run(HAServiceCall(domain: domain, service: button.service, entityID: entityID, data: button.data), entity: entityID)
                }
            }
        }
    }
}

/// Media volume: slider and/or mute / step buttons.
struct VolumeControls: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let volume: MediaPlayerControls.Volume
    var tint: Color = .accentColor
    var height: CGFloat = 42

    var body: some View {
        HStack(spacing: 8) {
            if volume.showSlider {
                BarSlider(value: (volume.level ?? 0) * 100, tint: tint, height: height, label: String(localized: "Lautstärke")) { value in
                    run("volume_set", ["volume_level": .number(value / 100)])
                }
            }
            if volume.showMute {
                ControlButton(symbol: volume.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", tint: tint, isActive: volume.isMuted, height: height, label: String(localized: "Stumm")) {
                    run("volume_mute", ["is_volume_muted": .bool(!volume.isMuted)])
                }
                .frame(maxWidth: volume.showSlider ? height : .infinity)
            }
            if volume.showButtons {
                ControlButton(symbol: "speaker.minus.fill", height: height, label: String(localized: "Leiser")) { run("volume_down", [:]) }
                    .frame(maxWidth: volume.showSlider ? height : .infinity)
                ControlButton(symbol: "speaker.plus.fill", height: height, label: String(localized: "Lauter")) { run("volume_up", [:]) }
                    .frame(maxWidth: volume.showSlider ? height : .infinity)
            }
        }
    }

    private func run(_ service: String, _ data: [String: JSONValue]) {
        context.run(HAServiceCall(domain: "media_player", service: service, entityID: entityID, data: data), entity: entityID)
    }
}

/// − target + stepper for climate entities (single target or low/high range).
struct TemperatureStepper: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState?
    var tint: Color = .accentColor
    var height: CGFloat = 42

    @State private var pending: [String: Double] = [:]

    var body: some View {
        let unit = state?.attributes["temperature_unit"]?.stringValue ?? "°"
        HStack(spacing: 8) {
            if let target = value("temperature") {
                stepper(key: "temperature", value: target, unit: unit)
            } else if let low = value("target_temp_low"), let high = value("target_temp_high") {
                stepper(key: "target_temp_low", value: low, unit: unit)
                stepper(key: "target_temp_high", value: high, unit: unit)
            }
        }
        .onChange(of: state) { pending = [:] }
        .task(id: pending) {
            guard !pending.isEmpty else { return }
            // Debounce: send after the user stops tapping.
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            var data: [String: JSONValue] = [:]
            for key in ["temperature", "target_temp_low", "target_temp_high"] {
                if let v = pending[key] ?? (key == "temperature" ? nil : state?.attributes[key]?.doubleValue) { data[key] = .number(v) }
            }
            if pending["temperature"] == nil { data["temperature"] = nil }
            context.run(HAServiceCall(domain: "climate", service: "set_temperature", entityID: entityID, data: data), entity: entityID)
        }
    }

    private func value(_ key: String) -> Double? {
        pending[key] ?? state?.attributes[key]?.doubleValue
    }

    private func stepper(key: String, value: Double, unit: String) -> some View {
        HStack(spacing: 0) {
            Button { pending[key] = ClimateControls.adjusted(value, by: -1, state: state) } label: {
                Image(systemName: "minus").frame(width: height, height: height)
            }
            Text("\(value.formatted(.number.precision(.fractionLength(value.truncatingRemainder(dividingBy: 1) == 0 ? 0 : 1)))) \(unit)")
                .font(.body.monospacedDigit().weight(.semibold))
                .frame(maxWidth: .infinity)
                .contentTransition(.numericText(value: value))
            Button { pending[key] = ClimateControls.adjusted(value, by: 1, state: state) } label: {
                Image(systemName: "plus").frame(width: height, height: height)
            }
        }
        .buttonStyle(PressableButtonStyle())
        .foregroundStyle(tint)
        .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(.snappy, value: value)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Zieltemperatur")
        .accessibilityValue("\(value)")
        .accessibilityAdjustableAction { direction in
            pending[key] = ClimateControls.adjusted(value, by: direction == .increment ? 1 : -1, state: state)
        }
    }
}

/// Native menu picker for `select` / `input_select` entities.
struct EntitySelectMenu: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState?
    var tint: Color = .accentColor
    var height: CGFloat = 42

    var body: some View {
        let options = state?.attributes["options"]?.arrayValue?.compactMap(\.stringValue) ?? []
        let domain = HAEntityID.domain(of: entityID)
        let translations = context.client.translations
        Menu {
            ForEach(options, id: \.self) { option in
                Button {
                    context.run(HAServiceCall(domain: domain, service: "select_option", entityID: entityID, data: ["option": .string(option)]), entity: entityID)
                } label: {
                    if option == state?.state { Label(display(option, translations), systemImage: "checkmark") } else { Text(display(option, translations)) }
                }
            }
        } label: {
            HStack {
                Text(state.map { display($0.state, translations) } ?? "—").lineLimit(1)
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.caption)
            }
            .padding(.horizontal, 12)
            .frame(height: height)
            .foregroundStyle(.primary)
            .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .disabled(state == nil || state?.isUnavailable == true)
    }

    private func display(_ option: String, _ translations: HATranslations) -> String {
        guard let state else { return option }
        return translations.translatedState(option, domain: state.domain, deviceClass: state.attributes["device_class"]?.stringValue) ?? option
    }
}
