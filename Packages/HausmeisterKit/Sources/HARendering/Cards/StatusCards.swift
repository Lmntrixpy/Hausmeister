import HACore
import HADashboard
import SwiftUI

/// `type: empty-state` – icon, title, text and action buttons (used by generated dashboards).
struct EmptyStateCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let contentOnly = card["content_only"]?.boolValue ?? false
        let content = VStack(spacing: 12) {
            if let icon = card["icon"]?.stringValue {
                Image(systemName: EntityIcon.symbol(icon: icon, state: nil, entityID: nil))
                    .font(.system(size: 44))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(card["icon_color"]?.stringValue.flatMap(HAColor.named) ?? .secondary)
            }
            if let title = card["title"]?.stringValue {
                Text(title).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
            }
            if let text = card["content"]?.stringValue {
                Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            let buttons = card["buttons"]?.arrayValue ?? []
            if !buttons.isEmpty {
                HStack(spacing: 10) {
                    ForEach(Array(buttons.enumerated()), id: \.offset) { _, button in
                        actionButton(button)
                    }
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity)
        .padding(.vertical, contentOnly ? 40 : 16)

        if contentOnly { content } else { content.cardSurface(padding: 16) }
    }

    @ViewBuilder
    private func actionButton(_ button: JSONValue) -> some View {
        let label = Label {
            Text(button["text"]?.stringValue ?? "")
        } icon: {
            if let icon = button["icon"]?.stringValue { Image(systemName: EntityIcon.symbol(icon: icon, state: nil, entityID: nil)) }
        }
        let action = { context.perform(CardAction.parse(button["tap_action"], fallback: CardAction(kind: .none)), entity: nil) }
        if button["appearance"]?.stringValue == "filled" || button["appearance"]?.stringValue == "accent" {
            Button(action: action) { label }.buttonStyle(.borderedProminent)
        } else {
            Button(action: action) { label }.buttonStyle(.bordered)
        }
    }
}

/// `type: starting` – shown by generated dashboards while Home Assistant is starting.
struct StartingCardView: View {
    var body: some View {
        VStack(spacing: 16) {
            ProgressView().controlSize(.large)
            Text("Home Assistant wird gestartet, bitte warten …").foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 240)
    }
}

/// `type: recovery-mode` – Home Assistant runs in recovery mode. The frontend embeds the error
/// log, which needs admin rights and the log API; the app points to it instead.
struct RecoveryModeCardView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Wiederherstellungsmodus aktiviert", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(Color.accentColor)
            Text("Home Assistant ist beim Laden deiner Konfiguration auf Probleme gestoßen und wird jetzt im Wiederherstellungsmodus ausgeführt. Wirf einen Blick auf das Fehlerprotokoll, um zu sehen, was schiefgelaufen ist.")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(padding: 16)
    }
}

/// `type: error` – a card config the frontend could not build.
struct ErrorCardView: View {
    let card: CardConfig

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(card["error"]?.stringValue ?? String(localized: "Konfigurationsfehler"), systemImage: "exclamationmark.octagon.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.red)
            if let message = card["message"]?.stringValue {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(padding: 12)
    }
}

/// `footer` / `header` of an entities card: `buttons` (round entity buttons), `graph`
/// (sparkline of one entity) or `picture`.
struct CardHeaderFooterView: View {
    @Environment(DashboardContext.self) private var context
    let config: JSONValue

    var body: some View {
        switch config["type"]?.stringValue {
        case "buttons":
            let rows = (config["entities"]?.arrayValue ?? []).compactMap(EntityRowConfig.init)
            HStack(spacing: 4) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    if let id = row.entity { HeaderFooterButton(row: row, entityID: id) }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 6)
        case "graph":
            if let entity = config["entity"]?.stringValue {
                HeaderFooterGraph(entityID: entity, hours: config["hours_to_show"]?.doubleValue ?? 24,
                                  detail: config["detail"]?.intValue ?? 1,
                                  limitMin: config["limits"]?["min"]?.doubleValue, limitMax: config["limits"]?["max"]?.doubleValue)
                    .frame(height: 50)
            }
        case "picture":
            if let image = config["image"]?.stringValue {
                RemoteImage(path: image, contentMode: .fit)
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .onTapGesture {
                        context.perform(CardAction.parse(config["tap_action"], fallback: CardAction(kind: .none)), entity: nil)
                    }
                    .accessibilityLabel(config["alt_text"]?.stringValue ?? "")
            }
        default:
            EmptyView()
        }
    }
}

/// One button of a `buttons` header/footer: icon (state coloured) and optional name.
private struct HeaderFooterButton: View {
    @Environment(DashboardContext.self) private var context
    let row: EntityRowConfig
    let entityID: String

    var body: some View {
        let state = context.entities.state(entityID)
        let showIcon = row.raw["show_icon"]?.boolValue ?? true
        let showName = row.raw["show_name"]?.boolValue ?? false
        // Like the frontend: scenes, scripts and buttons run, everything else toggles or opens details.
        let domain = HAEntityID.domain(of: entityID)
        let fallback: CardAction = ["scene", "script", "button", "input_button"].contains(domain) || ToggleResolver.toggleDomains.contains(domain)
            ? CardAction(kind: .toggle) : CardAction(kind: .moreInfo(entity: nil))
        let tap = CardAction.parse(row.raw["tap_action"], fallback: fallback)
        let hold = CardAction.parse(row.raw["hold_action"], fallback: CardAction(kind: .moreInfo(entity: nil)))

        Button { context.perform(tap, entity: entityID) } label: {
            VStack(spacing: 4) {
                if showIcon {
                    Image(systemName: EntityIcon.symbol(icon: row.icon, state: state, entityID: entityID))
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(HAColor.isActive(state) ? context.stateColor(state, entityID: entityID) : .secondary)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(.quaternary.opacity(0.6)))
                }
                if showName {
                    Text(context.name(row.raw["name"], entityID: entityID)).font(.caption).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PressableButtonStyle())
        .simultaneousGesture(LongPressGesture().onEnded { _ in context.perform(hold, entity: entityID) })
        .accessibilityLabel(context.name(row.raw["name"], entityID: entityID))
    }
}

/// `graph` header/footer: a sparkline of an entity's history.
private struct HeaderFooterGraph: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let hours: Double
    let detail: Int
    let limitMin: Double?
    let limitMax: Double?
    @State private var buckets: [Double?] = []

    var body: some View {
        SparkLine(values: buckets, color: .accentColor, limitMin: limitMin, limitMax: limitMax)
            .task(id: "\(entityID)|\(hours)|\(detail)|\(context.client.connectionEpoch)") {
                while !Task.isCancelled {
                    let end = Date(), start = end.addingTimeInterval(-hours * 3600)
                    if let history = try? await context.client.history(entityIDs: [entityID], start: start, end: end) {
                        buckets = SensorGraphModel.buckets(history[entityID] ?? [], start: start, end: end, hoursToShow: hours, detail: detail)
                    }
                    try? await Task.sleep(for: .seconds(300))
                }
            }
    }
}
