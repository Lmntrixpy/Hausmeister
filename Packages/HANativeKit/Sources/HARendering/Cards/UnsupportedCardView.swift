import HACore
import HADashboard
import SwiftUI

/// Native fallback for card types without a native implementation. Never crashes, shows
/// what is configured and – if the card has an entity – its live state.
struct UnsupportedCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        let state = card.entity.flatMap { context.entities.state($0) }
        VStack(alignment: .leading, spacing: 4) {
            Label(card.type, systemImage: card.isCustom ? "puzzlepiece.extension" : "square.dashed")
                .font(.footnote.weight(.semibold).monospaced())
                .foregroundStyle(card.isCustom ? .purple : .secondary)
                .lineLimit(1)
            Text(card.isCustom ? "Custom Card – Darstellung über die Frontend-Runtime folgt." : "Kartentyp wird noch nicht nativ unterstützt.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let state {
                Text("\(context.name(card["name"], entityID: card.entity)): \(context.client.displayState(state))")
                    .font(.caption)
                    .lineLimit(1)
            }
        }
        .frame(minHeight: 40)
        .cardSurface()
        .contentShape(Rectangle())
        .onTapGesture {
            if let entity = card.entity { context.perform(CardAction(kind: .moreInfo(entity: nil)), entity: entity) }
        }
    }
}
