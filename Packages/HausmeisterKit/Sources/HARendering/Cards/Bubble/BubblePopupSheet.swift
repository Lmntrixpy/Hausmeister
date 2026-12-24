import HACore
import HADashboard
import SwiftUI

/// Native sheet for a Bubble Card pop-up: header (icon, name, entity toggle) and its cards.
struct BubblePopupSheet: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.dismiss) private var dismiss
    let popup: BubblePopup?
    let hash: String

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                ScrollView {
                    if let popup {
                        let layout = DashboardLayoutInfo(width: proxy.size.width, viewColumns: 1)
                        VStack(spacing: 8) {
                            ForEach(CardVisibility.visibleCards(popup.cards, context: context, layout: layout)) { card in
                                context.cardView(for: card)
                                    .frame(minHeight: CardSizing.size(of: card).fixedHeight)
                            }
                        }
                        .padding()
                        .environment(\.dashboardLayout, layout)
                    } else {
                        ContentUnavailableView("Pop-up nicht gefunden", systemImage: "rectangle.dashed", description: Text(hash))
                    }
                }
            }
            .background(CardSurface.groupedBackground)
            .navigationTitle(popup?.title ?? "")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if let entity = popup?.entity {
                    ToolbarItem(placement: .cancellationAction) {
                        let state = context.entities.state(entity)
                        Button { context.toggle(entity) } label: {
                            Image(systemName: EntityIcon.symbol(icon: popup?.icon, state: state, entityID: entity))
                                .foregroundStyle(HAColor.isActive(state) ? context.stateColor(state, entityID: entity) : .secondary)
                        }
                        .accessibilityLabel("Umschalten")
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

extension CardGridSize {
    /// Height of fixed-row cards (`rows × 56 + (rows − 1) × 8`), nil for auto.
    var fixedHeight: CGFloat? {
        guard case .count(let rows) = rows else { return nil }
        return CGFloat(rows) * GridOptions.rowHeight + CGFloat(rows - 1) * GridOptions.gap
    }
}
