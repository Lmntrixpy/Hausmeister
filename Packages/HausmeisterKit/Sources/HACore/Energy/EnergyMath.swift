import Foundation

/// Per-period sums of the energy statistics (`getSummedData` of the frontend), keyed by
/// period start.
public struct EnergySums: Sendable, Equatable {
    public enum Key: String, Sendable, CaseIterable {
        case fromGrid, toGrid, solar, home, toBattery, fromBattery
        case gridToBattery, solarToBattery, batteryToHome, batteryToGrid
        case toBatteryTotals, fromBatteryTotals
    }

    public var series: [Key: [Date: Double]] = [:]
    public var totals: [Key: Double] = [:]
    public var timestamps: [Date] = []

    public init() {}

    public func value(_ key: Key, at date: Date) -> Double? { series[key]?[date] }
    public func total(_ key: Key) -> Double? { totals[key] }
    public var hasMeasuredBatteryFlows: Bool {
        [Key.gridToBattery, .solarToBattery, .batteryToHome, .batteryToGrid].contains { series[$0] != nil }
    }

    public init(prefs: EnergyPreferences, stats: [String: [HAStatisticPoint]]) {
        var ids: [Key: [String]] = [:]
        let batteries = prefs.sources(.battery)
        for source in prefs.sources {
            switch source.type {
            case .solar: ids[.solar, default: []] += [source.statEnergyFrom].compactMap { $0 }
            case .home: ids[.home] = [source.statEnergyTo].compactMap { $0 }
            case .battery:
                let stats = source.batteryEnergyStats
                ids[.toBattery, default: []] += stats.charge
                ids[.fromBattery, default: []] += stats.discharge
            case .grid:
                if let from = source.statEnergyFrom { ids[.fromGrid, default: []].append(from) }
                if let to = source.statEnergyTo { ids[.toGrid, default: []].append(to) }
            case .gas, .water: break
            }
        }
        if batteries.contains(where: { !$0.batteryFlows.isEmpty }) {
            ids[.gridToBattery] = batteries.compactMap(\.batteryFlows.gridToBattery)
            ids[.solarToBattery] = batteries.compactMap(\.batteryFlows.solarToBattery)
            ids[.batteryToHome] = batteries.compactMap(\.batteryFlows.batteryToHome)
            ids[.batteryToGrid] = batteries.compactMap(\.batteryFlows.batteryToGrid)
            let totalsBatteries = batteries.filter(\.batteryFlows.isEmpty)
            ids[.toBatteryTotals] = totalsBatteries.flatMap(\.batteryEnergyStats.charge)
            ids[.fromBatteryTotals] = totalsBatteries.flatMap(\.batteryEnergyStats.discharge)
        }
        var timestamps = Set<Date>()
        for (key, statIDs) in ids {
            var perPeriod: [Date: Double] = [:]
            var sum = 0.0
            for id in statIDs {
                for row in stats[id] ?? [] {
                    guard let change = row.change else { continue }
                    sum += change
                    perPeriod[row.start, default: 0] += change
                    timestamps.insert(row.start)
                }
            }
            series[key] = perPeriod
            totals[key] = sum
        }
        self.timestamps = timestamps.sorted()
    }
}

/// How energy (or power) of one period splits into flows (`computeConsumptionSingle`).
public struct EnergyFlows: Sendable, Equatable {
    public var usedSolar = 0.0
    public var usedGrid = 0.0
    public var usedBattery = 0.0
    public var usedTotal = 0.0
    public var gridToBattery = 0.0
    public var batteryToGrid = 0.0
    public var solarToBattery = 0.0
    public var solarToGrid = 0.0

    public init() {}

    /// Inputs; leave a meter nil when it isn't configured (not 0).
    public struct Input: Sendable {
        public var fromGrid: Double?
        public var toGrid: Double?
        public var solar: Double?
        public var toBattery: Double?
        public var fromBattery: Double?
        public init(fromGrid: Double? = nil, toGrid: Double? = nil, solar: Double? = nil, toBattery: Double? = nil, fromBattery: Double? = nil) {
            self.fromGrid = fromGrid; self.toGrid = toGrid; self.solar = solar
            self.toBattery = toBattery; self.fromBattery = fromBattery
        }
    }

