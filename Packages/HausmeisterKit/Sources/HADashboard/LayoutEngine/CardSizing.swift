import Foundation
import HACore

/// The resolved size of a card inside a grid section.
public struct CardGridSize: Sendable, Equatable {
    public enum Columns: Sendable, Equatable {
        case count(Int)
        case full
    }

    public enum Rows: Sendable, Equatable {
        /// A fixed number of 56 pt rows; the card is sized to `rows × 56 + (rows − 1) × 8`.
        case count(Int)
        /// Height follows the content; the card occupies one grid row.
        case auto
    }

    public let columns: Columns
    public let rows: Rows

    public init(columns: Columns, rows: Rows) {
        self.columns = columns
        self.rows = rows
    }
}

/// Grid sizing as in the frontend: each card class's `getGridOptions()` provides defaults,
/// `grid_options` from the config override them key by key (`hui-card.getGridOptions`), and
/// `computeCardGridSize` clamps numeric values to min/max.
public enum CardSizing {
    public static let defaultSize = CardGridSize(columns: .count(12), rows: .auto)

    /// - Parameter reported: grid options a custom card reported from its `getGridOptions()`
    ///   (or legacy `getLayoutOptions()`) once loaded; they replace the built-in defaults and
    ///   the config's `grid_options` still win, like `hui-card.getGridOptions`.
    public static func size(of card: CardConfig, reported: GridOptions? = nil) -> CardGridSize {
        let options = merged(defaults: reported ?? defaultOptions(for: card), config: card.gridOptions)
        let columns: CardGridSize.Columns
        switch options.columns ?? .count(12) {
        case .full: columns = .full
        case .count(let n): columns = .count(clamp(n, options.minColumns, options.maxColumns))
        }
        let rows: CardGridSize.Rows
        switch options.rows ?? .auto {
        case .auto: rows = .auto
        case .count(let n):
            let clamped = clamp(n, options.minRows, options.maxRows)
            rows = .count(max(1, Int(clamped.rounded(.up))))
        }
        return CardGridSize(columns: columns, rows: rows)
    }

    static func merged(defaults: GridOptions, config: GridOptions) -> GridOptions {
        GridOptions(
            columns: config.columns ?? defaults.columns,
            rows: config.rows ?? defaults.rows,
            minColumns: config.minColumns ?? defaults.minColumns,
            maxColumns: config.maxColumns ?? defaults.maxColumns,
            minRows: config.minRows ?? defaults.minRows,
            maxRows: config.maxRows ?? defaults.maxRows
        )
    }

