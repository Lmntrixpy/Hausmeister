import Foundation

/// Repeatable pseudo-randomness: the same key gives the same value in every process, so app,
/// widgets and charts agree about the demo's past.
enum DemoNoise {
    /// FNV-1a (Swift's `Hasher` is seeded per process).
    static func hash(_ text: String) -> Int {
        var value: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 { value = (value ^ UInt64(byte)) &* 0x100_0000_01b3 }
        value ^= value >> 32
        return Int(value & 0x7fff_ffff)
    }

    /// 0 ..< 1
    static func unit(_ key: String, _ index: Int) -> Double { Double(hash("\(key)#\(index)") % 10007) / 10007 }

    /// Smoothly varying -1 … 1 with a new target every `step` seconds.
    static func smooth(_ key: String, at date: Date, step: Double = 900) -> Double {
        let position = date.timeIntervalSince1970 / step
        let index = Int(position.rounded(.down))
        let t = position - Double(index)
        let eased = t * t * (3 - 2 * t)
        return ((1 - eased) * unit(key, index) + eased * unit(key, index + 1)) * 2 - 1
    }
}

/// Measured values of the demo home as functions of time. The present, the history graphs and
/// the energy statistics all read the same functions, so they always add up.
struct DemoCurves: Sendable {
    var calendar = Calendar.current

    private enum Flow {
        case solar, home, gridImport, gridImportDay, gridImportNight, gridExport, charge, discharge, heatPump, fridge, washer, dishwasher, gas, water
    }

    /// Meters: total since midnight of a flow.
    private static let meters: [String: Flow] = [
        "sensor.solar_energy": .solar, "sensor.grid_import": .gridImport, "sensor.grid_export": .gridExport,
        "sensor.grid_import_day": .gridImportDay, "sensor.grid_import_night": .gridImportNight,
        "sensor.battery_charged": .charge, "sensor.battery_discharged": .discharge, "sensor.heat_pump_energy": .heatPump,
        "sensor.fridge_energy": .fridge, "sensor.washer_energy": .washer, "sensor.dishwasher_energy": .dishwasher,
        "sensor.gas_consumption": .gas, "sensor.water_consumption": .water,
    ]

    private static let measured: Set<String> = [
        "sensor.solar_power", "sensor.home_power", "sensor.grid_power", "sensor.battery_power", "sensor.battery_level",
        "sensor.heat_pump_power", "sensor.fridge_power", "sensor.washer_power", "sensor.dishwasher_power",
        "sensor.living_room_temperature", "sensor.living_room_humidity", "sensor.living_room_co2", "sensor.kitchen_temperature",
        "sensor.bedroom_temperature", "sensor.bedroom_humidity", "sensor.bathroom_temperature", "sensor.bathroom_humidity",
        "sensor.office_temperature", "sensor.garden_temperature", "sensor.garden_illuminance",
    ]

    static var entityIDs: [String] { (Array(meters.keys) + measured).sorted() }
    static func isMeter(_ id: String) -> Bool { meters[id] != nil }
    static func isSimulated(_ id: String) -> Bool { meters[id] != nil || measured.contains(id) }

    // MARK: Values