    public struct Measured: Sendable {
        public var gridToBattery = 0.0, solarToBattery = 0.0, batteryToHome = 0.0, batteryToGrid = 0.0
        public init(gridToBattery: Double = 0, solarToBattery: Double = 0, batteryToHome: Double = 0, batteryToGrid: Double = 0) {
            self.gridToBattery = gridToBattery; self.solarToBattery = solarToBattery
            self.batteryToHome = batteryToHome; self.batteryToGrid = batteryToGrid
        }
    }

    public static func compute(_ data: Input, measured: Measured? = nil, usedTotal: Double? = nil) -> EnergyFlows {
        guard let measured else { return infer(data, usedTotal: usedTotal) }
        func clamp(_ value: Double?) -> Double { max(value ?? 0, 0) }
        func metered(_ meter: Double?, _ flow: Double) -> Double { meter == nil ? 0 : flow }
        let gridToBattery = clamp(measured.gridToBattery)
        let solarToBattery = clamp(measured.solarToBattery)
        let batteryToHome = clamp(measured.batteryToHome)
        let batteryToGrid = clamp(measured.batteryToGrid)
        let fromGrid = clamp(data.fromGrid), toGrid = clamp(data.toGrid), solar = clamp(data.solar)
        let toBattery = clamp(data.toBattery) + metered(data.fromGrid, gridToBattery) + metered(data.solar, solarToBattery)
        let fromBattery = clamp(data.fromBattery) + batteryToHome + metered(data.toGrid, batteryToGrid)
        let total = usedTotal ?? (fromGrid + solar + fromBattery - toGrid - toBattery)
        var inferred = infer(
            Input(fromGrid: max(fromGrid - gridToBattery, 0), toGrid: max(toGrid - batteryToGrid, 0),
                  solar: max(solar - solarToBattery, 0), toBattery: data.toBattery, fromBattery: data.fromBattery),
            usedTotal: max(total - batteryToHome, 0)
        )
        inferred.gridToBattery += gridToBattery
        inferred.solarToBattery += solarToBattery
        inferred.batteryToGrid += batteryToGrid
        inferred.usedBattery += batteryToHome
        inferred.usedTotal = total
        return inferred
    }

    /// `inferConsumption`: priority solar→battery, solar→grid, battery→grid, grid→battery,
    /// then solar, battery and grid to the home.
    static func infer(_ data: Input, usedTotal: Double?) -> EnergyFlows {
        var toGrid = max(data.toGrid ?? 0, 0)
        var toBattery = max(data.toBattery ?? 0, 0)
        var solar = max(data.solar ?? 0, 0)
        var fromGrid = max(data.fromGrid ?? 0, 0)
        var fromBattery = max(data.fromBattery ?? 0, 0)
        let total = usedTotal ?? (fromGrid + solar + fromBattery - toGrid - toBattery)
        var remaining = max(total, 0)
        var result = EnergyFlows()
        result.usedTotal = total

        let excessGrid = max(0, min(toBattery, fromGrid - remaining))
        result.gridToBattery += excessGrid
        toBattery -= excessGrid
        fromGrid -= excessGrid

        result.solarToBattery = min(solar, toBattery)
        toBattery -= result.solarToBattery
        solar -= result.solarToBattery

        result.solarToGrid = min(solar, toGrid)
        toGrid -= result.solarToGrid
        solar -= result.solarToGrid

        result.batteryToGrid = min(fromBattery, toGrid)
        fromBattery -= result.batteryToGrid

        let gridToBattery2 = min(fromGrid, toBattery)
        result.gridToBattery += gridToBattery2
        fromGrid -= gridToBattery2

        result.usedSolar = min(remaining, solar)
        remaining -= result.usedSolar
        result.usedBattery = min(fromBattery, remaining)
        remaining -= result.usedBattery
        result.usedGrid = min(remaining, fromGrid)
        return result
    }
}

/// `computeConsumptionData`: flows per period and in total.
public struct EnergyConsumption: Sendable, Equatable {
    public var perPeriod: [Date: EnergyFlows] = [:]
    public var total = EnergyFlows()

