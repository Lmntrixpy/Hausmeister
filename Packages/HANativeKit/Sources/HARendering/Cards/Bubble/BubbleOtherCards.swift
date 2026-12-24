import HACore
import HADashboard
import SwiftUI

/// `card_type: separator`: icon, name and a line.
struct BubbleSeparatorCard: View {
    let card: CardConfig

    var body: some View {
        HStack(spacing: 8) {
            if let icon = card["icon"]?.stringValue {
                Image(systemName: EntityIcon.symbol(icon: icon, state: nil, entityID: nil)).font(.subheadline.weight(.semibold))
            }
            if let name = card["name"]?.stringValue {
                Text(name).font(.subheadline.weight(.bold))
            }
            Capsule().fill(.secondary.opacity(0.3)).frame(height: 4)
            BubbleSubButtons(card: card)
        }
        .padding(.horizontal, 4)
        .frame(minHeight: 36)
        .accessibilityAddTraits(.isHeader)
    }
}

/// `card_type: horizontal-buttons-stack`: numbered `N_link`, `N_name`, `N_icon`, `N_entity`.
struct BubbleHorizontalButtonsStack: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    struct Item: Identifiable {
        let id: Int
        let link: String?
        let name: String?
        let icon: String?
        let entity: String?
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items) { item in
                    let state = item.entity.flatMap { context.entities.state($0) }
                    let on = HAColor.isActive(state) && item.entity != nil
                    let accent = Bubble.accent(state, entityID: item.entity ?? "", context: context)
                    Button {
                        if let link = item.link {
                            context.perform(CardAction(kind: .navigate(path: link)), entity: nil)
                        } else if let entity = item.entity {
                            context.perform(CardAction(kind: .moreInfo(entity: nil)), entity: entity)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if let icon = item.icon {
                                Image(systemName: EntityIcon.symbol(icon: icon, state: state, entityID: item.entity))
                            }
                            if let name = item.name { Text(name).font(.footnote.weight(.semibold)) }
                        }
                        .padding(.horizontal, 16)
                        .frame(height: Bubble.height)
                        .foregroundStyle(on ? accent : .primary)
                        .background(on ? AnyShapeStyle(accent.opacity(0.25)) : AnyShapeStyle(CardSurface.background), in: Capsule())
                    }
                    .buttonStyle(PressableButtonStyle())
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var items: [Item] {
        var result: [Item] = []
        var index = 1
        while card["\(index)_link"] != nil || card["\(index)_name"] != nil || card["\(index)_icon"] != nil {
            result.append(Item(id: index,
                               link: card["\(index)_link"]?.stringValue,
                               name: card["\(index)_name"]?.stringValue,
                               icon: card["\(index)_icon"]?.stringValue,
                               entity: card["\(index)_entity"]?.stringValue))
            index += 1
        }
        return result
    }
}

/// `card_type: cover`: open / stop / close next to the name.
struct BubbleCoverCard: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let open = HAColor.isActive(state)
        let accent = Bubble.accent(state, entityID: entityID, context: context)
        BubblePill(card: card) {
            HStack(spacing: 10) {
                BubbleIcon(symbol: EntityIcon.symbol(icon: open ? card["icon_open"]?.stringValue : card["icon_close"]?.stringValue, state: state, entityID: entityID), color: accent, isActive: open)
                    .onTapGesture { context.perform(CardAction.parse(card["tap_action"], fallback: CardAction(kind: .moreInfo(entity: nil))), entity: entityID) }
                BubbleTexts(card: card, state: state)
                Spacer(minLength: 4)
                ForEach(CoverControls.buttons(state)) { button in
                    Button {
                        context.run(HAServiceCall(domain: "cover", service: button.service, entityID: entityID), entity: entityID)
                    } label: {
                        Image(systemName: button.symbol).font(.system(size: 15, weight: .semibold)).frame(width: 38, height: 38)
                            .background(.fill.tertiary, in: Circle())
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityLabel(button.service)
                }
                BubbleSubButtons(card: card)
            }
        }
        .onChange(of: state) { context.stateDidChange(entityID) }
    }
}

