import HACore
import HADashboard
import SwiftUI

/// `custom:bubble-card` – dispatches on `card_type`.
struct BubbleCardView: View {
    let card: CardConfig

    var body: some View {
        switch card["card_type"]?.stringValue ?? "button" {
        case "button": BubbleButtonCard(card: card)
        case "separator": BubbleSeparatorCard(card: card)
        case "horizontal-buttons-stack": BubbleHorizontalButtonsStack(card: card)
        case "cover": BubbleCoverCard(card: card)
        case "media-player": BubbleMediaPlayerCard(card: card)
        case "climate": BubbleClimateCard(card: card)
        case "select": BubbleSelectCard(card: card)
        case "empty-column": Color.clear.frame(height: 1)
        case "pop-up": EmptyView() // Presented as a sheet, see `BubblePopups`.
        default: UnsupportedCardView(card: card)
        }
    }
}

/// Visual constants of Bubble Card (pill of 50 pt, round icon container).
enum Bubble {
    static let height: CGFloat = 50
    static let iconSize: CGFloat = 38

    static func radius(_ card: CardConfig) -> CGFloat {
        card["card_layout"]?.stringValue?.hasPrefix("large") == true ? 26 : height / 2
    }

    /// Accent of an active entity (`--bubble-accent-color`, light colour for lights).
    @MainActor
    static func accent(_ state: HAEntityState?, entityID: String, context: DashboardContext) -> Color {
        let color = context.stateColor(state, entityID: entityID)
        return color == .secondary ? .accentColor : color
    }
}

/// Round icon of Bubble Card; tinted when the entity is on.
struct BubbleIcon: View {
    let symbol: String
    let color: Color
    let isActive: Bool
    var size: CGFloat = Bubble.iconSize

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.47, weight: .medium))
            .foregroundStyle(isActive ? color : .primary)
            .frame(width: size, height: size)
            .background(isActive ? AnyShapeStyle(color.opacity(0.25)) : AnyShapeStyle(.fill.tertiary), in: Circle())
            .contentTransition(.symbolEffect(.replace))
    }
}

/// Name / state texts of a Bubble element.
struct BubbleTexts: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    let state: HAEntityState?
    var extraState: String?

    var body: some View {
        let name = context.name(card["name"], entityID: card.entity)
        VStack(alignment: .leading, spacing: 1) {
            if card["show_name"]?.boolValue ?? true {
                Text(name).font(.footnote.weight(.semibold)).lineLimit(1)
            }
            if let detail = detail {
                Text(detail).font(.caption2.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                    .contentTransition(.numericText())
            }
        }
    }

    /// `show_state`, `show_attribute`, `show_last_changed`, `show_last_updated` joined by `·`.
    private var detail: String? {
        guard let state else { return extraState }
        var parts: [String] = []
        if card["show_state"]?.boolValue == true { parts.append(extraState ?? context.client.displayState(state)) }
        else if let extraState { parts.append(extraState) }
        if card["show_attribute"]?.boolValue == true, let attribute = card["attribute"]?.stringValue, let value = state.attributes[attribute]?.stringCoerced {
            parts.append(value)
        }
        if card["show_last_changed"]?.boolValue == true, let changed = state.lastChanged { parts.append(changed.formatted(.relative(presentation: .named))) }
        if card["show_last_updated"]?.boolValue == true, let updated = state.lastUpdated { parts.append(updated.formatted(.relative(presentation: .named))) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// The pill container shared by Bubble cards: background, optional slider fill, actions.
struct BubblePill<Content: View>: View {
    let card: CardConfig
    var fill: Double? = nil
    var fillColor: Color = .accentColor
    var isActive = false
    var activeColor: Color = .accentColor
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Bubble.radius(card), style: .continuous)
        content()
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: Bubble.height)
            .background {
                ZStack(alignment: .leading) {
                    shape.fill(CardSurface.background)
                    if isActive { shape.fill(activeColor.opacity(0.28)) }
                    if let fill {
                        GeometryReader { proxy in
                            Rectangle().fill(fillColor.opacity(0.55))
                                .frame(width: proxy.size.width * min(1, max(0, fill / 100)))
                        }
                    }
                }
                .clipShape(shape)
            }
            .animation(.snappy(duration: 0.25), value: isActive)
            .animation(.snappy(duration: 0.25), value: fill)
    }
}