    /// Port of the built-in cards' `getGridOptions()` (src/panels/lovelace/cards/hui-*-card.ts).
    /// Card types without the method fall back to 12 columns × auto.
    public static func defaultOptions(for card: CardConfig) -> GridOptions {
        switch card.type {
        case "tile":
            var rows = 1.0
            var minColumns = 6
            let layout = FeatureLayout(card)
            if layout.count > 0 {
                if layout.position == "inline" { minColumns = 12 }
                rows += Double(layout.rowsBelow)
            }
            if card["vertical"]?.boolValue == true {
                rows += 1
                minColumns = 3
            }
            return GridOptions(columns: .count(6), rows: .count(rows), minColumns: minColumns, minRows: rows)
        case "heading":
            return GridOptions(columns: .full, rows: .auto, minColumns: 3)
        case "entities":
            return GridOptions(columns: .count(12), rows: .auto, minColumns: 3)
        case "button":
            let showIcon = card["show_icon"]?.boolValue ?? true
            let showName = card["show_name"]?.boolValue ?? true
            let showState = card["show_state"]?.boolValue ?? false
            if showIcon && (showName || showState) {
                return GridOptions(columns: .count(6), rows: .count(2), minColumns: 2, minRows: 2)
            }
            return GridOptions(columns: .count(3), rows: .count(1), minColumns: 2, minRows: 1)
        case "gauge":
            return GridOptions(minRows: 2)
        case "sensor", "entity":
            return GridOptions(columns: .count(6), rows: .count(2), minColumns: 6, minRows: 2)
        case "thermostat":
            let featureRows = Double(((card["features"]?.arrayValue?.count ?? 0) * 2 + 2) / 3)
            return GridOptions(columns: .count(12), rows: .count(5 + featureRows), minColumns: 6, minRows: 2 + featureRows)
        case "weather-forecast":
            let showCurrent = card["show_current"]?.boolValue ?? true
            let showForecast = card["show_forecast"]?.boolValue ?? true
            var rows = 1.0
            if showCurrent { rows += 1 }
            if showForecast { rows += card["forecast_type"]?.stringValue == "daily" ? 2 : 1 }
            return GridOptions(columns: .count(12), rows: .count(rows), minColumns: showCurrent && showForecast ? 5 : 4, minRows: rows)
        case "clock":
            let titled = card["title"] != nil
            switch (card["clock_style"]?.stringValue == "analog", card["clock_size"]?.stringValue) {
            case (true, "medium"): return GridOptions(columns: .count(6), rows: .count(3), minColumns: 5, minRows: titled ? 4 : 3)
            case (true, "large"): return GridOptions(columns: .count(6), rows: .count(4), minColumns: 6, minRows: titled ? 5 : 4)
            case (true, _): return GridOptions(columns: .count(6), rows: .count(2), minColumns: 2, minRows: titled ? 3 : 2)
            case (false, "medium"): return GridOptions(columns: .count(6), rows: .count(2), minColumns: 4, minRows: titled ? 2 : 1, maxRows: 4)
            case (false, "large"): return GridOptions(columns: .count(6), rows: .count(2), minColumns: 6, minRows: 2, maxRows: 4)
            default: return GridOptions(columns: .count(6), rows: .count(1), minColumns: 3, minRows: 1, maxRows: 4)
            }
        case "home-summary", "repairs", "discovered-devices":
            let vertical = card["vertical"]?.boolValue ?? false
            return GridOptions(columns: .count(6), rows: .count(vertical ? 2 : 1), minColumns: vertical ? 3 : 6, minRows: vertical ? 2 : 1)
        case "energy-date-selection":
            return GridOptions(columns: .count(12), rows: .count(1))
        case "energy-sankey", "power-sankey", "gas-sankey", "water-sankey", "gas-flow-sankey", "water-flow-sankey":
            return GridOptions(columns: .count(12), rows: .count(6), minColumns: 6, minRows: 2)
        case "energy-compare":
            return GridOptions(columns: .count(12), rows: .auto)
        case "conditional":
            // The conditional card takes the size of the card it shows.
            guard let child = card.children.first else { return GridOptions() }
            return merged(defaults: defaultOptions(for: child), config: child.gridOptions)
        case "entity-filter":
            return GridOptions(columns: .count(12), rows: .auto, minColumns: 3)
        case "glance":
            return GridOptions(columns: .count(12), rows: .auto, minColumns: 3)
        case "light":
            return GridOptions(columns: .count(6), rows: .count(4), minColumns: 4, minRows: 3)
        case "humidifier":
            let featureRows = ((Double(card["features"]?.arrayValue?.count ?? 0) * 2) / 3).rounded(.up)
            return GridOptions(columns: .count(12), rows: .count(5 + featureRows), minColumns: 6, minRows: 2 + featureRows)
        case "statistics-graph":
            return GridOptions(columns: .count(12), minColumns: 6, minRows: 3)
        case "statistic":
            return GridOptions(columns: .count(6), rows: .count(2), minColumns: 6, minRows: 2)
        case "map":
            return GridOptions(columns: .full, rows: .count(4), minColumns: 6, minRows: 2)
        case "logbook":
            return GridOptions(columns: .count(12), rows: .count(6), minColumns: 6, minRows: card["title"] != nil ? 4 : 3)
        case "date":
            switch card["date_size"]?.stringValue {
            case "medium": return GridOptions(columns: .count(6), rows: .count(2), minColumns: 5, minRows: card["title"] != nil ? 2.0 : 1.0, maxRows: 4)
            case "large": return GridOptions(columns: .count(12), rows: .count(3), minColumns: 6, minRows: 2, maxRows: 4)
            default: return GridOptions(columns: .count(6), rows: .count(1), minColumns: 4, minRows: 1, maxRows: 4)
            }
        case "alert":
            let vertical = card["vertical"]?.boolValue ?? false
            return GridOptions(columns: .count(6), rows: .count(vertical ? 2 : 1), minColumns: vertical ? 3 : 6, minRows: vertical ? 2 : 1)
        case "shortcut", "toggle-group", "updates":
            let vertical = card["vertical"]?.boolValue ?? false
            return GridOptions(columns: .count(6), rows: .count(vertical ? 2 : 1), minColumns: vertical ? 3 : 6, minRows: vertical ? 2 : 1)
        case "distribution":
            return GridOptions(columns: .count(12), rows: .auto, minColumns: 3)
        case "area":
            // `hui-area-card` getGridOptions.
            let layout = FeatureLayout(card)
            var columns = 6, minColumns = 6
            var rows = 1.0
            if layout.count > 0 {
                if layout.position == "inline" { columns = 12; minColumns = 12 }
                rows += Double(layout.rowsBelow)
            }
            if card["vertical"]?.boolValue == true { rows += 1; minColumns = 3 }
            if (card["display_type"]?.stringValue ?? "picture") != "compact" {
                rows += layout.position == "inline" && layout.count > 0 ? 3 : 2
            }
            return GridOptions(columns: .count(columns), rows: .count(rows), minColumns: minColumns, minRows: rows)
        case "iframe":
            return GridOptions(columns: .full, rows: .count(4), minColumns: 3, minRows: 2)
        case "calendar":
            return GridOptions(columns: .count(12), rows: .count(6), minColumns: 4, minRows: 4)
        case "history-graph":
            return GridOptions(columns: .count(12), minColumns: 6, minRows: 2)
        default:
            return CustomCardSizing.defaultOptions(for: card) ?? GridOptions()
        }
    }

    private static func clamp(_ value: Int, _ minimum: Int?, _ maximum: Int?) -> Int {
        var v = value
        if let minimum { v = max(v, minimum) }
        if let maximum { v = min(v, maximum) }
        return v
    }

    private static func clamp(_ value: Double, _ minimum: Double?, _ maximum: Double?) -> Double {
        var v = value
        if let minimum { v = max(v, minimum) }
        if let maximum { v = min(v, maximum) }
        return v
    }
}


/// `computeCardFeatureLayout`: inline puts the first feature next to the content and the rest
/// below in up to two columns; bottom stacks all features below.
public struct FeatureLayout: Sendable {
    public static let inlineColumns = 2
    public let position: String
    public let count: Int

    public init(_ card: CardConfig) {
        count = card["features"]?.arrayValue?.count ?? 0
        position = card["vertical"]?.boolValue == true ? "bottom" : (card["features_position"]?.stringValue ?? "bottom")
    }

    public var inlineCount: Int { position == "inline" ? min(count, 1) : 0 }
    public var belowCount: Int { count - inlineCount }
    public var columns: Int { position == "inline" ? min(belowCount, Self.inlineColumns) : 1 }
    public var rowsBelow: Int { Int((Double(belowCount) / Double(max(columns, 1))).rounded(.up)) }
}
