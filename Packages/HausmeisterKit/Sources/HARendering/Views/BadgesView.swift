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

/// One view badge, dispatched by type like `create-badge-element.ts`.
struct EntityBadgeView: View {
    @Environment(DashboardContext.self) private var context
    let badge: BadgeConfig

    var body: some View {
        switch badge.type {
        case "entity", "state-label":
            // `state-label` is the legacy name; the frontend renders it as an entity badge.
            if let entityID = badge.entity { EntityStateBadge(entityID: entityID, options: badge.raw) }
        case "alert":
            if let entityID = badge.entity { AlertBadge(entityID: entityID, options: badge.raw) }
        case "shortcut":
            ShortcutBadge(options: badge.raw)
        case "entity-filter":
            // Hidden while nothing passes; otherwise one entity badge per passing entity.
            ForEach(Array(EntityFilter.matching(badge.raw, context: context).enumerated()), id: \.offset) { _, entry in
                if let entityID = entry.stringValue ?? entry["entity"]?.stringValue {
                    EntityStateBadge(entityID: entityID, options: entry.objectValue.map(JSONValue.object) ?? ["entity": .string(entityID)])
                }
            }
        case "power-total", "gas-total", "water-total":
            EnergyTotalBadge(kind: badge.type, options: badge.raw)
        default:
            BadgeCapsule(icon: "exclamationmark.triangle", label: nil, text: badge.type, color: .orange)
        }
    }
}

/// The capsule all badges share (`ha-badge`): icon, optional small label above the text.
struct BadgeCapsule: View {
    let icon: String?
    let label: String?
    let text: String?
    var color: Color? = nil
    var iconColor: Color? = nil
    var pulse = false
    var action: (() -> Void)? = nil

    var body: some View {
        let content = HStack(spacing: 6) {
            if let icon {
                Image(systemName: icon).foregroundStyle(iconColor ?? color ?? .secondary)
            }
            if label != nil || text != nil {
                VStack(alignment: .leading, spacing: 0) {
                    if let label { Text(label).font(.caption2).foregroundStyle(.secondary) }
                    if let text { Text(text).font(.footnote.weight(.medium)).contentTransition(.numericText()) }
                }
            }
        }
        .padding(.horizontal, text == nil && label == nil ? 8 : 12)
        .padding(.vertical, 6)
        .background(color.map { AnyShapeStyle($0.opacity(0.18)) } ?? AnyShapeStyle(CardSurface.background), in: Capsule())
        .overlay(Capsule().strokeBorder(color?.opacity(0.6) ?? Color.secondary.opacity(0.25)))
        .modifier(BadgePulse(enabled: pulse))
        if let action {
            Button(action: action) { content }.buttonStyle(.plain)
        } else {
            content
        }
    }
}

private struct BadgePulse: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled { content.modifier(PulseEffect()) } else { content }
    }
}

/// `type: entity` – icon, name and/or state of one entity.
struct EntityStateBadge: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let options: JSONValue

    var body: some View {
        let state = context.entities.state(entityID)
        let showName = options["show_name"]?.boolValue ?? false
        let showState = options["show_state"]?.boolValue ?? true
        let showIcon = options["show_icon"]?.boolValue ?? true
        let color = options["color"]?.stringValue.flatMap { $0 == "state" ? nil : context.namedColor($0) } ?? context.stateColor(state, entityID: entityID)
        let name = context.name(options["name"], entityID: entityID)
        let stateText = state.map { context.client.displayState($0) } ?? String(localized: "Entität nicht gefunden")
        BadgeCapsule(icon: showIcon ? EntityIcon.symbol(icon: options["icon"]?.stringValue, state: state, entityID: entityID) : nil,
                     label: showName && showState ? name : nil,
                     text: showState ? stateText : showName ? name : nil,
                     iconColor: HAColor.isActive(state) ? color : .secondary) {
            context.perform(CardAction.parse(options["tap_action"], fallback: CardAction(kind: .moreInfo(entity: nil))), entity: entityID)
        }
    }
}

/// `type: alert` – coloured (and optionally pulsing) while the entity is in an alert state.
struct AlertBadge: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let options: JSONValue

    nonisolated static func activeStates(_ entityID: String) -> [String] {
        switch HAEntityID.domain(of: entityID) {
        case "alarm_control_panel": ["triggered"]
        case "cover": ["open"]
        case "lock": ["jammed", "unlocked", "open"]
        default: ["on"]
        }
    }

    var body: some View {
        let state = context.entities.state(entityID)
        let active = state.map { Self.activeStates(entityID).contains($0.state) } ?? false
        let colorName = active ? options["alert_color"]?.stringValue ?? "state" : options["clear_color"]?.stringValue ?? "none"
        let color: Color? = switch colorName {
        case "none": nil
        case "state": state.map { context.stateColor($0, entityID: entityID) }
        default: context.namedColor(colorName)
        }
        let showName = options["show_name"]?.boolValue ?? true
        let showState = options["show_state"]?.boolValue ?? true
        let name = context.name(options["name"], entityID: entityID)
        let content: String? = showState ? state.map { context.client.displayState($0) } : showName ? name : nil
        if state == nil {
            BadgeCapsule(icon: "exclamationmark.circle", label: entityID, text: String(localized: "Entität nicht gefunden"), color: .red)
        } else {
            BadgeCapsule(icon: options["show_icon"]?.boolValue == false ? nil : EntityIcon.symbol(icon: options["icon"]?.stringValue, state: state, entityID: entityID),
                         label: showState && showName ? name : nil, text: content, color: color,
                         pulse: active && options["pulse"]?.boolValue == true) {
                context.perform(CardAction.parse(options["tap_action"], fallback: CardAction(kind: .moreInfo(entity: nil))), entity: entityID)
            }
        }
    }
}

