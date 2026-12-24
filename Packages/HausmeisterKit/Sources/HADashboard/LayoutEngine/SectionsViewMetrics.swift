import Foundation

/// Column count and spacing of a sections view for a given width
/// (hui-sections-view: `_computeColumnCount`, CSS custom properties).
public struct SectionsViewMetrics: Sendable, Equatable {
    public static let columnMinWidth: Double = 320
    public static let columnMaxWidth: Double = 500
    public static let wideColumnGap: Double = 32
    public static let narrowColumnGap: Double = 8
    public static let rowGap: Double = 24
    /// Below this width the frontend switches to the narrow gap.
    public static let narrowBreakpoint: Double = 600

    /// Columns of the view grid (≥ 1).
    public let columnCount: Int
    public let columnGap: Double
    public let rowGap: Double
    /// Horizontal padding on both sides of the content (one column gap).
    public let horizontalPadding: Double
    /// Maximum width of the content area; wider screens center it.
    public let maxContentWidth: Double

    /// - Parameters:
    ///   - width: Available width of the view.
    ///   - maxColumns: `max_columns` from the view config (default 4).
    ///   - totalSectionSpan: Sum of `column_span` of all visible sections – the frontend never
    ///     creates more columns than there are sections to fill them.
    public init(width: Double, maxColumns: Int, totalSectionSpan: Int) {
        let gap = width <= Self.narrowBreakpoint ? Self.narrowColumnGap : Self.wideColumnGap
        let available = max(1, Int(((width - gap) / (Self.columnMinWidth + gap)).rounded(.down)))
        let maxColumnCount = min(max(available, 1), max(1, maxColumns))
        let count = max(min(maxColumnCount, totalSectionSpan), 1)
        columnCount = count
        columnGap = gap
        rowGap = Self.rowGap
        horizontalPadding = gap
        maxContentWidth = Double(count) * Self.columnMaxWidth + Double(count - 1) * gap
    }
}

/// Distributes masonry-view cards over columns exactly like hui-masonry-view.
public enum MasonryDistribution {
    /// One column per matched `(min-width: …)` query: 300, 600, 900, 1200 px.
    public static func columnCount(width: Double) -> Int {
        max(1, [300.0, 600, 900, 1200].filter { width >= $0 }.count)
    }

    /// `getColumnIndex`: the first column with a size below 5, else the smallest column.
    public static func distribute(sizes: [Int], columns: Int) -> [[Int]] {
        // "limit number of columns to the number of cards"
        let columns = max(1, min(columns, sizes.count))
        var buckets = Array(repeating: [Int](), count: columns)
        var heights = Array(repeating: 0, count: columns)
        for (index, size) in sizes.enumerated() {
            var target = 0
            for column in 0..<columns {
                if heights[column] < 5 {
                    target = column
                    break
                }
                if heights[column] < heights[target] { target = column }
            }
            buckets[target].append(index)
            heights[target] += size
        }
        // Empty trailing columns are removed by the frontend as well.
        return buckets.filter { !$0.isEmpty }
    }

    /// `getCardSize()` estimates of the built-in cards, used to balance columns.
    public static func estimatedSize(of card: CardConfig) -> Int {
        switch card.type {
        case "entities": return (card["title"] != nil ? 2 : 0) + (card["entities"]?.arrayValue?.count ?? 1)
        case "glance": return 2 + (card["entities"]?.arrayValue?.count ?? 0) / 5
        case "heading", "tile": return 1
        case "button": return 2
        case "thermostat": return 7
        case "gauge": return 4
        case "sensor", "entity": return 2
        case "markdown": return 3
        case "vertical-stack": return card.children.map(estimatedSize).reduce(0, +)
        case "horizontal-stack", "grid": return card.children.map(estimatedSize).max() ?? 1
        default: return 3
        }
    }
}
