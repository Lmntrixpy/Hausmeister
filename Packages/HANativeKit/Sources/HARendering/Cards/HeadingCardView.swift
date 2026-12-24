import HACore
import HADashboard
import SwiftUI

/// `type: heading` – section title with optional icon, action and entity badges.
struct HeadingCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let isTitle = (card["heading_style"]?.stringValue ?? "title") == "title"
        let action = CardAction.parse(card["tap_action"])
        let badges = card["badges"]?.arrayValue ?? card["entities"]?.arrayValue ?? []

        HStack(spacing: 8) {
            HStack(spacing: 6) {
                if let icon = card["icon"]?.stringValue {
                    Image(systemName: EntityIcon.symbol(icon: icon, state: nil, entityID: nil))
                        .foregroundStyle(.secondary)
                }
                Text(card["heading"]?.stringValue ?? "")
                    .font(isTitle ? .title3.weight(.semibold) : .subheadline.weight(.medium))
                    .foregroundStyle(isTitle ? .primary : .secondary)
                    .lineLimit(1)
                if !action.isNone {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { context.perform(action, entity: nil) }
            Spacer(minLength: 4)
            ForEach(Array(badges.enumerated()), id: \.offset) { _, badge in
                HeadingBadge(config: badge)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, isTitle ? 10 : 4)
        .padding(.bottom, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct HeadingBadge: View {
    @Environment(DashboardContext.self) private var context
    let config: JSONValue

    var body: some View {
        let entityID = config.stringValue ?? config["entity"]?.stringValue ?? ""
        let state = context.entities.state(entityID)
        let showState = config["show_state"]?.boolValue ?? true
        let showIcon = config["show_icon"]?.boolValue ?? true
        HStack(spacing: 3) {
            if showIcon {
                Image(systemName: EntityIcon.symbol(icon: config["icon"]?.stringValue, state: state, entityID: entityID))
                    .foregroundStyle(HAColor.isActive(state) ? context.stateColor(state, entityID: entityID) : .secondary)
            }
            if showState, let state {
                Text(context.client.displayState(state))
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .onTapGesture {
            context.perform(CardAction.parse(config["tap_action"], fallback: CardAction(kind: .moreInfo(entity: nil))), entity: entityID)
        }
    }
}
