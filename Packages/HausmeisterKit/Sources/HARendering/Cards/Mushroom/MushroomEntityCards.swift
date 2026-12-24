import HACore
import HADashboard
import SwiftUI

/// `custom:mushroom-entity-card`.
struct MushroomEntityCard: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let appearance = MushroomAppearance(card)
        let name = Mushroom.name(card, context)
        MushroomShell(
            card: card, entityID: entityID,
            symbol: EntityIcon.symbol(icon: card["icon"]?.stringValue, state: state, entityID: entityID),
            iconColor: Mushroom.iconColor(card, state: state, fallback: card["icon_color"] == nil ? nil : .accentColor, context: context),
            isActive: HAColor.isActive(state) || card["icon_color"] != nil,
            primary: Mushroom.info(appearance.primaryInfo, card: card, state: state, name: name, stateText: nil, context: context),
            secondary: Mushroom.info(appearance.secondaryInfo, card: card, state: state, name: name, stateText: nil, context: context),
            badge: Mushroom.unavailableBadge(state)
        )
    }
}

/// `custom:mushroom-person-card`.
struct MushroomPersonCard: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let appearance = MushroomAppearance(card)
        let name = Mushroom.name(card, context)
        let home = state?.state == "home"
        let badge: (symbol: String, color: Color)? = state.map { s in
            s.isUnavailable ? ("exclamationmark", context.namedColor("orange")!)
                : home ? ("house.fill", context.namedColor("green")!)
                : s.state == "not_home" ? ("figure.walk", context.namedColor("red")!) : ("mappin", context.namedColor("blue")!)
        }
        MushroomShell(
            card: card, entityID: entityID,
            symbol: EntityIcon.symbol(icon: card["icon"]?.stringValue, state: state, entityID: entityID),
            iconColor: context.namedColor("green")!, isActive: home,
            primary: Mushroom.info(appearance.primaryInfo, card: card, state: state, name: name, stateText: nil, context: context),
            secondary: Mushroom.info(appearance.secondaryInfo, card: card, state: state, name: name, stateText: nil, context: context),
            badge: badge
        )
    }
}

/// `custom:mushroom-template-card`: primary, secondary, icon, icon_color and badge are templates.
struct MushroomTemplateCard: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let keys = ["primary", "secondary", "icon", "icon_color", "badge_icon", "badge_color"]
        var templates: [String: String] = [:]
        for key in keys { if let value = card[key]?.stringValue { templates[key] = value } }
        var variables: [String: JSONValue] = ["config": card.raw]
        if let entity = card.entity { variables["entity"] = .string(entity) }

        return LiveTemplates(templates: templates, variables: variables) { values in
            let entityID = card.entity
            let state = entityID.flatMap { context.entities.state($0) }
            let color = values["icon_color"].flatMap { context.namedColor($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            let iconName = values["icon"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let badge = values["badge_icon"].flatMap { icon -> (symbol: String, color: Color)? in
                let trimmed = icon.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return nil }
                return (EntityIcon.symbol(icon: trimmed, state: nil, entityID: nil), values["badge_color"].flatMap { context.namedColor($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? .red)
            }
            MushroomShell(
                card: card, entityID: entityID,
                symbol: EntityIcon.symbol(icon: iconName?.isEmpty == false ? iconName : nil, state: state, entityID: entityID),
                iconColor: color ?? .secondary,
                isActive: color != nil,
                primary: values["primary"].flatMap { $0.isEmpty ? nil : $0 },
                secondary: values["secondary"].flatMap { $0.isEmpty ? nil : $0 },
                defaultTap: entityID == nil ? .none : .moreInfo(entity: nil),
                defaultHold: .none,
                badge: badge
            )
        }
    }
}

/// `custom:mushroom-title-card`: title / subtitle templates, optional actions.
struct MushroomTitleCard: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        var templates: [String: String] = [:]
        if let title = card["title"]?.stringValue { templates["title"] = title }
        if let subtitle = card["subtitle"]?.stringValue { templates["subtitle"] = subtitle }
        let alignment: HorizontalAlignment = switch card["alignment"]?.stringValue {
        case "center": .center
        case "end": .trailing
        default: .leading
        }
        return LiveTemplates(templates: templates, variables: ["config": card.raw]) { values in
            VStack(alignment: alignment, spacing: 2) {
                if let title = values["title"], !title.isEmpty {
                    Text(title).font(.title2.weight(.bold))
                        .onTapGesture { context.perform(CardAction.parse(card["title_tap_action"]), entity: nil) }
                }
                if let subtitle = values["subtitle"], !subtitle.isEmpty {
                    Text(subtitle).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                        .onTapGesture { context.perform(CardAction.parse(card["subtitle_tap_action"]), entity: nil) }
                }
            }
            .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
            .padding(.horizontal, 4)
            .padding(.top, 12)
            .accessibilityAddTraits(.isHeader)
        }
    }
}
