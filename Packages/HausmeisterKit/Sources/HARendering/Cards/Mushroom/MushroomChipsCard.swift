import HACore
import HADashboard
import SwiftUI

/// `custom:mushroom-chips-card`: a row of small pills.
struct MushroomChipsCard: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.dashboardLayout) private var layout
    let card: CardConfig

    var body: some View {
        let chips = card["chips"]?.arrayValue ?? []
        let alignment: HorizontalAlignment = switch card["alignment"]?.stringValue {
        case "center": .center
        case "end": .trailing
        default: .leading
        }
        FlowLayout(spacing: 8, alignment: alignment) {
            ForEach(Array(chips.enumerated()), id: \.offset) { _, chip in
                MushroomChip(config: chip)
            }
        }
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
    }
}

struct MushroomChip: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.dashboardLayout) private var layout
    @Environment(\.dismiss) private var dismiss
    let config: JSONValue

    var body: some View {
        let type = config["type"]?.stringValue ?? "entity"
        let entityID = config["entity"]?.stringValue
        let state = entityID.flatMap { context.entities.state($0) }

        switch type {
        case "spacer":
            Spacer(minLength: 0).frame(maxWidth: .infinity)
        case "conditional":
            let conditions = VisibilityCondition.parse(config["conditions"]?.arrayValue ?? [])
            if VisibilityCondition.allMet(conditions, in: context.conditionContext(width: layout.width, viewColumns: layout.viewColumns)), let chip = config["chip"] {
                MushroomChip(config: chip)
            }
        case "back":
            pill(symbol: config["icon"]?.stringValue.map { EntityIcon.symbol(icon: $0, state: nil, entityID: nil) } ?? "chevron.left", color: nil, text: nil) {
                dismiss()
            }
        case "action", "menu":
            pill(symbol: EntityIcon.symbol(icon: config["icon"]?.stringValue ?? (type == "menu" ? "mdi:menu" : "mdi:flash"), state: nil, entityID: nil),
                 color: config["icon_color"]?.stringValue.flatMap(HAColor.named), text: nil) {
                context.perform(CardAction.parse(config["tap_action"]), entity: nil)
            }
        case "template":
            LiveTemplates(templates: templateFields, variables: ["config": config, "entity": entityID.map(JSONValue.string) ?? .null]) { values in
                let icon = values["icon"]?.trimmingCharacters(in: .whitespacesAndNewlines)
                pill(symbol: icon?.isEmpty == false ? EntityIcon.symbol(icon: icon, state: state, entityID: entityID) : nil,
                     color: values["icon_color"].flatMap { context.namedColor($0.trimmingCharacters(in: .whitespacesAndNewlines)) },
                     text: values["content"].flatMap { $0.isEmpty ? nil : $0 }) {
                    context.perform(CardAction.parse(config["tap_action"], fallback: entityID == nil ? .none : CardAction(kind: .moreInfo(entity: nil))), entity: entityID)
                }
            }
        case "weather":
            pill(symbol: EntityIcon.symbol(icon: nil, state: state, entityID: entityID), color: nil, text: weatherText(state)) {
                context.perform(CardAction.parse(config["tap_action"], fallback: CardAction(kind: .moreInfo(entity: nil))), entity: entityID)
            }
        default: // entity, light, alarm-control-panel
            let active = entityID.map { context.pendingToggles[$0] ?? HAColor.isActive(state) } ?? false
            let color = entityColor(type: type, active: active, state: state, entityID: entityID)
            let name = context.name(config["name"], entityID: entityID)
            let text: String? = switch config["content_info"]?.stringValue ?? "state" {
            case "name": name
            case "none": nil
            case "last-changed": state?.lastChanged?.formatted(.relative(presentation: .named))
            case "last-updated": state?.lastUpdated?.formatted(.relative(presentation: .named))
            default: state.map { context.client.displayState($0) }
            }
            let fallback: CardAction.Kind = type == "light" ? .toggle : .moreInfo(entity: nil)
            pill(symbol: EntityIcon.symbol(icon: config["icon"]?.stringValue, state: state, entityID: entityID), color: color, text: text) {
                context.perform(CardAction.parse(config["tap_action"], fallback: CardAction(kind: fallback)), entity: entityID)
            }
            .onLongPressGesture { context.perform(CardAction.parse(config["hold_action"], fallback: CardAction(kind: .moreInfo(entity: nil))), entity: entityID) }
        }
    }

    private var templateFields: [String: String] {
        var templates: [String: String] = [:]
        for key in ["content", "icon", "icon_color"] { if let v = config[key]?.stringValue { templates[key] = v } }
        return templates
    }

    private func weatherText(_ state: HAEntityState?) -> String? {
        var parts: [String] = []
        if config["show_conditions"]?.boolValue ?? true, let state { parts.append(context.client.displayState(state)) }
        if config["show_temperature"]?.boolValue ?? true, let temperature = state?.attributes["temperature"]?.doubleValue {
            let unit = state?.attributes["temperature_unit"]?.stringValue ?? "°C"
            parts.append("\(temperature.formatted(.number.precision(.fractionLength(0...1)))) \(unit)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ⸱ ")
    }

    private func entityColor(type: String, active: Bool, state: HAEntityState?, entityID: String?) -> Color? {
        if let named = config["icon_color"]?.stringValue.flatMap(HAColor.named) { return named }
        guard type == "light" || type == "alarm-control-panel", active else { return nil }
        if type == "light", config["use_light_color"]?.boolValue != true { return context.namedColor("amber") }
        return context.stateColor(state, entityID: entityID ?? "")
    }

    private func pill(symbol: String?, color: Color?, text: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(color ?? .primary)
                }
                if let text {
                    Text(text).font(.footnote.weight(.semibold)).lineLimit(1).contentTransition(.numericText())
                }
            }
            .padding(.horizontal, text == nil ? 10 : 12)
            .frame(minWidth: 36, minHeight: 36)
            .background(CardSurface.background, in: Capsule())
            .overlay(Capsule().strokeBorder(.separator.opacity(0.4)))
        }
        .buttonStyle(PressableButtonStyle())
        .foregroundStyle(.primary)
    }
}
