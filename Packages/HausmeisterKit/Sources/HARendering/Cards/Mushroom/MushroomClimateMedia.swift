import HACore
import HADashboard
import SwiftUI

/// `custom:mushroom-climate-card`: target temperature and HVAC mode controls.
struct MushroomClimateCard: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    @State private var active: String?

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let color = context.stateColor(state, entityID: entityID)
        let supportedModes = state?.attributes["hvac_modes"]?.arrayValue?.compactMap(\.stringValue) ?? []
        let modes = (card["hvac_modes"]?.arrayValue?.compactMap(\.stringValue) ?? []).filter(supportedModes.contains)
        let hasTarget = state?.attributes["temperature"]?.doubleValue != nil
            || (state?.attributes["target_temp_low"]?.doubleValue != nil && state?.attributes["target_temp_high"]?.doubleValue != nil)
        var controls: [(id: String, symbol: String)] = []
        if card["show_temperature_control"]?.boolValue == true, hasTarget { controls.append(("temperature", "thermometer.medium")) }
        if !modes.isEmpty { controls.append(("hvac", "slider.horizontal.3")) }
        let current = controls.first { $0.id == active }?.id ?? controls.first?.id
        let isActive = HAColor.isActive(state)
        let appearance = MushroomAppearance(card)
        let name = Mushroom.name(card, context)
        let stateText: String? = state.map { s in
            var text = context.client.displayState(s)
            if let current = s.attributes["current_temperature"]?.doubleValue {
                text += " ⸱ \(current.formatted(.number.precision(.fractionLength(0...1)))) \(s.attributes["temperature_unit"]?.stringValue ?? "°C")"
            }
            return text
        }

        return MushroomShell(
            card: card, entityID: entityID,
            symbol: EntityIcon.symbol(icon: card["icon"]?.stringValue, state: state, entityID: entityID),
            iconColor: color, isActive: isActive,
            primary: Mushroom.info(appearance.primaryInfo, card: card, state: state, name: name, stateText: stateText, context: context),
            secondary: Mushroom.info(appearance.secondaryInfo, card: card, state: state, name: name, stateText: stateText, context: context),
            showControls: !controls.isEmpty && state?.isUnavailable == false && (card["collapsible_controls"]?.boolValue != true || isActive),
            defaultTap: .toggle, defaultHold: .moreInfo(entity: nil), badge: Mushroom.unavailableBadge(state)
        ) {
            HStack(spacing: 8) {
                switch current {
                case "temperature":
                    TemperatureStepper(entityID: entityID, state: state, tint: isActive ? color : .accentColor)
                case "hvac":
                    ForEach(modes, id: \.self) { mode in
                        let modeState = HAEntityState(entityID: entityID, state: mode)
                        ControlButton(symbol: EntityIcon.hvacSymbol(mode), tint: context.stateColor(modeState, entityID: entityID), isActive: state?.state == mode,
                                      label: context.client.translations.translatedState(mode, domain: "climate", deviceClass: nil) ?? mode) {
                            context.run(HAServiceCall(domain: "climate", service: "set_hvac_mode", entityID: entityID, data: ["hvac_mode": .string(mode)]), entity: entityID)
                        }
                    }
                default:
                    EmptyView()
                }
                ControlSwitcher(controls: controls, selection: $active)
            }
        }
    }
}

