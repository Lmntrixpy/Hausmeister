import HACore
import HADashboard
import SwiftUI

/// `type: tile` (src/panels/lovelace/cards/hui-tile-card.ts).
///
/// Defaults as in the frontend (`getTileActionDefaults`): tapping the card opens more-info,
/// tapping the icon toggles toggleable entities. Every interaction is a real service call;
/// the visual result comes from the `state_changed` event.
struct TileCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let pending = context.pendingToggles[entityID]
        let isActive = pending ?? HAColor.isActive(state)
        let color = TileStyle.color(card: card, state: state, entityID: entityID, active: isActive, context: context)
        let symbol = EntityIcon.symbol(icon: card["icon"]?.stringValue, state: state, entityID: entityID)
        let name = card["name"] == nil && card["primary"]?.stringValue != nil ? TileStyle.name(card: card, state: state, entityID: entityID) : context.name(card["name"], entityID: entityID)
        let secondary = TileStyle.secondary(card: card, state: state, translations: context.client.translations, precision: state.flatMap { context.client.registry.entities[$0.entityID]?.displayPrecision },
                                            registry: context.client.registry)
        let vertical = card["vertical"]?.boolValue ?? false

        let iconAction = CardAction.parse(
            card["icon_tap_action"],
            fallback: CardAction(kind: ToggleResolver.supportsDefaultIconToggle(entityID) ? .toggle : .none)
        )
        let tapAction = CardAction.parse(card["tap_action"], fallback: CardAction(kind: .moreInfo(entity: nil)))
        let holdAction = CardAction.parse(card["hold_action"])

        let icon = EntityIconBadge(symbol: symbol, color: color, isActive: isActive)
            .overlay {
                if context.busyEntities.contains(entityID) {
                    Circle().strokeBorder(color.opacity(0.6), lineWidth: 2).modifier(PulseEffect())
                }
            }
            .contentShape(Circle())
            .onTapGesture {
                // An icon without its own action passes the tap on to the card.
                context.perform(iconAction.isNone ? tapAction : iconAction, entity: entityID)
            }
            .accessibilityLabel(iconAction.kind == .toggle ? "\(name) umschalten" : name)
            .accessibilityAddTraits(.isButton)

        let texts = VStack(alignment: vertical ? .center : .leading, spacing: 1) {
            Text(name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            if let secondary {
                Text(secondary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }
        }

        let features = card["features"]?.arrayValue ?? []
        let layout = FeatureLayout(card)
        let featureTint = TileStyle.featureTint(card: card, state: state, entityID: entityID, context: context)

        VStack(spacing: 8) {
            Group {
                if vertical {
                    VStack(spacing: 6) {
                        icon
                        texts
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack(spacing: 10) {
                        icon
                        texts
                        Spacer(minLength: 0)
                        if layout.inlineCount > 0 {
                            CardFeaturesView(features: Array(features.prefix(1)), entityID: entityID, tint: featureTint, inline: true)
                                .frame(maxWidth: 220)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            }
            if layout.belowCount > 0 {
                FeatureGrid(features: Array(features.dropFirst(layout.inlineCount)), columns: layout.columns,
                            entityID: entityID, tint: featureTint)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, layout.belowCount > 0 ? 10 : 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CardSurface.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            if state == nil || state?.isUnavailable == true {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.background.opacity(0.35))
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture { context.perform(tapAction, entity: entityID) }
        .onLongPressGesture(minimumDuration: 0.5) { context.perform(holdAction.isNone ? CardAction(kind: .moreInfo(entity: nil)) : holdAction, entity: entityID) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { context.perform(tapAction, entity: entityID) }
        .onChange(of: state) { context.stateDidChange(entityID) }
        .animation(.snappy, value: isActive)
    }
}

/// Features below the content, in one or two columns.
struct FeatureGrid: View {
    let features: [JSONValue]
    let columns: Int
    let entityID: String?
    var areaID: String?
    var excludedEntities: Set<String> = []
    let tint: Color

    var body: some View {
        if columns > 1 {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
                ForEach(Array(features.enumerated()), id: \.offset) { _, feature in
                    CardFeaturesView(features: [feature], entityID: entityID, areaID: areaID, excludedEntities: excludedEntities, tint: tint)
                }
            }
        } else {
            CardFeaturesView(features: features, entityID: entityID, areaID: areaID, excludedEntities: excludedEntities, tint: tint)
        }
    }
}

/// Content rules shared by tile-like cards.
enum TileStyle {
    /// Feature colour: the card colour, else the entity's active state colour (frontend `--feature-color`).
    @MainActor
    static func featureTint(card: CardConfig, state: HAEntityState?, entityID: String, context: DashboardContext) -> Color {
        if let named = card["color"]?.stringValue, named != "state", let color = context.namedColor(named) { return color }
        let active = HAEntityState(entityID: entityID, state: "on", attributes: state?.attributes ?? [:])
        let color = context.stateColor(HAColor.isActive(state) ? state : active, entityID: entityID)
        return color == .secondary ? .accentColor : color
    }

    static func name(card: CardConfig, state: HAEntityState?, entityID: String) -> String {
        if let name = card["name"]?.stringValue, !name.isEmpty { return name }
        if let primary = card["primary"]?.stringValue, !primary.isEmpty { return primary }
        return state?.friendlyName ?? entityID
    }

    @MainActor
    static func color(card: CardConfig, state: HAEntityState?, entityID: String, active: Bool, context: DashboardContext) -> Color {
        if let named = card["color"]?.stringValue, named != "state", let color = context.namedColor(named) { return color }
        if HAColor.isActive(state) { return context.stateColor(state, entityID: entityID) }
        // Pending "turn on": show the colour the entity will have.
        let activeState = HAEntityState(entityID: entityID, state: "on", attributes: state?.attributes ?? [:])
        return active ? context.stateColor(activeState, entityID: entityID) : .secondary
    }

    /// Secondary line: `state_content` (legacy) / `hide_state`, else the frontend's defaults.
    static func secondary(card: CardConfig, state: HAEntityState?, translations: HATranslations, precision: Int? = nil,
                          registry: HARegistry? = nil) -> String? {
        if card["hide_state"]?.boolValue == true { return nil }
        guard let state else { return "—" }
        let content = card["state_content"] ?? card["secondary"]
        if let content {
            let items = content.arrayValue?.compactMap(\.stringValue) ?? content.stringValue.map { [$0] } ?? []
            let parts = items.compactMap { item -> String? in
                switch item {
                case "state": return translations.displayState(state, precision: precision)
                case "last-changed", "last_changed": return state.lastChanged?.formatted(.relative(presentation: .named))
                case "last-updated", "last_updated": return state.lastUpdated?.formatted(.relative(presentation: .named))
                case "area_name": return registry?.areaName(of: state.entityID)
                case "device_name": return registry?.device(of: state.entityID).flatMap { $0.isUnnamed ? nil : $0.name }
                default: return attributeText(item, state: state, translations: translations)
                }
            }
            if !parts.isEmpty { return parts.joined(separator: " · ") }
        }
        let base = translations.displayState(state, precision: precision)
        switch state.domain {
        case "light" where state.state == "on":
            if let brightness = state.attributes["brightness"]?.doubleValue {
                return "\(Int((brightness / 255 * 100).rounded())) %"
            }
        case "cover":
            if let position = state.attributes["current_position"]?.intValue, state.state == "open" {
                return "\(base) · \(position) %"
            }
        case "climate":
            if let current = state.attributes["current_temperature"]?.doubleValue {
                let unit = state.attributes["temperature_unit"]?.stringValue ?? "°C"
                return "\(base) · \(current.formatted(.number.precision(.fractionLength(0...1)))) \(unit)"
            }
        default:
            break
        }
        return base
    }

    static func attributeText(_ attribute: String, state: HAEntityState, translations: HATranslations) -> String? {
        guard let value = state.attributes[attribute] else { return nil }
        if attribute == "brightness", let b = value.doubleValue { return "\(Int((b / 255 * 100).rounded())) %" }
        if attribute == "current_position", let p = value.intValue { return "\(p) %" }
        if let text = value.stringCoerced {
            return translations.translatedState(text, domain: state.domain, deviceClass: nil) ?? text
        }
        return nil
    }
}

/// Subtle pulsing ring while a service call is in flight.
struct PulseEffect: ViewModifier {
    @State private var on = false

    func body(content: Content) -> some View {
        content
            .opacity(on ? 0.2 : 1)
            .animation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true), value: on)
            .onAppear { on = true }
    }
}