    /// The sensor's value at a moment, nil for entities without a curve.
    func value(_ id: String, at date: Date) -> Double? {
        if let flow = Self.meters[id] { return total(flow, from: calendar.startOfDay(for: date), to: date) }
        guard Self.measured.contains(id) else { return nil }
        switch id {
        case "sensor.solar_power": return rate(.solar, at: date)
        case "sensor.home_power": return rate(.home, at: date)
        case "sensor.grid_power": return rate(.gridImport, at: date) - rate(.gridExport, at: date)
        case "sensor.battery_power": return rate(.discharge, at: date) - rate(.charge, at: date)
        case "sensor.heat_pump_power": return rate(.heatPump, at: date)
        case "sensor.fridge_power": return rate(.fridge, at: date)
        case "sensor.washer_power": return rate(.washer, at: date)
        case "sensor.dishwasher_power": return rate(.dishwasher, at: date)
        case "sensor.battery_level": return min(100, max(8, daily(id, at: date, mean: 58, swing: 36, peak: 16.5, noise: 3)))
        case "sensor.living_room_temperature": return daily(id, at: date, mean: 20.8, swing: 0.8, peak: 18, noise: 0.25)
        case "sensor.kitchen_temperature": return daily(id, at: date, mean: 21.2, swing: 0.9, peak: 19, noise: 0.4)
        case "sensor.bedroom_temperature": return daily(id, at: date, mean: 18.6, swing: 0.7, peak: 17, noise: 0.2)
        case "sensor.bathroom_temperature": return daily(id, at: date, mean: 22, swing: 0.8, peak: 8, noise: 0.4)
        case "sensor.office_temperature": return daily(id, at: date, mean: 20.9, swing: 0.9, peak: 15, noise: 0.3)
        case "sensor.garden_temperature": return daily(id, at: date, mean: 14.5, swing: 5, peak: 15, noise: 0.8)
        case "sensor.living_room_humidity": return daily(id, at: date, mean: 47, swing: 4, peak: 6, noise: 2)
        case "sensor.bedroom_humidity": return daily(id, at: date, mean: 45, swing: 5, peak: 5, noise: 2)
        case "sensor.bathroom_humidity": return 52 + 20 * bump(hour(date), at: 7.3, width: 0.7) + 2 * DemoNoise.smooth(id, at: date)
        case "sensor.living_room_co2": return 560 + 420 * bump(hour(date), at: 20.5, width: 2.2) + 60 * DemoNoise.smooth(id, at: date)
        case "sensor.garden_illuminance": return pow(daylight(hour(date)), 1.3) * 48000 * (0.85 + 0.15 * DemoNoise.smooth(id, at: date))
        default: return nil
        }
    }

    /// Consumption of a meter in a period, in its own unit; nil for other sensors.
    func change(_ id: String, from start: Date, to end: Date) -> Double? {
        Self.meters[id].map { total($0, from: start, to: end) }
    }

    // MARK: Building blocks

    private func hour(_ date: Date) -> Double {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        return Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60 + Double(parts.second ?? 0) / 3600
    }

    private func bump(_ hour: Double, at center: Double, width: Double) -> Double {
        exp(-pow((hour - center) / width, 2))
    }

    /// 0 at night, 1 at 13:00; the demo has the same mild season all year.
    private func daylight(_ hour: Double) -> Double {
        hour > 6 && hour < 20 ? sin(.pi * (hour - 6) / 14) : 0
    }

    private func daily(_ id: String, at date: Date, mean: Double, swing: Double, peak: Double, noise: Double) -> Double {
        mean + swing * cos(2 * .pi * (hour(date) - peak) / 24) + noise * DemoNoise.smooth(id, at: date)
    }