    public init(_ sums: EnergySums) {
        let measured = sums.hasMeasuredBatteryFlows
        let toBattery = sums.series[measured ? .toBatteryTotals : .toBattery]
        let fromBattery = sums.series[measured ? .fromBatteryTotals : .fromBattery]
        func at(_ series: [Date: Double]?, _ t: Date) -> Double? { series.map { $0[t] ?? 0 } }
        for t in sums.timestamps {
            let home = sums.value(.home, at: t)
            var flows = EnergyFlows.compute(
                .init(fromGrid: at(sums.series[.fromGrid], t), toGrid: at(sums.series[.toGrid], t),
                      solar: at(sums.series[.solar], t), toBattery: at(toBattery, t), fromBattery: at(fromBattery, t)),
                measured: measured ? .init(gridToBattery: sums.value(.gridToBattery, at: t) ?? 0, solarToBattery: sums.value(.solarToBattery, at: t) ?? 0,
                                           batteryToHome: sums.value(.batteryToHome, at: t) ?? 0, batteryToGrid: sums.value(.batteryToGrid, at: t) ?? 0) : nil
            )
            if let home { flows.usedTotal = max(home, 0) }
            perPeriod[t] = flows
            total.usedTotal += flows.usedTotal
            total.usedGrid += flows.usedGrid
            total.usedSolar += flows.usedSolar
            total.usedBattery += flows.usedBattery
            total.gridToBattery += flows.gridToBattery
            total.batteryToGrid += flows.batteryToGrid
            total.solarToBattery += flows.solarToBattery
            total.solarToGrid += flows.solarToGrid
        }
    }
}

public enum EnergyGauges {
    /// Self-sufficiency in % (`hui-energy-self-sufficiency-gauge-card`).
    public static func selfSufficiency(_ sums: EnergySums) -> Double? {
        let used = max(0, EnergyConsumption(sums).total.usedTotal)
        guard used > 0 else { return nil }
        return (1 - min(1, (sums.total(.fromGrid) ?? 0) / used)) * 100
    }

    /// Grid neutrality in −1…1: negative = net export (`hui-energy-grid-neutrality-gauge-card`).
    public static func gridNeutrality(_ sums: EnergySums) -> Double? {
        guard sums.totals[.fromGrid] != nil else { return nil }
        let consumed = sums.total(.fromGrid) ?? 0
        let returned = sums.total(.toGrid) ?? 0
        if returned > consumed { return (1 - consumed / returned) * -1 }
        if returned < consumed { return 1 - returned / consumed }
        return 0
    }

    /// Share of low-carbon energy in % (`hui-energy-carbon-consumed-gauge-card`).
    public static func lowCarbon(_ sums: EnergySums, fossil: [String: Double]?) -> Double? {
        guard let fossil else { return nil }
        let highCarbon = fossil.values.reduce(0, +)
        let consumed = (sums.total(.fromGrid) ?? 0) + max(0, (sums.total(.solar) ?? 0) - (sums.total(.toGrid) ?? 0))
        guard consumed > 0 else { return nil }
        return ((1 - highCarbon / consumed) * 100).rounded()
    }

    /// Share of solar production used at home in % (`calculateSolarConsumedGauge`), tracking
    /// battery contents last-in-first-out.
    public static func solarConsumed(_ sums: EnergySums, hasBattery: Bool) -> Double? {
        guard let solar = sums.total(.solar), solar > 0 else { return nil }
        let consumption = EnergyConsumption(sums)
        if !hasBattery { return consumption.total.usedSolar / solar * 100 }
        var consumed = 0.0, returned = 0.0
        var stack: [(solar: Bool, value: Double)] = []
        func drain(_ amount: Double) -> (Double, Bool) {
            let last = stack[stack.count - 1]
            if amount >= last.value { stack.removeLast(); return (last.value, last.solar) }
            stack[stack.count - 1].value -= amount
            return (amount, last.solar)
        }
        for t in sums.timestamps {
            let flows = consumption.perPeriod[t] ?? EnergyFlows()
            consumed += flows.usedSolar
            returned += flows.solarToGrid
            if flows.gridToBattery > 0 { stack.append((false, flows.gridToBattery)) }
            if flows.solarToBattery > 0 { stack.append((true, flows.solarToBattery)) }
            var used = flows.usedBattery
            while used > 0, !stack.isEmpty {
                let (energy, fromSolar) = drain(used)
                if fromSolar { consumed += energy }
                used -= energy
            }
            var toGrid = flows.batteryToGrid
            while toGrid > 0, !stack.isEmpty {
                let (energy, fromSolar) = drain(toGrid)
                if fromSolar { returned += energy }
                toGrid -= energy
            }
        }
        let production = consumed + returned
        return production > 0 ? consumed / production * 100 : nil
    }
}

