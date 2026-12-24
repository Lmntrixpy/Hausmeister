import HADashboard
import SwiftUI

/// A SwiftUI `Layout` reproducing a CSS grid with explicit placements:
/// - columns of equal width with a column gap,
/// - rows sized to their content (`grid-auto-rows: auto`), or fixed-height items
///   (`fit-rows`: rows × rowHeight + (rows − 1) × rowGap),
/// - items stretched to the height of the rows they span (`align-items: stretch`).
///
/// Placements come from `GridAutoPlacement`; each subview carries its placement via
/// `.gridPlacement(_:fixedRows:)`.
struct GridTrackLayout: Layout {
    let columns: Int
    let columnGap: CGFloat
    let rowGap: CGFloat
    /// Height of one grid row for fixed-row items (56 in grid sections).
    let rowHeight: CGFloat

    struct Cache {
        var width: CGFloat = -1
        var rowHeights: [CGFloat] = []
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache = Cache()
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let width = proposal.width ?? 400
        let heights = rowHeights(width: width, subviews: subviews, cache: &cache)
        let total = heights.reduce(0, +) + CGFloat(max(0, heights.count - 1)) * rowGap
        return CGSize(width: width, height: total)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let heights = rowHeights(width: bounds.width, subviews: subviews, cache: &cache)
        var offsets: [CGFloat] = []
        var y: CGFloat = 0
        for height in heights {
            offsets.append(y)
            y += height + rowGap
        }
        let columnWidth = self.columnWidth(bounds.width)
        for subview in subviews {
            let item = subview[GridItemKey.self]
            guard item.placement.row < offsets.count else { continue }
            let x = bounds.minX + CGFloat(item.placement.column) * (columnWidth + columnGap)
            let span = spannedWidth(item.placement.columnSpan, columnWidth: columnWidth)
            let lastRow = min(item.placement.row + item.placement.rowSpan, heights.count) - 1
            let height = offsets[lastRow] + heights[lastRow] - offsets[item.placement.row]
            subview.place(
                at: CGPoint(x: x, y: bounds.minY + offsets[item.placement.row]),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: span, height: height)
            )
        }
    }

    private func columnWidth(_ width: CGFloat) -> CGFloat {
        max(0, (width - CGFloat(columns - 1) * columnGap) / CGFloat(max(1, columns)))
    }

    private func spannedWidth(_ span: Int, columnWidth: CGFloat) -> CGFloat {
        CGFloat(span) * columnWidth + CGFloat(max(0, span - 1)) * columnGap
    }

    /// CSS-like track sizing: single-row items first, then multi-row items distribute
    /// any missing height evenly over the rows they span.
    private func rowHeights(width: CGFloat, subviews: Subviews, cache: inout Cache) -> [CGFloat] {
        if cache.width == width { return cache.rowHeights }
        let columnWidth = self.columnWidth(width)
        let items = subviews.map { $0[GridItemKey.self] }
        let rowCount = items.map { $0.placement.row + $0.placement.rowSpan }.max() ?? 0
        var heights = Array(repeating: CGFloat(0), count: rowCount)
        var multiRow: [(GridItemInfo, CGFloat)] = []

        for (subview, item) in zip(subviews, items) {
            let height: CGFloat
            if let rows = item.fixedRows {
                height = CGFloat(rows) * rowHeight + CGFloat(rows - 1) * rowGap
            } else {
                let span = spannedWidth(item.placement.columnSpan, columnWidth: columnWidth)
                height = subview.sizeThatFits(ProposedViewSize(width: span, height: nil)).height
            }
            if item.placement.rowSpan == 1 {
                heights[item.placement.row] = max(heights[item.placement.row], height)
            } else {
                multiRow.append((item, height))
            }
        }
        for (item, height) in multiRow {
            let range = item.placement.row..<(item.placement.row + item.placement.rowSpan)
            let current = range.map { heights[$0] }.reduce(0, +) + CGFloat(item.placement.rowSpan - 1) * rowGap
            if height > current {
                let extra = (height - current) / CGFloat(item.placement.rowSpan)
                for row in range { heights[row] += extra }
            }
        }
        cache.width = width
        cache.rowHeights = heights
        return heights
    }
}

struct GridItemInfo: Equatable {
    var placement = GridPlacement(column: 0, row: 0, columnSpan: 1, rowSpan: 1)
    /// Fixed number of rows (`fit-rows`), or nil for content height.
    var fixedRows: Int?
}

private struct GridItemKey: LayoutValueKey {
    static let defaultValue = GridItemInfo()
}

extension View {
    func gridItem(_ placement: GridPlacement, fixedRows: Int?) -> some View {
        layoutValue(key: GridItemKey.self, value: GridItemInfo(placement: placement, fixedRows: fixedRows))
    }
}

/// Wrapping horizontal flow (badges, heading badges).
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var alignment: HorizontalAlignment = .center

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + CGFloat(max(0, rows.count - 1)) * spacing
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x: CGFloat
            switch alignment {
            case .leading: x = bounds.minX
            case .trailing: x = bounds.maxX - row.width
            default: x = bounds.minX + (bounds.width - row.width) / 2
            }
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
