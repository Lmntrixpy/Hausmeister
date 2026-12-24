import HACore
import HADashboard
import SwiftUI

/// `type: heading` – section title with optional icon, action and entity badges.
struct HeadingCardView: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.dashboardLayout) private var layout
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
                if isVisible(badge) {
                    if badge["type"]?.stringValue == "button" {
                        HeadingButtonBadge(config: badge)
                    } else {
                        HeadingBadge(config: badge)
                    }
                }
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, isTitle ? 10 : 4)
        .padding(.bottom, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .accessibilityAddTraits(.isHeader)
    }
}

extension HeadingCardView {
    private func isVisible(_ badge: JSONValue) -> Bool {
        let conditions = badge["visibility"]?.arrayValue ?? []
        guard !conditions.isEmpty else { return true }
        return VisibilityCondition.allMet(
            VisibilityCondition.parse(conditions),
            in: context.conditionContext(width: layout.width, viewColumns: layout.viewColumns, hostEntity: badge["entity"]?.stringValue)
        )
    }
}

/// `type: button` heading badge: icon and text that run an action (e.g. "turn on area").
private struct HeadingButtonBadge: View {
    @Environment(DashboardContext.self) private var context
    let config: JSONValue

    var body: some View {
        let color = config["color"]?.stringValue.flatMap { context.namedColor($0) } ?? .secondary
        Button {
            context.perform(CardAction.parse(config["tap_action"], fallback: CardAction(kind: .none)), entity: nil)
        } label: {
            HStack(spacing: 4) {
                if let icon = config["icon"]?.stringValue {
                    Image(systemName: EntityIcon.symbol(icon: icon, state: nil, entityID: nil)).foregroundStyle(color)
                }
                if let text = config["text"]?.stringValue { Text(text) }
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.secondary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(PressableButtonStyle())
        .foregroundStyle(.primary)
        .accessibilityLabel(config["label"]?.stringValue ?? config["text"]?.stringValue ?? "")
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