/// `card_type: button` with `button_type` switch / slider / state / name and sub-buttons.
struct BubbleButtonCard: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    @State private var dragPercentage: Double?
    @State private var committedPercentage: Double?

    var body: some View {
        let entityID = card.entity
        let state = entityID.flatMap { context.entities.state($0) }
        let buttonType = card["button_type"]?.stringValue ?? (entityID == nil ? "name" : "switch")
        let isSlider = buttonType == "slider"
        let readOnly = entityID.map(BubbleSliderModel.isReadOnly) ?? true
        let on = entityID.map { context.pendingToggles[$0] ?? HAColor.isActive(state) } ?? false
        let accent = Bubble.accent(state, entityID: entityID ?? "", context: context)

        // Default actions per button type (src/cards/button/create.js).
        let buttonDefaults: (tap: CardAction.Kind, hold: CardAction.Kind) = switch buttonType {
        case "switch": (.toggle, .moreInfo(entity: nil))
        case "slider": (state?.domain == "sensor" ? .moreInfo(entity: nil) : .toggle, .none)
        case "state": (.moreInfo(entity: nil), .moreInfo(entity: nil))
        default: (.none, .none)
        }
        let iconDefault: CardAction.Kind = buttonType == "name" ? .none : .moreInfo(entity: nil)
        let buttonAction = card["button_action"]
        let tap = CardAction.parse(buttonAction?["tap_action"], fallback: CardAction(kind: buttonDefaults.tap))
        let hold = CardAction.parse(buttonAction?["hold_action"], fallback: CardAction(kind: buttonDefaults.hold))
        let doubleTap = CardAction.parse(buttonAction?["double_tap_action"])
        let iconTap = CardAction.parse(card["tap_action"], fallback: CardAction(kind: iconDefault))
        let iconHold = CardAction.parse(card["hold_action"])

        let livePercentage = BubbleSliderModel.percentage(state, config: card)
        let shownPercentage = dragPercentage ?? committedPercentage ?? livePercentage
        let symbol = EntityIcon.symbol(icon: card["icon"]?.stringValue, state: state, entityID: entityID)
        let percentText: String? = isSlider && (dragPercentage != nil || card["show_state"]?.boolValue == true) ? "\(Int(shownPercentage.rounded())) %" : nil

        BubblePill(card: card,
                   fill: isSlider ? shownPercentage : nil,
                   fillColor: accent,
                   isActive: buttonType == "switch" && on,
                   activeColor: accent) {
            HStack(spacing: 10) {
                if card["show_icon"]?.boolValue ?? true {
                    BubbleIcon(symbol: symbol, color: accent, isActive: on)
                        .onTapGesture { context.perform(iconTap, entity: entityID) }
                        .onLongPressGesture { context.perform(iconHold, entity: entityID) }
                }
                BubbleTexts(card: card, state: state, extraState: dragPercentage != nil ? percentText : nil)
                Spacer(minLength: 4)
                BubbleSubButtons(card: card)
            }
        }
        .contentShape(Rectangle())
        .gesture(isSlider && !readOnly ? sliderGesture(state: state) : nil)
        .cardTapGestures(tap: isSlider && !readOnly ? .none : tap, doubleTap: doubleTap, entity: entityID, context: context)
        .onLongPressGesture(minimumDuration: 0.5) { if !isSlider { context.perform(hold, entity: entityID) } }
        .onChange(of: livePercentage) { committedPercentage = nil }
        .onChange(of: state) { if let entityID { context.stateDidChange(entityID) } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isSlider ? "\(Int(shownPercentage.rounded())) %" : "")
        .accessibilityAdjustableAction { direction in
            guard isSlider, !readOnly, let state else { return }
            let next = min(100, max(0, shownPercentage + (direction == .increment ? 10 : -10)))
            commit(next, state: state)
        }
    }

    private func sliderGesture(state: HAEntityState?) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { gesture in
                // Relative drag like Bubble Card: start from the current value.
                let base = committedPercentage ?? BubbleSliderModel.percentage(state, config: card)
                let width = max(gesture.predictedEndLocation.x, 200)
                dragPercentage = min(100, max(0, base + gesture.translation.width / width * 100))
            }
            .onEnded { _ in
                guard let value = dragPercentage, let state else { dragPercentage = nil; return }
                dragPercentage = nil
                commit(value, state: state)
            }
    }

    private func commit(_ percentage: Double, state: HAEntityState) {
        committedPercentage = percentage
        if let call = BubbleSliderModel.serviceCall(state, percentage: percentage, config: card) {
            context.run(call, entity: state.entityID)
        }
        Task {
            try? await Task.sleep(for: .seconds(4))
            committedPercentage = nil
        }
    }
}

/// `sub_button`: small round buttons on the right side of a Bubble element.
struct BubbleSubButtons: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let raw = card["sub_button"]
        let buttons = raw?.arrayValue ?? raw?["main"]?.arrayValue ?? []
        HStack(spacing: 6) {
            ForEach(Array(buttons.enumerated()), id: \.offset) { _, button in
                BubbleSubButton(config: button, parentEntity: card.entity)
            }
        }
    }
}

struct BubbleSubButton: View {
    @Environment(DashboardContext.self) private var context
    let config: JSONValue
    let parentEntity: String?

    var body: some View {
        let entityID = config["entity"]?.stringValue ?? parentEntity
        let state = entityID.flatMap { context.entities.state($0) }
        let on = entityID.map { context.pendingToggles[$0] ?? HAColor.isActive(state) } ?? false
        let accent = Bubble.accent(state, entityID: entityID ?? "", context: context)
        let showState = config["show_state"]?.boolValue == true
        let showName = config["show_name"]?.boolValue == true
        let showIcon = config["show_icon"]?.boolValue ?? true
        let showBackground = config["show_background"]?.boolValue ?? true
        let tap = CardAction.parse(config["tap_action"], fallback: CardAction(kind: .moreInfo(entity: nil)))
        let text = [showName ? (config["name"]?.stringValue ?? state?.friendlyName) : nil,
                    showState ? state.map { context.client.displayState($0) } : nil].compactMap { $0 }.joined(separator: " · ")

        Button { context.perform(tap, entity: entityID) } label: {
            HStack(spacing: 4) {
                if showIcon {
                    Image(systemName: EntityIcon.symbol(icon: config["icon"]?.stringValue, state: state, entityID: entityID))
                        .font(.system(size: 15, weight: .medium))
                }
                if !text.isEmpty { Text(text).font(.caption.weight(.semibold)).lineLimit(1) }
            }
            .foregroundStyle(on && showBackground ? accent : .primary)
            .padding(.horizontal, text.isEmpty ? 0 : 10)
            .frame(minWidth: 36, minHeight: 36)
            .background {
                if showBackground {
                    Capsule().fill(on ? AnyShapeStyle(accent.opacity(0.25)) : AnyShapeStyle(.fill.tertiary))
                }
            }
        }
        .buttonStyle(PressableButtonStyle())
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
            context.perform(CardAction.parse(config["hold_action"]), entity: entityID)
        })
    }
}
