import HACore
import HADashboard
import SwiftUI

/// `type: entities` – a list of entity rows with native controls.
struct EntitiesCardView: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.dashboardLayout) private var layout
    let card: CardConfig

    var body: some View {
        let rows = (card["entities"]?.arrayValue ?? []).compactMap(EntityRowConfig.init)
        let visibleRows = rows.filter { row in
            row.visibility.isEmpty || VisibilityCondition.allMet(
                VisibilityCondition.parse(row.visibility),
                in: context.conditionContext(width: layout.width, viewColumns: layout.viewColumns, hostEntity: row.entity)
            )
        }
        let toggleable = visibleRows.compactMap(\.entity).filter { ToggleResolver.toggleDomains.contains(HAEntityID.domain(of: $0)) }
        let showHeaderToggle = (card["show_header_toggle"]?.boolValue ?? true) && toggleable.count > 1

        VStack(alignment: .leading, spacing: 0) {
            if let header = card["header"] {
                CardHeaderFooterView(config: header).padding(.bottom, 8)
            }
            if card["title"] != nil || showHeaderToggle {
                HStack {
                    if let icon = card["icon"]?.stringValue {
                        Image(systemName: EntityIcon.symbol(icon: icon, state: nil, entityID: nil))
                    }
                    Text(card["title"]?.stringValue ?? "").font(.headline)
                    Spacer()
                    if showHeaderToggle {
                        let allOn = toggleable.allSatisfy { context.displayedIsOn($0) }
                        Toggle("Alle", isOn: Binding(get: { allOn }, set: { on in
                            for id in toggleable where context.displayedIsOn(id) != on { context.toggle(id) }
                        }))
                        .labelsHidden()
                    }
                }
                .padding(.bottom, 8)
            }
            ForEach(Array(visibleRows.enumerated()), id: \.offset) { _, row in
                EntityRowView(row: row, stateColor: card["state_color"]?.boolValue)
            }
            if let footer = card["footer"] {
                CardHeaderFooterView(config: footer)
            }
        }
        .cardSurface(padding: 14)
    }
}

/// One row of an entities card (string or object form).
struct EntityRowConfig {
    let entity: String?
    let type: String?
    let name: String?
    let icon: String?
    let secondaryInfo: String?
    let visibility: [JSONValue]
    let raw: JSONValue

    init?(_ json: JSONValue) {
        if let id = json.stringValue {
            self.init(entity: id, raw: ["entity": .string(id)])
        } else if json.objectValue != nil {
            self.init(entity: json["entity"]?.stringValue, raw: json)
        } else {
            return nil
        }
    }

    private init(entity: String?, raw: JSONValue) {
        self.entity = entity
        self.raw = raw
        type = raw["type"]?.stringValue
        name = raw["name"]?.stringValue
        icon = raw["icon"]?.stringValue
        secondaryInfo = raw["secondary_info"]?.stringValue
        visibility = raw["visibility"]?.arrayValue ?? []
    }
}

