import HACore
import HADashboard
import SwiftUI

/// Common frame of all Mushroom cards (src/shared/card.ts, state-item, shape-icon):
/// tinted round icon, primary/secondary info, optional control row, card actions.
struct MushroomShell<Controls: View>: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    let entityID: String?
    let symbol: String
    let iconColor: Color
    let isActive: Bool
    let primary: String?
    let secondary: String?
    var showControls = false
    var defaultTap: CardAction.Kind = .moreInfo(entity: nil)
    var defaultHold: CardAction.Kind = .moreInfo(entity: nil)
    var badge: (symbol: String, color: Color)?
    @ViewBuilder var controls: () -> Controls

    var body: some View {
        let appearance = MushroomAppearance(card)
        let tap = CardAction.parse(card["tap_action"], fallback: CardAction(kind: defaultTap))
        let hold = CardAction.parse(card["hold_action"], fallback: CardAction(kind: defaultHold))
        let doubleTap = CardAction.parse(card["double_tap_action"])
        let busy = entityID.map { context.busyEntities.contains($0) } ?? false

        let item = stateItem(appearance)
            .contentShape(Rectangle())
            .cardTapGestures(tap: tap, doubleTap: doubleTap, entity: entityID, context: context)
            .onLongPressGesture(minimumDuration: 0.5) { context.perform(hold, entity: entityID) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { context.perform(tap, entity: entityID) }

        Group {
            if appearance.layout == .horizontal {
                HStack(spacing: 10) {
                    item
                    if showControls { controls().frame(maxWidth: .infinity) }
                }
            } else {
                VStack(spacing: 10) {
                    item
                    if showControls { controls() }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: appearance.fillContainer ? .infinity : nil, alignment: .top)
        .frame(maxHeight: .infinity)
        .background(CardSurface.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if busy { ProgressView().controlSize(.mini).padding(8) }
        }
        .animation(.snappy, value: showControls)
        .animation(.snappy, value: isActive)
        .onChange(of: entityID.flatMap { context.entities.state($0) }) { if let entityID { context.stateDidChange(entityID) } }
    }

    @ViewBuilder
    private func stateItem(_ appearance: MushroomAppearance) -> some View {
        let vertical = appearance.layout == .vertical
        let icon = MushroomShapeIcon(symbol: symbol, color: iconColor, isActive: isActive, badge: badge)
        let info = VStack(alignment: vertical ? .center : .leading, spacing: 1) {
            if let primary, appearance.primaryInfo != "none" {
                Text(primary).font(.subheadline.weight(.bold)).lineLimit(1)
            }
            if let secondary, appearance.secondaryInfo != "none" {
                Text(secondary).font(.caption.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                    .contentTransition(.numericText())
            }
        }
        .multilineTextAlignment(vertical ? .center : .leading)

        if vertical {
            VStack(spacing: 8) {
                if appearance.hasIcon { icon }
                if appearance.hasInfo { info }
            }
            .frame(maxWidth: .infinity)
        } else {
            HStack(spacing: 10) {
                if appearance.hasIcon { icon }
                if appearance.hasInfo { info }
                Spacer(minLength: 0)
            }
        }
    }
}

extension MushroomShell where Controls == EmptyView {
    init(card: CardConfig, entityID: String?, symbol: String, iconColor: Color, isActive: Bool, primary: String?, secondary: String?,
         defaultTap: CardAction.Kind = .moreInfo(entity: nil), defaultHold: CardAction.Kind = .moreInfo(entity: nil), badge: (symbol: String, color: Color)? = nil) {
        self.init(card: card, entityID: entityID, symbol: symbol, iconColor: iconColor, isActive: isActive, primary: primary, secondary: secondary,
                  showControls: false, defaultTap: defaultTap, defaultHold: defaultHold, badge: badge) { EmptyView() }
    }
}

/// `mushroom-shape-icon`: icon on a tinted circle, grey when inactive.
struct MushroomShapeIcon: View {
    let symbol: String
    let color: Color
    let isActive: Bool
    var badge: (symbol: String, color: Color)?
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.48, weight: .medium))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(isActive ? color : Color.secondary)
            .frame(width: size, height: size)
            .background((isActive ? color : Color.secondary).opacity(isActive ? 0.2 : 0.1), in: Circle())
            .contentTransition(.symbolEffect(.replace))
            .overlay(alignment: .topTrailing) {
                if let badge {
                    Image(systemName: badge.symbol)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 16, height: 16)
                        .background(badge.color, in: Circle())
                        .offset(x: 3, y: -3)
                }
            }
    }
}

/// Shared content rules of Mushroom cards.
enum Mushroom {
    /// `computeInfoDisplay` for `primary_info` / `secondary_info`.
    @MainActor
    static func info(_ info: String, card: CardConfig, state: HAEntityState?, name: String, stateText: String?, context: DashboardContext) -> String? {
        switch info {
        case "name": return name
        case "state": return stateText ?? state.map { context.client.displayState($0) } ?? "—"
        case "last-changed": return state?.lastChanged?.formatted(.relative(presentation: .named))
        case "last-updated": return state?.lastUpdated?.formatted(.relative(presentation: .named))
        case "none": return nil
        default: return nil
        }
    }

    @MainActor
    static func name(_ card: CardConfig, _ context: DashboardContext) -> String {
        context.name(card["name"], entityID: card.entity)
    }

    /// `icon_color` option (entity / template cards), else the state colour.
    @MainActor
    static func iconColor(_ card: CardConfig, state: HAEntityState?, fallback: Color? = nil, context: DashboardContext) -> Color {
        if let named = card["icon_color"]?.stringValue, let color = context.namedColor(named) { return color }
        return fallback ?? context.stateColor(state, entityID: card.entity ?? "")
    }

    static func percent(_ value: Double) -> String { "\(Int(value.rounded())) %" }

    /// Unavailable entities get the warning badge like Mushroom.
    static func unavailableBadge(_ state: HAEntityState?) -> (symbol: String, color: Color)? {
        guard let state, state.isUnavailable else { return nil }
        return ("exclamationmark", HAColor.named("orange")!)
    }
}

/// Small toggle between several controls of one card (light: brightness / colour temp / colour).
struct ControlSwitcher<ID: Hashable>: View {
    let controls: [(id: ID, symbol: String)]
    @Binding var selection: ID?
    var height: CGFloat = 42

    var body: some View {
        if controls.count > 1 {
            ForEach(controls.filter { $0.id != selection }, id: \.id) { control in
                ControlButton(symbol: control.symbol, height: height) { withAnimation(.snappy) { selection = control.id } }
                    .frame(width: height)
            }
        }
    }
}

extension View {
    /// Tap and optional double tap; with a double tap action, single taps wait for it to fail.
    @ViewBuilder
    func cardTapGestures(tap: CardAction, doubleTap: CardAction, entity: String?, context: DashboardContext) -> some View {
        if doubleTap.isNone {
            onTapGesture { context.perform(tap, entity: entity) }
        } else {
            onTapGesture(count: 2) { context.perform(doubleTap, entity: entity) }
                .onTapGesture { context.perform(tap, entity: entity) }
        }
    }
}