/// `type: shortcut` – an icon and text that runs its tap action.
struct ShortcutBadge: View {
    @Environment(DashboardContext.self) private var context
    let options: JSONValue

    var body: some View {
        let action = CardAction.parse(options["tap_action"], fallback: CardAction(kind: .none))
        let text = options["text"]?.stringValue?.trimmingCharacters(in: .whitespaces)
        BadgeCapsule(icon: EntityIcon.symbol(icon: options["icon"]?.stringValue ?? Self.defaultIcon(action), state: nil, entityID: nil),
                     label: nil, text: text?.isEmpty == false ? text : nil,
                     color: options["color"]?.stringValue.flatMap { context.namedColor($0) },
                     action: action.isNone ? nil : { context.perform(action, entity: nil) })
    }

    static func defaultIcon(_ action: CardAction) -> String {
        switch action.kind {
        case .navigate: "mdi:arrow-right"
        case .url: "mdi:open-in-new"
        case .performAction: "mdi:play"
        default: "mdi:gesture-tap-button"
        }
    }
}

/// `power-total`, `gas-total`, `water-total`: the current total from the energy sources' rates.
struct EnergyTotalBadge: View {
    @Environment(DashboardContext.self) private var context
    let kind: String
    let options: JSONValue

    /// `FLOW_RATE_TO_LMIN`
    nonisolated static let flowToLitresPerMinute: [String: Double] = [
        "m³/h": 1000 / 60, "m³/min": 1000, "m³/s": 60000, "ft³/min": 28.316846592, "L/h": 1.0 / 60, "L/min": 1, "L/s": 60,
        "gal/h": 3.785411784 / 60, "gal/min": 3.785411784, "gal/d": 3.785411784 / 1440,
    ]

    var body: some View {
        let collection = context.energyCollection(key: options["collection_key"]?.stringValue ?? "energy_\(context.dashboardPath)")
        Group {
            if let prefs = collection.prefs {
                let (icon, title, text) = values(prefs)
                BadgeCapsule(icon: icon, label: options["title"]?.stringValue ?? title, text: text)
            }
        }
        .energyCollection(collection)
    }

    private func values(_ prefs: EnergyPreferences) -> (String, String, String) {
        switch kind {
        case "power-total":
            let watts = Self.totalPower(prefs) { context.entities.state($0) }
            let text = watts >= 1000 ? "\((watts / 1000).formatted(.number.precision(.fractionLength(0...2)))) kW" : "\(watts.formatted(.number.precision(.fractionLength(0)))) W"
            return ("bolt.house.fill", String(localized: "Stromverbrauch"), text)
        default:
            let type: EnergyPreferences.SourceType = kind == "gas-total" ? .gas : .water
            let (value, unit) = Self.totalFlow(type, prefs) { context.entities.state($0) }
            return (type == .gas ? "flame.fill" : "drop.fill", type == .gas ? String(localized: "Gasdurchfluss") : String(localized: "Wasserdurchfluss"),
                    "\(value.formatted(.number.precision(.fractionLength(0...1)))) \(unit)")
        }
    }

    /// Watts from a power state, normalised by SI prefix (`getPowerFromState`).
    nonisolated static func watts(_ state: HAEntityState?) -> Double? {
        guard let state, let value = Double(state.state) else { return nil }
        switch state.attributes["unit_of_measurement"]?.stringValue {
        case "kW": return value * 1000
        case "MW": return value * 1_000_000
        case "mW": return value / 1000
        default: return value
        }
    }

    /// `_computeTotalPower`: the home rate if configured, else grid + solar + battery balance.
    nonisolated static func totalPower(_ prefs: EnergyPreferences, state: (String) -> HAEntityState?) -> Double {
        if let home = prefs.sources.first(where: { $0.type == .home && $0.statRate != nil }), let value = watts(state(home.statRate!)) {
            return max(0, value)
        }
        var total = 0.0
        for source in prefs.sources {
            guard let rate = source.statRate, let value = watts(state(rate)) else { continue }
            switch source.type {
            case .solar: total += max(0, value)
            case .grid, .battery: total += value
            default: break
            }
        }
        return max(0, total)
    }

    /// `computeTotalFlowRate`: rates summed in the unit of the first source.
    nonisolated static func totalFlow(_ type: EnergyPreferences.SourceType, _ prefs: EnergyPreferences, state: (String) -> HAEntityState?) -> (Double, String) {
        var target: String?
        var total = 0.0
        for source in prefs.sources where source.type == type {
            guard let rate = source.statRate, let entity = state(rate), let raw = Double(entity.state),
                  let unit = entity.attributes["unit_of_measurement"]?.stringValue else { continue }
            let value = max(0, raw)
            guard let current = target else { target = unit; total += value; continue }
            if unit == current { total += value; continue }
            if let from = flowToLitresPerMinute[unit], let to = flowToLitresPerMinute[current] { total += value * from / to } else { total += value }
        }
        return (max(0, total), target ?? "")
    }
}