    /// Watt; gas in m³/h, water in L/h.
    private func rate(_ flow: Flow, at date: Date) -> Double {
        let h = hour(date)
        let day = Int((date.timeIntervalSince1970 / 86400).rounded(.down))
        switch flow {
        case .solar:
            let clouds = 0.7 + 0.3 * DemoNoise.unit("clouds", day)
            return pow(daylight(h), 1.5) * 5200 * clouds * (0.93 + 0.07 * DemoNoise.smooth("solar", at: date))
        case .heatPump:
            return 260 + 420 * bump(h, at: 6.5, width: 1.8) + 380 * bump(h, at: 21, width: 2) + 40 * DemoNoise.smooth("heat_pump", at: date)
        case .fridge:
            return 62 + 34 * DemoNoise.smooth("fridge", at: date, step: 1500)
        case .washer:
            return 2 + (DemoNoise.unit("washer", day) > 0.35 ? 900 * bump(h, at: 10.5, width: 0.7) : 0)
        case .dishwasher:
            return 2 + 800 * bump(h, at: 20.3, width: 0.6)
        case .home:
            let base = 240 + 380 * bump(h, at: 7.5, width: 1.1) + 260 * bump(h, at: 12.5, width: 0.9) + 620 * bump(h, at: 19, width: 1.8)
            return base + 45 * DemoNoise.smooth("home", at: date, step: 400)
                + rate(.heatPump, at: date) + rate(.fridge, at: date) + rate(.washer, at: date) + rate(.dishwasher, at: date)
        case .charge:
            return h > 8 && h < 16 ? min(1100, max(0, rate(.solar, at: date) - rate(.home, at: date))) : 0
        case .discharge:
            return h > 17 ? min(1200, max(0, rate(.home, at: date) - rate(.solar, at: date))) : 0
        case .gridExport:
            return max(0, rate(.solar, at: date) - rate(.home, at: date) - rate(.charge, at: date))
        case .gridImport:
            return max(0, rate(.home, at: date) - rate(.solar, at: date) - rate(.discharge, at: date))
        case .gridImportDay:
            return h >= 6 && h < 22 ? rate(.gridImport, at: date) : 0
        case .gridImportNight:
            return h >= 6 && h < 22 ? 0 : rate(.gridImport, at: date)
        case .gas:
            return 0.03 + 0.5 * bump(h, at: 7, width: 0.9) + 0.35 * bump(h, at: 18.7, width: 1)
        case .water:
            return 2 + 65 * bump(h, at: 7.2, width: 0.7) + 28 * bump(h, at: 19, width: 1.2)
        }
    }

    /// Integral of a flow: kWh for power, else the flow's unit.
    private func total(_ flow: Flow, from start: Date, to end: Date) -> Double {
        let seconds = end.timeIntervalSince(start)
        guard seconds > 0 else { return 0 }
        // Quarter hours are plenty for a day; long periods use coarser steps.
        let step: Double = seconds > 40 * 86400 ? 7200 : 900
        let count = max(1, Int((seconds / step).rounded(.up)))
        let width = seconds / Double(count)
        var sum = 0.0
        for index in 0..<count { sum += rate(flow, at: start.addingTimeInterval((Double(index) + 0.5) * width)) }
        let hours = sum * width / 3600
        switch flow {
        case .gas, .water: return hours
        default: return hours / 1000
        }
    }

    // MARK: Statistics

    /// Rows of `recorder/statistics_during_period`.
    func statistics(_ id: String, start: Date, end: Date, period: String, scale: Double = 1) -> [JSONValue] {
        guard Self.isSimulated(id) else { return [] }
        var rows: [JSONValue] = []
        var sum = 0.0
        var bucket = alignedStart(start, period: period)
        while bucket < end, rows.count < 4000 {
            let next = nextBucket(bucket, period: period)
            guard next > bucket else { break }
            let until = min(next, end)
            var row: [String: JSONValue] = [
                "start": .number(bucket.timeIntervalSince1970 * 1000), "end": .number(next.timeIntervalSince1970 * 1000),
            ]
            if let change = change(id, from: bucket, to: until) {
                sum += change
                row["change"] = .number(change * scale)
                row["sum"] = .number(sum * scale)
                row["state"] = .number(sum * scale)
            } else {
                let summary = summary(id, start: bucket, end: until)
                row["mean"] = .number(summary.mean * scale)
                row["min"] = .number(summary.min * scale)
                row["max"] = .number(summary.max * scale)
            }
            rows.append(.object(row))
            bucket = next
        }
        return rows
    }

    func summary(_ id: String, start: Date, end: Date) -> (mean: Double, min: Double, max: Double) {
        let seconds = max(0, end.timeIntervalSince(start))
        let count = seconds <= 400 ? 2 : seconds <= 3700 ? 4 : 24
        let values = (0..<count).compactMap { value(id, at: start.addingTimeInterval(seconds * (Double($0) + 0.5) / Double(count))) }
        guard !values.isEmpty else { return (0, 0, 0) }
        return (values.reduce(0, +) / Double(values.count), values.min()!, values.max()!)
    }

    private func component(_ period: String) -> Calendar.Component? {
        switch period {
        case "hour": .hour
        case "day": .day
        case "week": .weekOfYear
        case "month": .month
        case "year": .year
        default: nil
        }
    }

