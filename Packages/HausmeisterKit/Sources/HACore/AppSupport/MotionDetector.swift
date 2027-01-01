import Foundation

/// Finds motion between camera pictures. It only works on a coarse grid of brightness values,
/// so no picture has to be kept.
public struct MotionDetector: Sendable {
    public enum Sensitivity: String, Codable, CaseIterable, Sendable {
        case low, medium, high

        /// Share of the grid that has to change.
        var changedShare: Double {
            switch self {
            case .low: 0.12
            case .medium: 0.05
            case .high: 0.02
            }
        }
    }

    public static let columns = 32
    public static let rows = 24
    /// Brightness difference (of 255) above the noise of a small camera in the dark.
    static let threshold = 14.0

    public var sensitivity: Sensitivity
    private var previous: [Double]?

    public init(sensitivity: Sensitivity = .medium) {
        self.sensitivity = sensitivity
    }

    /// Compares a grid of brightness values (0…255) with the one before.
    public mutating func detect(_ cells: [Double]) -> Bool {
        defer { previous = cells }
        guard let previous, previous.count == cells.count, !cells.isEmpty else { return false }
        let differences = zip(cells, previous).map { $0 - $1 }
        // A lamp or the automatic exposure changes the whole picture evenly; that is no motion.
        // The median also holds when something moves through part of the picture.
        let shift = differences.sorted()[differences.count / 2]
        let changed = differences.count { abs($0 - shift) > Self.threshold }
        return Double(changed) / Double(cells.count) >= sensitivity.changedShare
    }

    /// Averages a picture's brightness plane into the grid.
    public static func cells(luma: UnsafeRawBufferPointer, width: Int, height: Int, bytesPerRow: Int) -> [Double] {
        guard width >= columns, height >= rows, bytesPerRow >= width,
              luma.count >= bytesPerRow * (height - 1) + width else { return [] }
        var result: [Double] = []
        result.reserveCapacity(columns * rows)
        for row in 0..<rows {
            let ys = (row * height / rows)..<((row + 1) * height / rows)
            for column in 0..<columns {
                let xs = (column * width / columns)..<((column + 1) * width / columns)
                var sum = 0, count = 0
                // Every other pixel is enough for an average.
                for y in stride(from: ys.lowerBound, to: ys.upperBound, by: 2) {
                    for x in stride(from: xs.lowerBound, to: xs.upperBound, by: 2) {
                        sum += Int(luma[y * bytesPerRow + x])
                        count += 1
                    }
                }
                result.append(Double(sum) / Double(count))
            }
        }
        return result
    }
}