/// `card_type: media-player`: media info, previous / play-pause / next, volume.
struct BubbleMediaPlayerCard: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let accent = context.namedColor("indigo")!
        var controls = ["play_pause_stop"]
        if card["hide"]?["previous_button"]?.boolValue != true { controls.append("previous") }
        if card["hide"]?["next_button"]?.boolValue != true { controls.append("next") }
        if card["hide"]?["power_button"]?.boolValue != true { controls.append("on_off") }
        let buttons = MediaPlayerControls.mediaButtons(state, controls: controls)
        let title = state.flatMap(MediaPlayerControls.mediaTitle)
        let detail = state.flatMap(MediaPlayerControls.mediaDescription)
        let showVolume = card["hide"]?["volume_button"]?.boolValue != true && EntityFeature.supports(state, EntityFeature.MediaPlayer.volumeSet) && HAColor.isActive(state)

        return VStack(spacing: 6) {
            BubblePill(card: card, isActive: HAColor.isActive(state), activeColor: accent) {
                HStack(spacing: 10) {
                    BubbleIcon(symbol: EntityIcon.mediaSymbol(icon: card["icon"]?.stringValue, state: state, useMediaInfo: true), color: accent, isActive: HAColor.isActive(state))
                        .onTapGesture { context.perform(CardAction.parse(card["tap_action"], fallback: CardAction(kind: .moreInfo(entity: nil))), entity: entityID) }
                    if let title {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(title).font(.footnote.weight(.semibold)).lineLimit(1)
                            if let detail { Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                        }
                    } else {
                        BubbleTexts(card: card, state: state)
                    }
                    Spacer(minLength: 4)
                    ForEach(buttons) { button in
                        Button {
                            context.run(HAServiceCall(domain: "media_player", service: button.service, entityID: entityID, data: button.data), entity: entityID)
                        } label: {
                            Image(systemName: button.symbol).font(.system(size: 15, weight: .semibold)).frame(width: 36, height: 36)
                                .background(.fill.tertiary, in: Circle())
                        }
                        .buttonStyle(PressableButtonStyle())
                        .accessibilityLabel(button.service)
                    }
                }
            }
            if showVolume {
                BarSlider(value: (state?.attributes["volume_level"]?.doubleValue ?? 0) * 100, tint: accent, height: 32, cornerRadius: 16, label: String(localized: "Lautstärke")) { value in
                    context.run(HAServiceCall(domain: "media_player", service: "volume_set", entityID: entityID, data: ["volume_level": .number(value / 100)]), entity: entityID)
                }
            }
        }
        .onChange(of: state) { context.stateDidChange(entityID) }
    }
}

/// `card_type: climate`: target temperature −/+ and current temperature.
struct BubbleClimateCard: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let active = HAColor.isActive(state)
        let accent = Bubble.accent(state, entityID: entityID, context: context)
        let current = state?.attributes["current_temperature"]?.doubleValue
        let unit = state?.attributes["temperature_unit"]?.stringValue ?? "°C"
        BubblePill(card: card, isActive: active, activeColor: accent) {
            HStack(spacing: 10) {
                BubbleIcon(symbol: EntityIcon.symbol(icon: card["icon"]?.stringValue, state: state, entityID: entityID), color: accent, isActive: active)
                    .onTapGesture { context.perform(CardAction.parse(card["tap_action"], fallback: CardAction(kind: .moreInfo(entity: nil))), entity: entityID) }
                BubbleTexts(card: card, state: state, extraState: current.map { "\($0.formatted(.number.precision(.fractionLength(0...1)))) \(unit)" })
                Spacer(minLength: 4)
                if card["hide_target_temp_low"]?.boolValue != true || card["hide_target_temp_high"]?.boolValue != true {
                    TemperatureStepper(entityID: entityID, state: state, tint: active ? accent : .accentColor, height: 38)
                        .frame(maxWidth: 170)
                }
                BubbleSubButtons(card: card)
            }
        }
        .onChange(of: state) { context.stateDidChange(entityID) }
    }
}

/// `card_type: select`: native menu for select / input_select entities.
struct BubbleSelectCard: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        BubblePill(card: card) {
            HStack(spacing: 10) {
                BubbleIcon(symbol: EntityIcon.symbol(icon: card["icon"]?.stringValue, state: state, entityID: entityID), color: .accentColor, isActive: false)
                BubbleTexts(card: card, state: state)
                Spacer(minLength: 4)
                EntitySelectMenu(entityID: entityID, state: state, height: 38)
                    .frame(maxWidth: 180)
            }
        }
    }
}