    private func alignedStart(_ date: Date, period: String) -> Date {
        if let component = component(period) { return calendar.dateInterval(of: component, for: date)?.start ?? date }
        return Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 300).rounded(.down) * 300)
    }

    private func nextBucket(_ date: Date, period: String) -> Date {
        if let component = component(period) { return calendar.date(byAdding: component, value: 1, to: date) ?? date }
        return date.addingTimeInterval(300)
    }

    // MARK: State history

    /// Past states from `start` to `end`: sampled curves for sensors, a plausible daily rhythm for
    /// everything else, then what really happened since the demo started (`log`).
    func history(_ current: HAEntityState, log: [HAHistoryPoint], start: Date, end: Date) -> [HAHistoryPoint] {
        guard start < end else { return [] }
        let id = current.entityID
        if Self.isSimulated(id) {
            let step = max(300, end.timeIntervalSince(start) / 300)
            return stride(from: start.timeIntervalSince1970, through: end.timeIntervalSince1970, by: step).compactMap { time in
                let date = Date(timeIntervalSince1970: time)
                return value(id, at: date).map { HAHistoryPoint(state: Self.format($0, id: id), lastChanged: date) }
            }
        }
        let known = log.isEmpty ? [HAHistoryPoint(state: current.state, lastChanged: current.lastChanged ?? start)] : log
        let knownStart = known[0].lastChanged
        var points: [HAHistoryPoint] = []
        if start < knownStart {
            var time = start
            while time < min(end, knownStart) {
                let state = rhythm(id, at: time) ?? known[0].state
                if points.last?.state != state { points.append(HAHistoryPoint(state: state, lastChanged: time)) }
                time = time.addingTimeInterval(1200)
            }
        }
        for point in known where point.lastChanged < end {
            // The state already valid at `start` counts from there.
            let clipped = HAHistoryPoint(state: point.state, lastChanged: max(start, point.lastChanged))
            if points.last?.lastChanged == clipped.lastChanged { points.removeLast() }
            if points.last?.state != clipped.state { points.append(clipped) }
        }
        return points
    }

    /// What an entity typically did at that time; nil when it rarely changes.
    private func rhythm(_ id: String, at date: Date) -> String? {
        let h = hour(date)
        let slot = Int(date.timeIntervalSince1970 / 1200)
        let day = Int(date.timeIntervalSince1970 / 86400)
        let chance = DemoNoise.unit(id, slot)
        let evening = h > 17.5 && h < 23, morning = h > 6.5 && h < 8.5, night = h >= 23 || h < 6.5
        switch HAEntityID.domain(of: id) {
        case "light": return (evening && DemoNoise.unit(id, day) < 0.85) || (morning && chance < 0.5) ? "on" : "off"
        case "binary_sensor":
            if id.contains("motion") { return !night && chance < 0.3 ? "on" : "off" }
            if id.contains("door") { return !night && chance < 0.08 ? "on" : "off" }
            if id.contains("window") { return h > 7 && h < 9 + 3 * DemoNoise.unit(id, day) ? "on" : "off" }
            return "off"
        case "person":
            let out = 8 + DemoNoise.unit(id, day), back = 16 + 2 * DemoNoise.unit(id, day + 1)
            return h > out && h < back ? "not_home" : "home"
        case "lock": return !night && chance < 0.1 ? "unlocked" : "locked"
        case "cover": return id.contains("garage") || id.contains("awning") ? nil : (h > 7.5 && h < 21 ? "open" : "closed")
        case "media_player": return evening || morning ? "playing" : "idle"
        case "switch": return chance < 0.15 && !night ? "on" : "off"
        case "alarm_control_panel": return night ? "armed_home" : "disarmed"
        default: return nil
        }
    }

    /// The state text of a simulated sensor.
    static func format(_ value: Double, id: String) -> String {
        let decimals: Int
        if isMeter(id) { decimals = id.contains("water") ? 1 : 2 } else { decimals = id.hasSuffix("temperature") ? 1 : 0 }
        return String(format: "%.\(decimals)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}
