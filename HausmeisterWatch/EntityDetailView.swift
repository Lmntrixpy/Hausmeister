import HACore
import HADashboard
import SwiftUI

/// Details of one entity with the controls its domain and features allow. Sliders and the
/// temperature follow the Digital Crown; values are sent once the crown rests.
struct EntityDetailView: View {
    @Environment(WatchModel.self) private var model
    let entityID: String

    var body: some View {
        let entity = model.entity(entityID)
        ScrollView {
            VStack(spacing: 10) {
                header(entity)
                if entity.isAvailable {
                    controls(entity)
                }
                if let changed = entity.state?.lastChanged {
                    Text("Geändert \(changed, format: .relative(presentation: .named))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(entity.name)
        .liveStates([entityID], interval: .seconds(5))
    }

    private func header(_ entity: WatchEntity) -> some View {
        VStack(spacing: 4) {
            EntityIconView(entity: entity, size: 44)
            Text(entity.stateText)
                .font(entity.domain == "sensor" ? .title2.weight(.semibold) : .headline)
                .multilineTextAlignment(.center)
            if entity.isBusy { ProgressView() }
        }
    }

    @ViewBuilder
    private func controls(_ entity: WatchEntity) -> some View {
        let state = entity.state
        switch entity.domain {
        case "light":
            toggleButton(entity)
            if CardFeatureSupport.supports("light-brightness", state), state?.state == "on" {
                CrownSlider(title: "Helligkeit", unit: "%", range: 1...100, step: 5,
                            current: state?.attributes["brightness"]?.doubleValue.map { ($0 / 255 * 100).rounded() }) { value in
                    IntentActions.brightness(entityID, percent: Int(value))
                }
            }
        case "fan":
            toggleButton(entity)
            if CardFeatureSupport.supports("fan-speed", state), state?.state == "on" {
                CrownSlider(title: "Geschwindigkeit", unit: "%", range: 0...100,
                            step: state?.attributes["percentage_step"]?.doubleValue ?? 10,
                            current: state?.attributes["percentage"]?.doubleValue) { value in
                    HAServiceCall(domain: "fan", service: "set_percentage", entityID: entityID, data: ["percentage": .number(value)])
                }
            }
        case "cover", "valve":
            coverButtons(entity)
            if entity.domain == "cover", CardFeatureSupport.supports("cover-position", state) {
                CrownSlider(title: "Position", unit: "%", range: 0...100, step: 5,
                            current: state?.attributes["current_position"]?.doubleValue) { value in
                    HAServiceCall(domain: "cover", service: "set_cover_position", entityID: entityID, data: ["position": .number(value)])
                }
            }
        case "lock":
            lockButtons(entity)
        case "climate", "water_heater":
            climateControls(entity)
        case "media_player":
            mediaControls(entity)
        case "script", "scene", "button", "input_button":
            actionButton("Ausführen", symbol: "play.fill") { IntentActions.run(entityID) }
        case "automation":
            toggleButton(entity)
            actionButton("Ausführen", symbol: "play.fill") { IntentActions.run(entityID) }
        default:
            if IntentActions.switchableDomains.contains(entity.domain) || ["switch", "input_boolean", "siren", "humidifier", "group"].contains(entity.domain) {
                toggleButton(entity)
            }
        }
    }

    private func toggleButton(_ entity: WatchEntity) -> some View {
        let on = IntentActions.isOn(entity.state)
        return actionButton(on ? "Ausschalten" : "Einschalten", symbol: "power", prominent: !on) {
            IntentActions.turn(entityID, on: !on)
        }
    }

    private func coverButtons(_ entity: WatchEntity) -> some View {
        HStack {
            iconButton("arrow.up", label: "Öffnen") { IntentActions.cover(entityID, .open) }
            iconButton("stop.fill", label: "Stopp") { IntentActions.cover(entityID, .stop) }
            iconButton("arrow.down", label: "Schließen") { IntentActions.cover(entityID, .close) }
        }
    }

    @ViewBuilder
    private func lockButtons(_ entity: WatchEntity) -> some View {
        if entity.state?.state == "locked" {
            actionButton("Entriegeln", symbol: "lock.open.fill") { IntentActions.lock(entityID, .unlock) }
        } else {
            actionButton("Verriegeln", symbol: "lock.fill", prominent: true) { IntentActions.lock(entityID, .lock) }
        }
        if CardFeatureSupport.supports("lock-open-door", entity.state) {
            actionButton("Tür öffnen", symbol: "door.left.hand.open") { IntentActions.lock(entityID, .open) }
        }
    }

    @ViewBuilder
    private func climateControls(_ entity: WatchEntity) -> some View {
        let state = entity.state
        if let current = state?.attributes["current_temperature"]?.doubleValue {
            let unit = state?.attributes["temperature_unit"]?.stringValue ?? "°"
            Text("Aktuell \(current.formatted(.number.precision(.fractionLength(0...1))))\(unit)")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        if let target = state?.attributes["temperature"]?.doubleValue {
            let low = state?.attributes["min_temp"]?.doubleValue ?? 7
            let high = state?.attributes["max_temp"]?.doubleValue ?? 35
            CrownSlider(title: "Zieltemperatur", unit: "°", range: low...max(high, low + 1),
                        step: state?.attributes["target_temp_step"]?.doubleValue ?? 0.5,
                        current: target) { value in
                IntentActions.temperature(entityID, value: value)
            }
        }
        if entity.domain == "climate", let modes = state?.attributes["hvac_modes"]?.arrayValue?.compactMap(\.stringValue), !modes.isEmpty {
            let translations = model.catalog.stateTranslations
            ForEach(modes, id: \.self) { mode in
                let selected = state?.state == mode
                Button {
                    Task { await model.perform(HAServiceCall(domain: "climate", service: "set_hvac_mode", entityID: entityID,
                                                             data: ["hvac_mode": .string(mode)]), for: entityID) }
                } label: {
                    Label(translations.displayState(HAEntityState(entityID: entityID, state: mode, attributes: [:])),
                          systemImage: selected ? "checkmark.circle.fill" : EntityIcon.hvacSymbol(mode))
                }
                .tint(selected ? .accentColor : nil)
            }
        }
    }

    @ViewBuilder
    private func mediaControls(_ entity: WatchEntity) -> some View {
        let state = entity.state
        if let title = state?.attributes["media_title"]?.stringValue {
            VStack(spacing: 0) {
                Text(title).font(.footnote.weight(.semibold))
                if let artist = state?.attributes["media_artist"]?.stringValue {
                    Text(artist).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
            .lineLimit(2)
        }
        let buttons = MediaPlayerControls.mediaButtons(state, controls: ["on_off", "previous", "play_pause_stop", "next"])
        if !buttons.isEmpty {
            HStack {
                ForEach(buttons) { button in
                    iconButton(button.symbol, label: Self.mediaLabel(button.service)) {
                        HAServiceCall(domain: "media_player", service: button.service, entityID: entityID, data: button.data)
                    }
                }
            }
        }
        if CardFeatureSupport.supports("media-player-volume-slider", state), state?.state != "off" {
            CrownSlider(title: "Lautstärke", unit: "%", range: 0...100, step: 5,
                        current: state?.attributes["volume_level"]?.doubleValue.map { ($0 * 100).rounded() }) { value in
                HAServiceCall(domain: "media_player", service: "volume_set", entityID: entityID, data: ["volume_level": .number(value / 100)])
            }
        }
    }

    /// VoiceOver names of the media buttons.
    private static func mediaLabel(_ service: String) -> String {
        switch service {
        case "turn_on": String(localized: "Einschalten")
        case "turn_off": String(localized: "Ausschalten")
        case "media_previous_track": String(localized: "Vorheriger Titel")
        case "media_next_track": String(localized: "Nächster Titel")
        case "media_stop": String(localized: "Stopp")
        case "shuffle_set": String(localized: "Zufallswiedergabe")
        default: String(localized: "Wiedergabe/Pause")
        }
    }

    private func actionButton(_ title: LocalizedStringKey, symbol: String, prominent: Bool = false,
                              _ call: @escaping () -> HAServiceCall) -> some View {
        Button {
            Task { await model.perform(call(), for: entityID) }
        } label: {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity)
        }
        .tint(prominent ? .accentColor : nil)
        .disabled(model.busy.contains(entityID))
    }

    private func iconButton(_ symbol: String, label: String, _ call: @escaping () -> HAServiceCall) -> some View {
        Button {
            Task { await model.perform(call(), for: entityID) }
        } label: {
            Image(systemName: symbol)
                .frame(maxWidth: .infinity)
        }
        .accessibilityLabel(Text(LocalizedStringKey(label)))
        .disabled(model.busy.contains(entityID))
    }
}

/// A value set with the Digital Crown (or the slider buttons). Follows the server value
/// while untouched; sends 0.6 s after the last change so one turn is one service call.
private struct CrownSlider: View {
    @Environment(WatchModel.self) private var model
    let title: LocalizedStringKey
    let unit: String
    let range: ClosedRange<Double>
    let step: Double
    let current: Double?
    let call: (Double) -> HAServiceCall

    @State private var value: Double = 0
    @State private var sendTask: Task<Void, Never>?
    @State private var editing = false

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text(title).font(.footnote)
                Spacer()
                Text(current == nil && !editing ? "—" : "\(value.formatted(.number.precision(.fractionLength(0...1))))\(unit)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 6)
            Slider(value: $value, in: range, step: step)
                .disabled(current == nil)
                .onChange(of: value) { _, new in
                    guard editing || new != clamped(current) else { return }
                    editing = true
                    sendTask?.cancel()
                    sendTask = Task {
                        try? await Task.sleep(for: .milliseconds(600))
                        guard !Task.isCancelled else { return }
                        // The entity ID is part of the call; the model marks it busy.
                        let service = call(new)
                        await model.perform(service, for: service.target["entity_id"]?.stringValue ?? "")
                        editing = false
                    }
                }
        }
        .onAppear { value = clamped(current) }
        .onChange(of: current) { _, new in
            if !editing { value = clamped(new) }
        }
    }

    private func clamped(_ value: Double?) -> Double {
        min(max(value ?? range.lowerBound, range.lowerBound), range.upperBound)
    }
}
