import HACore
import HADashboard
import SwiftUI

/// `type: home-summary` – one summary of the home (lights, climate, security, media, maintenance,
/// energy, persons or alerts) as a tile, like `hui-home-summary-card`.
struct HomeSummaryCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        if let summary = HomeSummary(rawValue: card["summary"]?.stringValue ?? "") {
            if summary == .energy {
                EnergySummaryTile(card: card, collection: context.energyCollection(key: "energy_home_dashboard", today: true))
            } else {
                HomeSummaryTile(card: card, summary: summary, secondary: summary.text(context.summarySources,
                                                                                      alerts: HomeSummary.AlertEntity.list(card["alert_entities"])))
            }
        } else {
            HomeSummaryTile(card: card, summary: nil, secondary: card["summary"]?.stringValue.map { String(localized: "Unbekannte Zusammenfassung „\($0)“") })
        }
    }
}

/// Today's consumption from the home dashboard's energy collection.
private struct EnergySummaryTile: View {
    let card: CardConfig
    let collection: EnergyCollection

    var body: some View {
        let used = collection.data.map { EnergyConsumption($0.sums).total.usedTotal }
        HomeSummaryTile(card: card, summary: .energy, secondary: used.map { HomeSummary.consumptionShort($0) },
                        loading: collection.data == nil && !collection.notConfigured && collection.error == nil)
            .energyCollection(collection)
    }
}

private struct HomeSummaryTile: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let card: CardConfig
    let summary: HomeSummary?
    let secondary: String?
    var loading = false

    var body: some View {
        let vertical = card["vertical"]?.boolValue ?? false
        let color = summary.flatMap { context.namedColor($0.color) } ?? .secondary
        let symbol = card["icon"]?.stringValue.flatMap(EntityIcon.mdi) ?? Self.symbol(summary)
        let isAlert = summary == .alerts && secondary != nil
        let tap = CardAction.parse(card["tap_action"])
        let hold = CardAction.parse(card["hold_action"])
        let doubleTap = CardAction.parse(card["double_tap_action"])
        let interactive = !(tap.isNone && hold.isNone && doubleTap.isNone)

        let icon = EntityIconBadge(symbol: symbol, color: color, isActive: true)
        let texts = VStack(alignment: vertical ? .center : .leading, spacing: 1) {
            Text(summary?.label ?? String(localized: "Zusammenfassung"))
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            if loading {
                Text("Lädt …").font(.caption).foregroundStyle(.tertiary).redacted(reason: .placeholder)
            } else if let secondary, !secondary.isEmpty {
                Text(secondary)
                    .font(.caption)
                    .foregroundStyle(isAlert ? color : .secondary)
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }
        }
        Group {
            if vertical {
                VStack(spacing: 6) { icon; texts }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 10) { icon; texts; Spacer(minLength: 0) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CardSurface.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            // Active alerts: a pulsing tint over the card, like `ha-card.alert`.
            if isAlert {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(color.opacity(0.18))
                    .modifier(AlertPulse(enabled: !reduceMotion))
                    .allowsHitTesting(false)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture(count: 2) { if !doubleTap.isNone { context.perform(doubleTap, entity: nil) } }
        .onTapGesture { if !tap.isNone { context.perform(tap, entity: nil) } }
        .onLongPressGesture(minimumDuration: 0.5) { if !hold.isNone { context.perform(hold, entity: nil) } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(interactive ? .isButton : [])
        .animation(.snappy, value: secondary)
    }

    static func symbol(_ summary: HomeSummary?) -> String {
        switch summary {
        case .alerts: "exclamationmark.triangle.fill"
        case .light: "lightbulb.2.fill"
        case .climate: "thermometer.medium"
        case .security: "lock.shield.fill"
        case .mediaPlayers: "play.rectangle.on.rectangle.fill"
        case .maintenance: "wrench.and.screwdriver.fill"
        case .energy: "bolt.fill"
        case .persons: "person.2.fill"
        case nil: "questionmark.square.dashed"
        }
    }
}

private struct AlertPulse: ViewModifier {
    let enabled: Bool
    @State private var dim = false

    func body(content: Content) -> some View {
        content
            .opacity(enabled && dim ? 0.35 : 1)
            .onAppear {
                guard enabled else { return }
                withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) { dim = true }
            }
    }
}

extension DashboardContext {
    /// All entities and the registry, for summaries over the whole home.
    var summarySources: HomeSummary.Sources {
        let entities = entities
        return HomeSummary.Sources(entityIDs: entities.entityIDs, state: { entities.state($0) }, registry: client.registry)
    }
}
