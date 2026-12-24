import HACore
import HADashboard
import SwiftUI

/// The view's badges (`type: entity` badges natively, others as fallback chips).
struct BadgesView: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.dashboardLayout) private var layout
    let badges: [BadgeConfig]
    let wrap: Bool

    var body: some View {
        let visible = badges.filter { badge in
            guard !badge.isDisabled else { return false }
            guard !badge.visibility.isEmpty else { return true }
            return VisibilityCondition.allMet(
                VisibilityCondition.parse(badge.visibility),
                in: context.conditionContext(width: layout.width, viewColumns: layout.viewColumns, hostEntity: badge.entity)
            )
        }
        if !visible.isEmpty {
            if wrap {
                FlowLayout(spacing: 8) {
                    ForEach(visible) { EntityBadgeView(badge: $0) }
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { ForEach(visible) { EntityBadgeView(badge: $0) } }
                }
            }
        }
    }
}

struct EntityBadgeView: View {
    @Environment(DashboardContext.self) private var context
    let badge: BadgeConfig

    var body: some View {
        if badge.type == "entity", let entityID = badge.entity {
            let state = context.entities.state(entityID)
            let showName = badge["show_name"]?.boolValue ?? false
            let showState = badge["show_state"]?.boolValue ?? true
            let showIcon = badge["show_icon"]?.boolValue ?? true
            let color = badge["color"]?.stringValue.flatMap { $0 == "state" ? nil : context.namedColor($0) } ?? context.stateColor(state, entityID: entityID)
            Button {
                context.perform(CardAction.parse(badge["tap_action"], fallback: CardAction(kind: .moreInfo(entity: nil))), entity: entityID)
            } label: {
                HStack(spacing: 6) {
                    if showIcon {
                        Image(systemName: EntityIcon.symbol(icon: badge["icon"]?.stringValue, state: state, entityID: entityID))
                            .foregroundStyle(HAColor.isActive(state) ? color : .secondary)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        if showName {
                            Text(context.name(badge["name"], entityID: entityID))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        if showState {
                            Text(state.map { context.client.displayState($0) } ?? "—")
                                .font(.footnote.weight(.medium))
                                .contentTransition(.numericText())
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(CardSurface.background, in: Capsule())
                .overlay(Capsule().strokeBorder(.separator.opacity(0.5)))
            }
            .buttonStyle(.plain)
        } else {
            Text(badge.type)
                .font(.caption)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(.fill.tertiary, in: Capsule())
        }
    }
}