struct EntityRowView: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.dashboardLayout) private var layout
    let row: EntityRowConfig
    let stateColor: Bool?

    var body: some View {
        switch row.type {
        case "divider":
            Divider().padding(.vertical, 6)
        case "section":
            Text(row.raw["label"]?.stringValue ?? "")
                .font(.subheadline.weight(.semibold))
                .padding(.top, 10).padding(.bottom, 2)
        case "weblink":
            if let url = row.raw["url"]?.stringValue.flatMap(URL.init(string:)) {
                Button { context.openURL(url) } label: {
                    Label(row.name ?? url.absoluteString, systemImage: "link")
                }
                .buttonStyle(.borderless)
                .frame(minHeight: 40)
            }
        case "attribute":
            AttributeRowView(row: row)
        case "text":
            TextRowView(row: row)
        case "buttons":
            CardHeaderFooterView(config: ["type": "buttons", "entities": row.raw["entities"] ?? []]).padding(.vertical, 4)
        case "button", "call-service":
            ActionButtonRowView(row: row)
        case "conditional":
            // `hui-conditional-row`: the inner row while every condition holds.
            if let inner = row.raw["row"].flatMap(EntityRowConfig.init),
               VisibilityCondition.allMet(VisibilityCondition.parse(row.raw["conditions"]?.arrayValue ?? []),
                                          in: context.conditionContext(width: layout.width, viewColumns: layout.viewColumns, hostEntity: inner.entity)) {
                EntityRowView(row: inner, stateColor: stateColor)
            }
        case "cast":
            // Google Cast needs the Cast SDK of a Chromium browser; the frontend hides the row without it.
            EmptyView()
        default:
            if let entityID = row.entity {
                entityRow(entityID)
            }
        }
    }

    @ViewBuilder
    private func entityRow(_ entityID: String) -> some View {
        let state = context.entities.state(entityID)
        let domain = EntityRowKind.domain(type: row.type, entityID: entityID)
        let colorize = stateColor ?? ToggleResolver.toggleDomains.contains(domain)
        let active = context.pendingToggles[entityID] ?? HAColor.isActive(state)
        let name = context.name(row.raw["name"], entityID: entityID)
        let symbol = EntityIcon.symbol(icon: row.icon, state: state, entityID: entityID)
        let tapAction = CardAction.parse(row.raw["tap_action"], fallback: CardAction(kind: .moreInfo(entity: nil)))

        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(colorize && active ? context.stateColor(state, entityID: entityID) : .secondary)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).lineLimit(1)
                if let secondary = secondaryText(state) {
                    Text(secondary).font(.caption).foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { context.perform(tapAction, entity: entityID) }
            Spacer(minLength: 8)
            control(entityID: entityID, domain: domain, state: state)
        }
        .frame(minHeight: 40)
        .opacity(state == nil || state?.isUnavailable == true ? 0.6 : 1)
        .onChange(of: state) { context.stateDidChange(entityID) }
    }

    @ViewBuilder
    private func control(entityID: String, domain: String, state: HAEntityState?) -> some View {
        let available = state != nil && state?.isUnavailable == false
        switch domain {
        case "simple":
            Text(state.map { context.client.displayState($0) } ?? "—").foregroundStyle(.secondary)
        case _ where EntityRowKind.toggleDomains.contains(domain) && available:
            Toggle(row.name ?? state?.friendlyName ?? entityID, isOn: Binding(
                get: { context.displayedIsOn(entityID) },
                set: { _ in context.toggle(entityID) }
            ))
            .labelsHidden()
        case "scene", "script", "button", "input_button":
            let title = domain == "scene" ? String(localized: "Aktivieren") : domain == "script" ? String(localized: "Ausführen") : String(localized: "Drücken")
            Button(title) {
                if domain == "script" {
                    context.run(HAServiceCall(domain: "script", service: "turn_on", entityID: entityID), entity: entityID)
                } else {
                    context.toggle(entityID)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!available)
        case "lock" where available:
            Button(state?.state == "locked" ? "Entriegeln" : "Verriegeln") { context.toggle(entityID) }
                .buttonStyle(.bordered).controlSize(.small)
        default:
            if let state, available {
                DomainRowControl(row: row, entityID: entityID, domain: domain, state: state)
            } else {
                Text(state.map { context.client.displayState($0) } ?? "—").foregroundStyle(.secondary)
            }
        }
    }

    private func secondaryText(_ state: HAEntityState?) -> String? {
        guard let state, let info = row.secondaryInfo else { return nil }
        switch info {
        case "last-changed": return state.lastChanged?.formatted(.relative(presentation: .named))
        case "last-updated": return state.lastUpdated?.formatted(.relative(presentation: .named))
        case "entity-id": return state.entityID
        case "brightness": return state.attributes["brightness"]?.doubleValue.map { "\(Int(($0 / 255 * 100).rounded())) %" }
        case "position": return state.attributes["current_position"]?.intValue.map { "\($0) %" }
        case "tilt-position": return state.attributes["current_tilt_position"]?.intValue.map { "\($0) %" }
        case "last-triggered": return state.attributes["last_triggered"]?.stringValue.flatMap(HADate.parse)?.formatted(.relative(presentation: .named))
            ?? String(localized: "Noch nie ausgeführt")
        default: return state.attributes[info]?.stringCoerced
        }
    }
}
