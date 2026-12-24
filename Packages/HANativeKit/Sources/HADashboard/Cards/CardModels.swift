import Foundation
import HACore

/// Gauge card (hui-gauge-card.ts): value range, severity colour and needle levels.
public struct GaugeModel: Sendable, Equatable {
    public enum Severity: String, Sendable { case green, yellow, red, normal }

    public struct Level: Sendable, Equatable {
        public let from: Double
        /// Named severity or a CSS colour.
        public let color: String
        public let label: String?

        public init(from: Double, color: String, label: String?) {
            self.from = from
            self.color = color
            self.label = label
        }
    }

    public let min: Double
    public let max: Double
    public let needle: Bool
    public let levels: [Level]
    let colorName: String?
    let hasSegments: Bool

    public init(_ card: CardConfig) {
        min = card["min"]?.doubleValue ?? 0
        max = Swift.max(min + 0.000001, card["max"]?.doubleValue ?? 100)
        needle = card["needle"]?.boolValue ?? false
        colorName = card["color"]?.stringValue
        if let segments = card["segments"]?.arrayValue {
            hasSegments = true
            levels = segments.compactMap { segment in
                guard let from = segment["from"]?.doubleValue, let color = segment["color"]?.stringValue else { return nil }
                return Level(from: from, color: color, label: segment["label"]?.stringValue)
            }.sorted { $0.from < $1.from }
        } else {
            hasSegments = false
            levels = (card["severity"]?.objectValue ?? [:]).compactMap { key, value in
                value.doubleValue.map { Level(from: $0, color: key, label: nil) }
            }.sorted { $0.from < $1.from }
        }
    }

    public func fraction(_ value: Double) -> Double {
        Swift.min(1, Swift.max(0, (value - min) / (max - min)))
    }

    /// Colour of the value arc (`_computeSeverity`); nil with `needle` (levels are drawn instead).
    /// Returns a severity name (green/yellow/red/normal) or a CSS colour of a segment.
    public func color(for value: Double) -> String? {
        if needle { return nil }
        if hasSegments {
            for (index, level) in levels.enumerated() where value >= level.from && (index + 1 == levels.count || value < levels[index + 1].from) {
                return level.color
            }
            return Severity.normal.rawValue
        }
        guard !levels.isEmpty else { return colorName ?? Severity.normal.rawValue }
        // The legacy format needs exactly the three known keys.
        guard levels.count == 3, levels.allSatisfy({ Severity(rawValue: $0.color) != nil }) else { return Severity.normal.rawValue }
        for (index, level) in levels.enumerated() where value >= level.from && (index + 1 == levels.count || value < levels[index + 1].from) {
            return level.color
        }
        return Severity.normal.rawValue
    }
}

/// Sensor card graph (`graph: line`): history averaged into buckets, like the frontend's
/// `detail` (1 = one point per hour, 2 = six points per hour) and Y-axis margins.
public enum SensorGraphModel {
    public static func buckets(_ points: [HAHistoryPoint], start: Date, end: Date, hoursToShow: Double, detail: Int) -> [Double?] {
        let perHour = detail >= 2 ? 6.0 : 1.0
        let count = Swift.max(2, Int((hoursToShow * perHour).rounded()))
        let span = end.timeIntervalSince(start) / Double(count)
        var sums = [Double](repeating: 0, count: count)
        var counts = [Int](repeating: 0, count: count)
        var lastBefore: Double?
        for point in points {
            guard let value = Double(point.state) else { continue }
            let offset = point.lastChanged.timeIntervalSince(start)
            if offset < 0 { lastBefore = value; continue }
            let index = Swift.min(count - 1, Int(offset / span))
            sums[index] += value
            counts[index] += 1
        }
        // A sensor only reports changes: empty buckets hold the previous value.
        var result: [Double?] = []
        var previous = lastBefore
        for index in 0..<count {
            if counts[index] > 0 { previous = sums[index] / Double(counts[index]) }
            result.append(previous)
        }
        return result
    }

    /// Y range with 10 % margin, clamped at 0 for all-positive data, honouring `limits`.
    public static func yRange(_ values: [Double], limitMin: Double?, limitMax: Double?) -> ClosedRange<Double> {
        guard let first = values.first else { return 0...1 }
        var minY = limitMin ?? values.min() ?? first
        var maxY = limitMax ?? values.max() ?? first
        if limitMin == nil { minY = Swift.min(minY, values.min()!) }
        if limitMax == nil { maxY = Swift.max(maxY, values.max()!) }
        let range = maxY - minY == 0 ? Swift.max(abs(minY) * 0.1, 1) : maxY - minY
        maxY += range * 0.1
        minY -= range * 0.1
        if minY < 0, (values.min() ?? 0) >= 0 { minY = 0 }
        if let limitMin { minY = Swift.max(minY, limitMin) }
        return minY...Swift.max(maxY, minY + 0.000001)
    }
}

/// Native counterpart of `ha-bambulab-print_status-card`: finds the printer's entities by
/// translation key via the entity registry.
public struct BambuPrinterEntities: Sendable, Equatable {
    public let status: String?
    public let stage: String?
    public let progress: String?
    public let remainingTime: String?
    public let endTime: String?
    public let taskName: String?
    public let currentLayer: String?
    public let totalLayers: String?
    public let nozzleTemp: String?
    public let targetNozzleTemp: String?
    public let bedTemp: String?
    public let targetBedTemp: String?
    public let chamberLight: String?
    public let camera: String?
    public let coverImage: String?
    public let online: String?

    public init(deviceID: String, registry: HARegistry) {
        func find(_ key: String, _ domain: String? = nil) -> String? { registry.entity(device: deviceID, translationKey: key, domain: domain) }
        status = find("print_status")
        stage = find("stage")
        progress = find("print_progress")
        remainingTime = find("remaining_time")
        endTime = find("end_time")
        taskName = find("subtask_name")
        currentLayer = find("current_layer")
        totalLayers = find("total_layers")
        nozzleTemp = find("nozzle_temp")
        targetNozzleTemp = find("target_nozzle_temp")
        bedTemp = find("bed_temp")
        targetBedTemp = find("target_bed_temp")
        chamberLight = find("chamber_light", "light")
        camera = find("camera", "camera")
        coverImage = find("cover_image", "image")
        online = find("online", "binary_sensor")
    }
}

/// `parseAspectRatio` of the frontend: `16x9`, `16:9`, `1.78x1`, `1.78` and `23%`
/// (height as percentage of the width). Returns height ÷ width.
public enum AspectRatio {
    public static func heightFactor(_ text: String?) -> Double? {
        guard let text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        if text.hasSuffix("%") {
            guard let value = Double(text.dropLast().trimmingCharacters(in: .whitespaces)), value > 0 else { return nil }
            return value / 100
        }
        let parts = text.split(whereSeparator: { $0 == "x" || $0 == ":" }).map { $0.trimmingCharacters(in: .whitespaces) }
        guard (1...2).contains(parts.count), let width = Double(parts[0]), width > 0 else { return nil }
        let height = parts.count == 2 ? Double(parts[1]) : 1
        guard let height, height > 0 else { return nil }
        return height / width
    }
}

/// URLs an iframe card may show: http(s) only, like the frontend's `sanitizeUrl`
/// (which turns `javascript:` and other schemes into `about:blank`).
public enum IframeURL {
    public static func sanitized(_ text: String?, relativeTo base: URL?) -> URL? {
        guard let text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty,
              let url = URL(string: text, relativeTo: base)?.absoluteURL,
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return nil }
        return url
    }
}