public enum EnergyPeriod {
    /// `getSuggestedPeriod`: statistics period for a range (fine = power statistics).
    public static func suggested(start: Date, end: Date?, fine: Bool = false, calendar: Calendar = .current, now: Date = Date()) -> String {
        let days = calendar.dateComponents([.day], from: start, to: end ?? now).day ?? 0
        if fine { return days > 64 ? "day" : days > 8 ? "hour" : "5minute" }
        let firstOfMonth = calendar.component(.day, from: start) == 1
        let endIsLastOfMonth = end.map { calendar.component(.day, from: calendar.date(byAdding: .day, value: 1, to: $0) ?? $0) == 1 } ?? true
        if firstOfMonth && endIsLastOfMonth && days > 35 { return "month" }
        return days > 2 ? "day" : "hour"
    }
}

/// Energy and power values in short form, like `formatConsumptionShort` / `formatPowerShort`.
public enum EnergyFormat {
    /// The unit `energy` picks for a value, to show several values in the same one.
    public static func energyUnit(_ kWh: Double) -> String {
        let value = abs(kWh)
        return value == 0 ? "kWh" : value < 1 ? "Wh" : value < 1000 ? "kWh" : value < 1_000_000 ? "MWh" : "GWh"
    }

    public static func energy(_ kWh: Double, in unit: String, locale: Locale = .current) -> String {
        let factor: Double = ["Wh": 1000, "MWh": 0.001, "GWh": 0.000_001][unit] ?? 1
        return "\(number(kWh * factor, locale: locale)) \(unit)"
    }

    public static func energy(_ kWh: Double, unit: String = "kWh", locale: Locale = .current) -> String {
        let units = ["Wh", "kWh", "MWh", "GWh"]
        guard var index = units.firstIndex(of: unit) else { return "\(number(kWh, locale: locale)) \(unit)" }
        var value = kWh
        while abs(value) < 1, index > 0, value != 0 { value *= 1000; index -= 1 }
        while abs(value) >= 1000, index < units.count - 1 { value /= 1000; index += 1 }
        return "\(number(value, locale: locale)) \(units[index])"
    }

    public static func power(_ watts: Double, locale: Locale = .current) -> String {
        let units = ["W", "kW", "MW", "GW"]
        var value = watts, index = 0
        while abs(value) >= 1000, index < units.count - 1 { value /= 1000; index += 1 }
        let digits = index == 0 ? 0 : 2
        return "\(value.formatted(.number.precision(.fractionLength(0...digits)).locale(locale))) \(units[index])"
    }

    static func number(_ value: Double, locale: Locale) -> String {
        let digits = abs(value) < 10 ? 2 : abs(value) < 100 ? 1 : 0
        return value.formatted(.number.precision(.fractionLength(0...digits)).locale(locale))
    }

    /// Converts a power reading to W by its unit (`normalizeValueBySIPrefix`).
    public static func watts(_ value: Double, unit: String?) -> Double {
        switch unit {
        case "kW": value * 1000
        case "MW": value * 1_000_000
        case "GW": value * 1_000_000_000
        case "mW": value / 1000
        default: value
        }
    }

    /// Flow-rate units to L/min (`FLOW_RATE_TO_LMIN`).
    public static func litersPerMinute(_ value: Double, unit: String?) -> Double {
        let gallon = 3.785411784
        let factor: Double = switch unit {
        case "m³/h": 1000.0 / 60
        case "m³/min": 1000
        case "m³/s": 60000
        case "ft³/min": 28.316846592
        case "L/h": 1.0 / 60
        case "L/s": 60
        case "gal/h": gallon / 60
        case "gal/min": gallon
        case "gal/d": gallon / 1440
        case "mL/s": 0.06
        default: 1
        }
        return value * factor
    }
}
