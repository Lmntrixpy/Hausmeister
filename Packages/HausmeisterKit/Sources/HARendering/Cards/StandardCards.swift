import HACore
import HADashboard
import SwiftUI

// MARK: - Glance

/// `type: glance` – a compact grid of entities: name, icon and state per column.
struct GlanceCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let rows = (card["entities"]?.arrayValue ?? []).compactMap(EntityRowConfig.init).filter { $0.entity != nil }
        let columns = max(1, card["columns"]?.intValue ?? min(rows.count, 5))
        let showName = card["show_name"]?.boolValue ?? true
        let showIcon = card["show_icon"]?.boolValue ?? true
        let showState = card["show_state"]?.boolValue ?? true
        let stateColor = card["state_color"]?.boolValue ?? true

        VStack(alignment: .leading, spacing: 10) {
            if let title = card["title"]?.stringValue {
                Text(title).font(.headline)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: columns), spacing: 12) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GlanceItem(row: row, showName: showName, showIcon: showIcon, showState: showState, stateColor: stateColor)
                }
            }
        }
        .cardSurface(padding: 14)
    }
}

private struct GlanceItem: View {
    @Environment(DashboardContext.self) private var context
    let row: EntityRowConfig
    let showName: Bool
    let showIcon: Bool
    let showState: Bool
    let stateColor: Bool

