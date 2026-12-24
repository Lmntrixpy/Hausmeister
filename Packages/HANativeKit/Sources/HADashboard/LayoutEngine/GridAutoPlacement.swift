import Foundation

/// A cell rectangle in a grid (0-based).
public struct GridPlacement: Sendable, Equatable {
    public let column: Int
    public let row: Int
    public let columnSpan: Int
    public let rowSpan: Int

    public init(column: Int, row: Int, columnSpan: Int, rowSpan: Int) {
        self.column = column
        self.row = row
        self.columnSpan = columnSpan
        self.rowSpan = rowSpan
    }
}

/// CSS Grid auto-placement (`grid-auto-flow: row` / `row dense`) for items that only
/// declare spans. Both the sections view (sections as items) and grid sections (cards as
/// items) are CSS grids in the frontend, so mirroring the algorithm reproduces their
/// arrangement exactly, including holes left by items that don't fit.
public enum GridAutoPlacement {
    public struct Item: Sendable, Equatable {
        public let columnSpan: Int
        public let rowSpan: Int
        /// `grid-column: 1 / -1` – always starts a fresh row and spans all columns.
        public let fullWidth: Bool

        public init(columnSpan: Int, rowSpan: Int = 1, fullWidth: Bool = false) {
            self.columnSpan = columnSpan
            self.rowSpan = rowSpan
            self.fullWidth = fullWidth
        }
    }

    public static func place(_ items: [Item], columns: Int, dense: Bool = false) -> [GridPlacement] {
        let columns = max(1, columns)
        var occupied: [[Bool]] = []
        var cursorRow = 0
        var cursorColumn = 0
        var result: [GridPlacement] = []
        result.reserveCapacity(items.count)

        func isFree(row: Int, column: Int, span: Int, rows: Int) -> Bool {
            guard column + span <= columns else { return false }
            for r in row..<(row + rows) where r < occupied.count {
                for c in column..<(column + span) where occupied[r][c] { return false }
            }
            return true
        }

        func occupy(row: Int, column: Int, span: Int, rows: Int) {
            while occupied.count < row + rows { occupied.append(Array(repeating: false, count: columns)) }
            for r in row..<(row + rows) {
                for c in column..<(column + span) { occupied[r][c] = true }
            }
        }

        for item in items {
            let span = item.fullWidth ? columns : min(max(1, item.columnSpan), columns)
            let rows = max(1, item.rowSpan)
            var row = dense ? 0 : cursorRow
            var column = dense ? 0 : cursorColumn
            // Scan row-major from the cursor until the item fits.
            while !isFree(row: row, column: column, span: span, rows: rows) {
                column += 1
                if column + span > columns {
                    column = 0
                    row += 1
                }
            }
            occupy(row: row, column: column, span: span, rows: rows)
            result.append(GridPlacement(column: column, row: row, columnSpan: span, rowSpan: rows))
            if !dense {
                cursorRow = row
                cursorColumn = column + span
            }
        }
        return result
    }
}
