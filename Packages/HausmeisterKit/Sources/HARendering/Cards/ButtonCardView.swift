import HACore
import HADashboard
import SwiftUI

/// `type: button` – large icon button. Default tap: toggle for toggleable domains, else more-info.
struct ButtonCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entityID = card.entity
        let state = entityID.flatMap { context.entities.state($0) }
        let domain = entityID.map(HAEntityID.domain(of:))
        let showName = card["show_name"]?.boolValue ?? true
        let showIcon = card["show_icon"]?.boolValue ?? true
        let showState = card["show_state"]?.boolValue ?? false
        let active = entityID.flatMap { context.pendingToggles[$0] } ?? HAColor.isActive(state)
        let colorize = card["state_color"]?.boolValue ?? domain.map(ToggleResolver.toggleDomains.contains) ?? false
        let fallback: CardAction.Kind = domain.map { ToggleResolver.toggleDomains.contains($0) ? .toggle : .moreInfo(entity: nil) } ?? .none
        let tapAction = CardAction.parse(card["tap_action"], fallback: CardAction(kind: fallback))
        let holdAction = CardAction.parse(card["hold_action"], fallback: CardAction(kind: .moreInfo(entity: nil)))

        VStack(spacing: 4) {
            if showIcon {
                Image(systemName: EntityIcon.symbol(icon: card["icon"]?.stringValue, state: state, entityID: entityID))
                    .font(.system(size: 30))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(colorize && active ? context.stateColor(state, entityID: entityID ?? "") : .secondary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(maxHeight: .infinity)
            }
            if showName {
                Text(context.name(card["name"], entityID: entityID))
                    .font(.subheadline.weight(.medium)).lineLimit(1)
            }
            if showState, let state {
                Text(context.client.displayState(state)).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .cardSurface(padding: 8)
        .contentShape(Rectangle())
        .onTapGesture { context.perform(tapAction, entity: entityID) }
        .onLongPressGesture(minimumDuration: 0.5) { context.perform(holdAction, entity: entityID) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .onChange(of: state) { if let entityID { context.stateDidChange(entityID) } }
    }
}