    var body: some View {
        let entityID = row.entity ?? ""
        let state = context.entities.state(entityID)
        let tap = CardAction.parse(row.raw["tap_action"], fallback: CardAction(kind: .moreInfo(entity: nil)))
        VStack(spacing: 4) {
            if showName && row.raw["show_name"]?.boolValue != false {
                Text(context.name(row.raw["name"], entityID: entityID))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if showIcon && row.raw["show_icon"]?.boolValue != false {
                Image(systemName: EntityIcon.symbol(icon: row.icon, state: state, entityID: entityID))
                    .font(.title2)
                    .foregroundStyle(stateColor && HAColor.isActive(state) ? context.stateColor(state, entityID: entityID) : .secondary)
                    .frame(height: 28)
                    .contentTransition(.symbolEffect(.replace))
            }
            if showState && row.raw["show_state"]?.boolValue != false {
                Text(state.map { context.client.displayState($0) } ?? "—")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .contentTransition(.numericText())
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { context.perform(tap, entity: entityID) }
        .onLongPressGesture { context.perform(CardAction.parse(row.raw["hold_action"], fallback: CardAction(kind: .moreInfo(entity: nil))), entity: entityID) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Light

/// `type: light` – round brightness control; the bulb in the middle switches the light.
struct LightCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    @State private var dragging: Double?

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let isOn = context.displayedIsOn(entityID)
        let brightness = state?.attributes["brightness"]?.doubleValue.map { ($0 / 255 * 100).rounded() }
        let shown = dragging ?? (isOn ? brightness ?? 100 : 0)
        let supportsBrightness = state.map(LightFeatures.supportsBrightness) ?? false
        let color = isOn ? context.stateColor(state, entityID: entityID) : .secondary
        let name = context.name(card["name"], entityID: entityID)

        VStack(spacing: 6) {
            HStack {
                Spacer()
                Button {
                    context.perform(CardAction(kind: .moreInfo(entity: nil)), entity: entityID)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Details")
            }
            ZStack {
                ThermostatRing(range: 0...100, target: supportsBrightness ? shown : nil, current: nil, color: color, isEnabled: supportsBrightness && state != nil) { value, ended in
                    let rounded = max(1, value.rounded())
                    dragging = ended ? nil : rounded
                    if ended {
                        context.run(HAServiceCall(domain: "light", service: "turn_on", entityID: entityID, data: ["brightness_pct": .number(rounded)]), entity: entityID)
                    }
                }
                VStack(spacing: 4) {
                    Button {
                        context.toggle(entityID)
                    } label: {
                        Image(systemName: EntityIcon.symbol(icon: card["icon"]?.stringValue, state: state, entityID: entityID))
                            .font(.system(size: 34))
                            .foregroundStyle(color)
                            .frame(width: 64, height: 64)
                            .background(color.opacity(isOn ? 0.18 : 0.08), in: Circle())
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityLabel(isOn ? "Ausschalten" : "Einschalten")
                    Text(isOn ? (supportsBrightness ? "\(Int(shown)) %" : state.map { context.client.displayState($0) } ?? String(localized: "Ein")) : state.map { context.client.displayState($0) } ?? "—")
                        .font(.headline.monospacedDigit())
                        .contentTransition(.numericText())
                }
            }
            .frame(maxWidth: 220, maxHeight: .infinity)
            .aspectRatio(1, contentMode: .fit)
            Text(name).font(.subheadline.weight(.medium)).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .cardSurface(padding: 12)
        .onChange(of: state) { context.stateDidChange(entityID) }
    }
}

enum LightFeatures {
    /// Brightness is supported unless the light only knows on/off (`supported_color_modes`).
    static func supportsBrightness(_ state: HAEntityState) -> Bool {
        guard let modes = state.attributes["supported_color_modes"]?.arrayValue?.compactMap(\.stringValue) else {
            return state.attributes["brightness"] != nil
        }
        return modes.contains { $0 != "onoff" }
    }
}

// MARK: - Humidifier

/// `type: humidifier` – target humidity ring, current humidity, power and mode.
struct HumidifierCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    @State private var dragging: Double?

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let isOn = state?.state == "on"
        let minHumidity = state?.attributes["min_humidity"]?.doubleValue ?? 0
        let maxHumidity = state?.attributes["max_humidity"]?.doubleValue ?? 100
        let target = dragging ?? state?.attributes["humidity"]?.doubleValue
        let current = state?.attributes["current_humidity"]?.doubleValue
        let color = isOn ? (context.namedColor("blue") ?? .blue) : .secondary
        let modes = state?.attributes["available_modes"]?.arrayValue?.compactMap(\.stringValue) ?? []

        VStack(spacing: 8) {
            HStack {
                Text(context.name(card["name"], entityID: entityID)).font(.headline).lineLimit(1)
                Spacer()
                Button {
                    context.perform(CardAction(kind: .moreInfo(entity: nil)), entity: entityID)
                } label: { Image(systemName: "ellipsis.circle") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Details")
            }
            ZStack {
                ThermostatRing(range: minHumidity...max(maxHumidity, minHumidity + 1), target: target, current: current, color: color, isEnabled: isOn) { value, ended in
                    let rounded = value.rounded()
                    dragging = ended ? nil : rounded
                    if ended {
                        context.run(HAServiceCall(domain: "humidifier", service: "set_humidity", entityID: entityID, data: ["humidity": .number(rounded)]), entity: entityID)
                    }
                }
                VStack(spacing: 2) {
                    Text(state?.attributes["action"]?.stringValue.map(Self.actionText) ?? (isOn ? String(localized: "Ein") : String(localized: "Aus")))
                        .font(.caption).foregroundStyle(.secondary)
                    Text(target.map { "\(Int($0)) %" } ?? "—")
                        .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText())
                    if let current {
                        Label("\(Int(current.rounded())) %", systemImage: "humidity")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: 240, maxHeight: .infinity)
            .aspectRatio(1, contentMode: .fit)
            HStack(spacing: 10) {
                ControlButton(symbol: "power", tint: color, isActive: isOn, label: isOn ? String(localized: "Ausschalten") : String(localized: "Einschalten")) {
                    context.run(HAServiceCall(domain: "humidifier", service: isOn ? "turn_off" : "turn_on", entityID: entityID), entity: entityID)
                }
                .frame(width: 56)
                if !modes.isEmpty {
                    Menu {
                        ForEach(modes, id: \.self) { mode in
                            Button(mode) {
                                context.run(HAServiceCall(domain: "humidifier", service: "set_mode", entityID: entityID, data: ["mode": .string(mode)]), entity: entityID)
                            }
                        }
                    } label: {
                        Label(state?.attributes["mode"]?.stringValue ?? String(localized: "Modus"), systemImage: "slider.horizontal.3")
                            .font(.subheadline.weight(.medium))
                            .frame(minHeight: 42)
                            .padding(.horizontal, 14)
                            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
            if let features = card["features"]?.arrayValue, !features.isEmpty {
                CardFeaturesView(features: features, entityID: entityID,
                                 tint: TileStyle.featureTint(card: card, state: state, entityID: entityID, context: context))
            }
        }
        .cardSurface(padding: 14)
    }
}

extension HumidifierCardView {
    /// `hvac_action`-style values of a humidifier (`action` attribute).
    nonisolated static func actionText(_ action: String) -> String {
        switch action {
        case "humidifying": String(localized: "Befeuchten")
        case "drying": String(localized: "Entfeuchten")
        case "idle": String(localized: "Untätig")
        case "off": String(localized: "Aus")
        default: action
        }
    }
}

// MARK: - Conditional & entity filter

/// `type: conditional` – shows its card while all conditions hold. Hidden cards are removed
/// from the layout by `CardVisibility`, so this view only renders the inner card.
struct ConditionalCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        if let child = card.children.first {
            context.cardView(for: child)
        }
    }
}

/// `type: entity-filter` – the inner card (default: entities) with only the entities whose
/// state passes `state_filter` or `conditions`.
struct EntityFilterCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        if let inner = EntityFilter.innerCard(card, context: context) {
            context.cardView(for: inner)
        }
    }
}

enum EntityFilter {
    @MainActor
    static func matching(_ card: CardConfig, context: DashboardContext) -> [JSONValue] {
        matching(card.raw, context: context)
    }

    /// The `entities` of an entity-filter card or badge that pass its filter.
    @MainActor
    static func matching(_ config: JSONValue, context: DashboardContext) -> [JSONValue] {
        let globalFilter = config["state_filter"]?.arrayValue
        let globalConditions = config["conditions"]?.arrayValue
        return (config["entities"]?.arrayValue ?? []).filter { entry in
            let entityID = entry.stringValue ?? entry["entity"]?.stringValue
            guard let entityID, let state = context.entities.state(entityID) else { return false }
            if let conditions = entry["conditions"]?.arrayValue ?? globalConditions {
                return VisibilityCondition.allMet(VisibilityCondition.parse(conditions), in: context.conditionContext(width: 0, viewColumns: nil, hostEntity: entityID))
            }
            guard let filters = entry["state_filter"]?.arrayValue ?? globalFilter else { return true }
            return filters.contains { StateFilter.matches(state, filter: $0) }
        }
    }

    @MainActor
    static func innerCard(_ card: CardConfig, context: DashboardContext) -> CardConfig? {
        let entities = matching(card, context: context)
        var inner = card["card"]?.objectValue ?? ["type": "entities"]
        if inner["type"] == nil { inner["type"] = "entities" }
        inner["entities"] = .array(entities)
        return DashboardParser().card(from: .object(inner), parent: card.id.appending("filter"))
    }

    @MainActor
    static func isHidden(_ card: CardConfig, context: DashboardContext) -> Bool {
        card["show_empty"]?.boolValue == false && matching(card, context: context).isEmpty
    }
}

/// `evaluateStateFilter` of the frontend.
enum StateFilter {
    static func matches(_ state: HAEntityState, filter: JSONValue) -> Bool {
        if filter.objectValue == nil {
            return filter.stringCoerced == state.state
        }
        let value = filter["attribute"]?.stringValue.flatMap { state.attributes[$0]?.stringCoerced } ?? state.state
        let operand = filter["value"]
        switch filter["operator"]?.stringValue ?? "==" {
        case "==": return value == operand?.stringCoerced
        case "!=": return value != operand?.stringCoerced
        case "<", "<=", ">", ">=":
            guard let lhs = Double(value), let rhs = operand?.doubleValue ?? operand?.stringValue.flatMap(Double.init) else { return false }
            switch filter["operator"]?.stringValue {
            case "<": return lhs < rhs
            case "<=": return lhs <= rhs
            case ">": return lhs > rhs
            default: return lhs >= rhs
            }
        case "in": return (operand?.arrayValue?.compactMap(\.stringCoerced) ?? []).contains(value)
        case "not in": return !(operand?.arrayValue?.compactMap(\.stringCoerced) ?? []).contains(value)
        case "regex":
            guard let pattern = operand?.stringValue, let regex = try? Regex(pattern) else { return false }
            return value.contains(regex)
        default: return false
        }
    }
}