/// `custom:mushroom-media-player-card`.
struct MushroomMediaPlayerCard: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    @State private var showVolume = false

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let color = context.namedColor("indigo")!
        let useMediaInfo = card["use_media_info"]?.boolValue == true
        let mediaControls = card["media_controls"]?.arrayValue?.compactMap(\.stringValue) ?? []
        let volumeControls = card["volume_controls"]?.arrayValue?.compactMap(\.stringValue) ?? []
        let buttons = MediaPlayerControls.mediaButtons(state, controls: mediaControls)
        let volume = MediaPlayerControls.volume(state, controls: volumeControls)
        let isActive = HAColor.isActive(state)
        let appearance = MushroomAppearance(card)

        let name = (useMediaInfo ? state.flatMap(MediaPlayerControls.mediaTitle) : nil) ?? Mushroom.name(card, context)
        var stateText = state.map { s in (useMediaInfo ? MediaPlayerControls.mediaDescription(s) : nil) ?? context.client.displayState(s) }
        if card["show_volume_level"]?.boolValue == true, let level = volume.level, state?.state != "off", let text = stateText {
            stateText = "\(text) ⸱ \(Mushroom.percent(level * 100))"
        }
        let hasControls = !buttons.isEmpty || !volume.isEmpty

        return MushroomShell(
            card: card, entityID: entityID,
            symbol: EntityIcon.mediaSymbol(icon: card["icon"]?.stringValue, state: state, useMediaInfo: useMediaInfo),
            iconColor: color, isActive: isActive,
            primary: Mushroom.info(appearance.primaryInfo, card: card, state: state, name: name, stateText: stateText, context: context),
            secondary: Mushroom.info(appearance.secondaryInfo, card: card, state: state, name: name, stateText: stateText, context: context),
            showControls: hasControls && state?.isUnavailable == false && (card["collapsible_controls"]?.boolValue != true || isActive),
            defaultTap: .moreInfo(entity: nil), defaultHold: .moreInfo(entity: nil), badge: Mushroom.unavailableBadge(state)
        ) {
            HStack(spacing: 8) {
                if showVolume && !volume.isEmpty || buttons.isEmpty {
                    VolumeControls(entityID: entityID, volume: volume, tint: color)
                } else {
                    ServiceButtonRow(entityID: entityID, domain: "media_player", buttons: buttons, tint: color)
                }
                if !buttons.isEmpty && !volume.isEmpty {
                    ControlButton(symbol: showVolume ? "playpause.fill" : "speaker.wave.2.fill", label: showVolume ? String(localized: "Wiedergabe") : String(localized: "Lautstärke")) {
                        withAnimation(.snappy) { showVolume.toggle() }
                    }
                    .frame(width: 42)
                }
            }
        }
    }
}

/// `custom:mushroom-select-card`.
struct MushroomSelectCard: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let color = card["icon_color"]?.stringValue.flatMap(HAColor.named) ?? .accentColor
        let appearance = MushroomAppearance(card)
        let name = Mushroom.name(card, context)
        MushroomShell(
            card: card, entityID: entityID,
            symbol: EntityIcon.symbol(icon: card["icon"]?.stringValue, state: state, entityID: entityID),
            iconColor: color, isActive: state?.isUnavailable == false,
            primary: Mushroom.info(appearance.primaryInfo, card: card, state: state, name: name, stateText: nil, context: context),
            secondary: Mushroom.info(appearance.secondaryInfo, card: card, state: state, name: name, stateText: nil, context: context),
            showControls: true, badge: Mushroom.unavailableBadge(state)
        ) {
            EntitySelectMenu(entityID: entityID, state: state, tint: color)
        }
    }
}

/// `custom:mushroom-number-card`: slider or −/+ buttons.
struct MushroomNumberCard: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let domain = HAEntityID.domain(of: entityID)
        let color = card["icon_color"]?.stringValue.flatMap(HAColor.named) ?? .accentColor
        let min = state?.attributes["min"]?.doubleValue ?? 0
        let max = Swift.max(min + 1, state?.attributes["max"]?.doubleValue ?? 100)
        let step = state?.attributes["step"]?.doubleValue ?? 1
        let value = Double(state?.state ?? "") ?? min
        let appearance = MushroomAppearance(card)
        let name = Mushroom.name(card, context)
        let set = { (v: Double) in
            context.run(HAServiceCall(domain: domain, service: "set_value", entityID: entityID, data: ["value": .number(v)]), entity: entityID)
        }
        MushroomShell(
            card: card, entityID: entityID,
            symbol: EntityIcon.symbol(icon: card["icon"]?.stringValue, state: state, entityID: entityID),
            iconColor: color, isActive: state?.isUnavailable == false,
            primary: Mushroom.info(appearance.primaryInfo, card: card, state: state, name: name, stateText: nil, context: context),
            secondary: Mushroom.info(appearance.secondaryInfo, card: card, state: state, name: name, stateText: nil, context: context),
            showControls: state?.isUnavailable == false, badge: Mushroom.unavailableBadge(state)
        ) {
            if card["display_mode"]?.stringValue == "buttons" {
                HStack(spacing: 8) {
                    ControlButton(symbol: "minus", tint: color, label: String(localized: "Verringern")) { set(Swift.max(min, value - step)) }
                    Text(state.map { context.client.displayState($0) } ?? "—").font(.body.monospacedDigit().weight(.semibold)).frame(maxWidth: .infinity)
                    ControlButton(symbol: "plus", tint: color, label: String(localized: "Erhöhen")) { set(Swift.min(max, value + step)) }
                }
            } else {
                BarSlider(value: value, range: min...max, step: step, tint: color, label: name, onCommit: set)
            }
        }
    }
}
