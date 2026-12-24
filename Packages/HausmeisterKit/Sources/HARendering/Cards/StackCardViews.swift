import HADashboard
import SwiftUI

/// `vertical-stack` / `horizontal-stack`.
struct StackCardView: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.dashboardLayout) private var layout
    let card: CardConfig
    let axis: Axis

    var body: some View {
        let children = CardVisibility.visibleCards(card.children, context: context, layout: layout)
        VStack(alignment: .leading, spacing: 8) {
            if let title = card["title"]?.stringValue {
                Text(title).font(.headline).padding(.horizontal, 4)
            }
            if axis == .vertical {
                VStack(spacing: 8) {
                    ForEach(children) { context.cardView(for: $0).fixedSize(horizontal: false, vertical: true) }
                }
            } else {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(children) { context.cardView(for: $0).frame(maxWidth: .infinity) }
                }
            }
        }
    }
}

/// `type: grid` card (not the section type): `columns` (default 3), `square` (default true).
struct GridCardView: View {
    @Environment(DashboardContext.self) private var context
    @Environment(\.dashboardLayout) private var layout
    let card: CardConfig

    var body: some View {
        let children = CardVisibility.visibleCards(card.children, context: context, layout: layout)
        let columns = max(1, card["columns"]?.intValue ?? 3)
        let square = card["square"]?.boolValue ?? true
        VStack(alignment: .leading, spacing: 8) {
            if let title = card["title"]?.stringValue {
                Text(title).font(.headline).padding(.horizontal, 4)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
                ForEach(children) { child in
                    if square {
                        context.cardView(for: child).aspectRatio(1, contentMode: .fit)
                    } else {
                        context.cardView(for: child)
                    }
                }
            }
        }
    }
}
