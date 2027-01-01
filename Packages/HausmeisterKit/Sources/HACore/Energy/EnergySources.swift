import Foundation

// MARK: - Usage graph

/// One series of the usage graph (`hui-energy-usage-graph-card`): a grid connection or battery
/// on its own, or what can only be told for all of them together.
public struct EnergyUsageSeries: Sendable, Equatable, Identifiable {
    /// In stacking order.
    public enum Kind: String, Sendable, CaseIterable {
        case toBattery, toGrid, usedSolar, fromBattery, usedBattery, fromGrid, usedGrid, usedHome
    }

    public let kind: Kind
    /// Position among the sources of its type; nil for a sum of all sources.
    public let index: Int?
    public let source: EnergyPreferences.Source?
    /// kWh per period start; export and charging are negative.
    public internal(set) var values: [Date: Double]

    public var id: String { "\(kind.rawValue)|\(index.map(String.init) ?? "")" }

    public static func build(prefs: EnergyPreferences, stats: [String: [HAStatisticPoint]], combine: Bool) -> [EnergyUsageSeries] {
        let sums = EnergySums(prefs: prefs, stats: stats)
        let consumption = EnergyConsumption(sums)
        func perPeriod(_ value: (EnergyFlows, Date) -> Double) -> [Date: Double] {
            Dictionary(uniqueKeysWithValues: sums.timestamps.map { ($0, value(consumption.perPeriod[$0] ?? EnergyFlows(), $0)) })
        }
        func sum(_ ids: [String]) -> [Date: Double] { EnergyStatistics.sum(ids, in: stats).values }

        /// The series of one direction, by source or as one.
        func series(_ kind: Kind, _ sources: [EnergyPreferences.Source], ids: (EnergyPreferences.Source) -> [String]) -> [EnergyUsageSeries] {
            if combine, sources.count > 1 {
                return [EnergyUsageSeries(kind: kind, index: nil, source: nil, values: sum(sources.flatMap(ids)))]
            }
            return sources.enumerated().map { EnergyUsageSeries(kind: kind, index: $0.offset, source: $0.element, values: sum(ids($0.element))) }
        }

        let grids = prefs.sources(.grid), batteries = prefs.sources(.battery)
        let combinesBatteries = combine && batteries.count > 1
        var fromGrid = series(.fromGrid, grids.filter { $0.statEnergyFrom != nil }) { [$0.statEnergyFrom].compactMap { $0 } }
        let toGrid = series(.toGrid, grids.filter { $0.statEnergyTo != nil }) { [$0.statEnergyTo].compactMap { $0 } }
        let toBattery = series(.toBattery, batteries) { $0.batteryEnergyStats.charge }
        var fromBattery = series(.fromBattery, batteries) { battery in
            // A measured battery's own series only has what reached the home.
            battery.batteryFlows.isEmpty || combinesBatteries ? battery.batteryEnergyStats.discharge : [battery.batteryFlows.batteryToHome].compactMap { $0 }
        }
        var result: [EnergyUsageSeries] = []

        if !batteries.isEmpty {
            let combined: [Date: Double]
            if sums.hasMeasuredBatteryFlows, !combinesBatteries {
                // Measured batteries have their own bars, only the rest is estimated.
                var estimated = fromBattery.filter { $0.source?.batteryFlows.isEmpty ?? true }
                let used = perPeriod { flows, t in flows.usedBattery - max(sums.value(.batteryToHome, at: t) ?? 0, 0) }
                let notUsed = perPeriod { _, t in (sums.value(.fromBatteryTotals, at: t) ?? 0) - (used[t] ?? 0) }
                combined = splitUsed(&estimated, notUsed: notUsed, used: used)
                fromBattery = fromBattery.map { original in estimated.first { $0.id == original.id } ?? original }
            } else {
                combined = splitUsed(&fromBattery, notUsed: perPeriod { flows, t in (sums.value(.fromBattery, at: t) ?? 0) - flows.usedBattery },
                                     used: perPeriod { flows, _ in flows.usedBattery })
            }
            result.append(EnergyUsageSeries(kind: .usedBattery, index: nil, source: nil, values: combined))
        }
        if !fromGrid.isEmpty, !batteries.isEmpty {
            // Measured flows can leave grid import that no estimate covers.
            let notUsed = perPeriod { flows, t in
                sums.hasMeasuredBatteryFlows ? (sums.value(.fromGrid, at: t) ?? 0) - flows.usedGrid : flows.gridToBattery
            }
            let combined = splitUsed(&fromGrid, notUsed: notUsed, used: perPeriod { flows, _ in flows.usedGrid })
            result.append(EnergyUsageSeries(kind: .usedGrid, index: nil, source: nil, values: combined))
        }
        if !prefs.sources(.solar).isEmpty {
            result.append(EnergyUsageSeries(kind: .usedSolar, index: nil, source: nil, values: perPeriod { flows, _ in flows.usedSolar }))
        }
        if !prefs.sources(.home).isEmpty {
            result.append(EnergyUsageSeries(kind: .usedHome, index: nil, source: nil, values: perPeriod { flows, _ in
                max(0, flows.usedTotal - flows.usedGrid - flows.usedSolar - flows.usedBattery)
            }))
        }
        result += fromGrid + fromBattery + (toGrid + toBattery).map { series in
            var series = series
            series.values = series.values.mapValues { -$0 }
            return series
        }
        let order = Kind.allCases
        return result.filter { !$0.values.isEmpty }
            .sorted { (order.firstIndex(of: $0.kind)!, $0.index ?? -1) < (order.firstIndex(of: $1.kind)!, $1.index ?? -1) }
    }

    /// Sources below this share of a period can't move a bar visibly, e.g. the last increment of
    /// a tariff meter just after the switch.
    private static let negligibleShare = 0.01

    /// `buildCombinedUsed`: where part of the energy did not reach the home (the grid charging a
    /// battery, a battery exporting) and several sources have data, nobody knows whose part that
    /// was. These periods are taken out of the sources and returned for all of them together.
    static func splitUsed(_ sources: inout [EnergyUsageSeries], notUsed: [Date: Double], used: [Date: Double]) -> [Date: Double] {
        func rounded(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }
        var combined: [Date: Double] = [:]
        for (t, rest) in notUsed where rounded(rest) != 0 {
            let total = sources.reduce(0) { $0 + ($1.values[t] ?? 0) }
            let active = sources.indices.filter { (sources[$0].values[t] ?? 0) > total * negligibleShare }
            for index in sources.indices { sources[index].values[t] = nil }
            let value = used[t] ?? 0
            if active.count == 1 {
                sources[active[0]].values[t] = value
            } else if rounded(value) != 0 {
                combined[t] = value
            }
        }
        return combined
    }
}

enum EnergyStatistics {
    /// `change` of several statistics, per period and in total.
    static func sum(_ ids: [String], in stats: [String: [HAStatisticPoint]]) -> (values: [Date: Double], total: Double) {
        var values: [Date: Double] = [:]
        var total = 0.0
        for id in ids {
            for row in stats[id] ?? [] {
                guard let change = row.change else { continue }
                values[row.start, default: 0] += change
                total += change
            }
        }
        return (values, total)
    }
}

// MARK: - Live power

/// Current power per source (`_computePowerData`), in W.
public struct EnergyLivePower: Sendable {
    public var solar = 0.0, fromGrid = 0.0, toGrid = 0.0, fromBattery = 0.0, toBattery = 0.0
    public var flows = EnergyFlows()
    public var measured: EnergyFlows.Measured?

    /// - Parameter watts: reading of a power sensor.
    public init(prefs: EnergyPreferences, watts: (String) -> Double) {
        for rate in prefs.sources(.solar).compactMap(\.statRate) { solar += max(0, watts(rate)) }
        let gridRates = prefs.sources(.grid).compactMap(\.statRate)
        for rate in gridRates {
            let value = watts(rate)
            if value > 0 { fromGrid += value } else { toGrid -= value }
        }
        // Momentary power flows in one direction across all batteries; those with direction
        // sensors are measured instead.
        var net = 0.0
        for battery in prefs.sources(.battery) {
            let rates = battery.batteryFlowRates
            if !rates.isEmpty {
                func power(_ id: String?) -> Double { id.map { max(0, watts($0)) } ?? 0 }
                var sum = measured ?? EnergyFlows.Measured()
                sum.gridToBattery += power(rates.gridToBattery)
                sum.solarToBattery += power(rates.solarToBattery)
                sum.batteryToHome += power(rates.batteryToHome)
                sum.batteryToGrid += power(rates.batteryToGrid)
                measured = sum
            } else if let rate = battery.statRate {
                net += watts(rate)
            }
        }
        if net > 0 { fromBattery = net } else { toBattery = -net }
        let home = prefs.sources(.home).compactMap(\.statRate).first.map(watts)
        let hasSolar = prefs.sources(.solar).contains { $0.statRate != nil }
        flows = EnergyFlows.compute(
            .init(fromGrid: gridRates.isEmpty ? nil : fromGrid, toGrid: gridRates.isEmpty ? nil : toGrid,
                  solar: hasSolar ? solar : nil, toBattery: toBattery, fromBattery: fromBattery),
            measured: measured, usedTotal: home)
        if let measured {
            fromBattery += measured.batteryToHome + measured.batteryToGrid
            toBattery += measured.gridToBattery + measured.solarToBattery
        }
        flows.usedTotal = max(0, flows.usedTotal)
    }
}

// MARK: - Sankey

/// Sources, home and sinks of the energy and power Sankey cards with the flows between them.
/// With several sources of a type they are one node, or one each.
public struct EnergyFlowGraph: Sendable, Equatable {
    public static let home = "home"

    public enum Kind: String, Sendable {
        case battery, grid, solar
        case batteryIn = "battery_in", gridReturn = "grid_return"

        /// On the side of the sources, left of the home.
        public var isSource: Bool { self == .battery || self == .grid || self == .solar }
    }

    public struct Node: Sendable, Equatable, Identifiable {
        public let id: String
        public let kind: Kind
        public let value: Double
        /// Set when the node is one of several sources of its type.
        public var source: EnergyPreferences.Source?
        public var index = 0
        /// Its only sensor.
        public var entityID: String?
    }

    public struct Link: Sendable, Equatable {
        public let source: String
        public let target: String
        public var value: Double
    }

    public private(set) var nodes: [Node] = []
    public private(set) var links: [Link] = []
    public private(set) var homeValue = 0.0

    private typealias Share = (id: String, weight: Double)

    /// Which flow connects two types. Batteries with direction statistics measure some of them.
    private static let flows: [(from: Kind, to: Kind?, flow: @Sendable (EnergyFlows) -> Double, measured: (@Sendable (EnergyFlows.Measured) -> Double)?)] = [
        (.battery, nil, { $0.usedBattery }, { $0.batteryToHome }),
        (.grid, .batteryIn, { $0.gridToBattery }, { $0.gridToBattery }),
        (.solar, .batteryIn, { $0.solarToBattery }, { $0.solarToBattery }),
        (.grid, nil, { $0.usedGrid }, nil),
        (.solar, nil, { $0.usedSolar }, nil),
        (.battery, .gridReturn, { $0.batteryToGrid }, { $0.batteryToGrid }),
        (.solar, .gridReturn, { $0.solarToGrid }, nil),
    ]

    /// Splits `value` across every source and target by their shares on both ends
    /// (`addSplitSankeyLinks`).
    private mutating func add(_ value: Double, from sources: [Share], to targets: [Share]) {
        let sourceTotal = sources.reduce(0) { $0 + max($1.weight, 0) }, targetTotal = targets.reduce(0) { $0 + max($1.weight, 0) }
        guard value > 0, sourceTotal > 0, targetTotal > 0 else { return }
        for source in sources where source.weight > 0 {
            for target in targets where target.weight > 0 {
                let part = value * source.weight * target.weight / (sourceTotal * targetTotal)
                if let index = links.firstIndex(where: { $0.source == source.id && $0.target == target.id }) {
                    links[index].value += part
                } else {
                    links.append(Link(source: source.id, target: target.id, value: part))
                }
            }
        }
    }

    /// Energy of a period (`hui-energy-sankey-card`).
    public init(prefs: EnergyPreferences, stats: [String: [HAStatisticPoint]], combine: Bool) {
        let sums = EnergySums(prefs: prefs, stats: stats)
        let consumption = EnergyConsumption(sums)
        homeValue = max(0, consumption.total.usedTotal)

        struct Member { let id: String; var values: [Date: Double]?; var flows: EnergyPreferences.BatteryFlows? }
        var members: [Kind: [Member]] = [:]
        func group(_ kind: Kind, total: EnergySums.Key, _ sources: [EnergyPreferences.Source], _ ids: (EnergyPreferences.Source) -> [String]) {
            let all = prefs.sources(kind == .solar ? .solar : kind == .battery || kind == .batteryIn ? .battery : .grid)
            guard !combine, all.count > 1 else {
                members[kind] = [Member(id: kind.rawValue)]
                if let value = sums.totals[total] { nodes.append(Node(id: kind.rawValue, kind: kind, value: value)) }
                return
            }
            members[kind] = sources.enumerated().compactMap { index, source in
                let ids = ids(source)
                guard let first = ids.first else { return nil }
                let id = "\(kind.rawValue):\(first)"
                let (values, sum) = EnergyStatistics.sum(ids, in: stats)
                nodes.append(Node(id: id, kind: kind, value: sum, source: source, index: index, entityID: ids.count == 1 ? first : nil))
                return Member(id: id, values: values, flows: source.batteryFlows.isEmpty ? nil : source.batteryFlows)
            }
        }
        let grids = prefs.sources(.grid), batteries = prefs.sources(.battery)
        group(.battery, total: .fromBattery, batteries) { $0.batteryEnergyStats.discharge }
        group(.batteryIn, total: .toBattery, batteries) { $0.batteryEnergyStats.charge }
        group(.grid, total: .fromGrid, grids.filter { $0.statEnergyFrom != nil }) { [$0.statEnergyFrom].compactMap { $0 } }
        group(.solar, total: .solar, prefs.sources(.solar)) { [$0.statEnergyFrom].compactMap { $0 } }
        group(.gridReturn, total: .toGrid, grids.filter { $0.statEnergyTo != nil }) { [$0.statEnergyTo].compactMap { $0 } }

        /// Members that take part in a flow by their share of it; measured ones have exact values.
        func shares(_ kind: Kind?, _ t: Date) -> [Share] {
            guard let kind else { return [(Self.home, 1)] }
            return (members[kind] ?? []).filter { $0.flows == nil }.map { member in (member.id, member.values.map { $0[t] ?? 0 } ?? 1) }
        }
        /// What a measured battery exchanged with the other end of a flow.
        func exact(_ member: Member, _ from: Kind, _ to: Kind?) -> [Date: Double] {
            let id = switch (from, to) {
            case (.battery, nil): member.flows?.batteryToHome
            case (.battery, .gridReturn): member.flows?.batteryToGrid
            case (.grid, .batteryIn): member.flows?.gridToBattery
            case (.solar, .batteryIn): member.flows?.solarToBattery
            default: String?.none
            }
            return id.map { EnergyStatistics.sum([$0], in: stats).values } ?? [:]
        }
        for (from, to, flow, measured) in Self.flows {
            let sources = (members[from] ?? []).filter { $0.flows != nil }.map { ($0.id, exact($0, from, to)) }
            let targets = to.map { kind in (members[kind] ?? []).filter { $0.flows != nil }.map { ($0.id, exact($0, from, to)) } } ?? []
            for t in sums.timestamps {
                for (id, values) in sources { add(values[t] ?? 0, from: [(id, 1)], to: shares(to, t)) }
                for (id, values) in targets { add(values[t] ?? 0, from: shares(from, t), to: [(id, 1)]) }
                var value = flow(consumption.perPeriod[t] ?? EnergyFlows())
                if !sources.isEmpty || !targets.isEmpty, let measured {
                    value -= max(0, measured(.init(gridToBattery: sums.value(.gridToBattery, at: t) ?? 0, solarToBattery: sums.value(.solarToBattery, at: t) ?? 0,
                                                   batteryToHome: sums.value(.batteryToHome, at: t) ?? 0, batteryToGrid: sums.value(.batteryToGrid, at: t) ?? 0)))
                }
                add(value, from: shares(from, t), to: shares(to, t))
            }
        }
    }

    /// Current power (`hui-power-sankey-card`).
    public init(prefs: EnergyPreferences, power: EnergyLivePower, combine: Bool, watts: (String) -> Double) {
        homeValue = max(0, power.flows.usedTotal)
        var members: [Kind: [Share]] = [:]
        func isSplit(_ type: EnergyPreferences.SourceType) -> Bool { !combine && prefs.sources(type).filter { $0.statRate != nil || !$0.batteryFlowRates.isEmpty }.count > 1 }
        func reading(_ id: String?) -> Double { id.map { max(0, watts($0)) } ?? 0 }
        func group(_ kind: Kind, _ type: EnergyPreferences.SourceType, total: Double, flowIDs: (EnergyPreferences.BatteryFlows) -> [String?] = { _ in [] }) {
            guard isSplit(type) else {
                members[kind] = [(kind.rawValue, 1)]
                nodes.append(Node(id: kind.rawValue, kind: kind, value: total))
                return
            }
            members[kind] = prefs.sources(type).enumerated().compactMap { index, source in
                let measured = source.batteryFlowRates.isEmpty ? nil : flowIDs(source.batteryFlowRates).compactMap { $0 }
                guard let id = measured.map(\.first) ?? source.statRate else { return nil }
                let value = measured.map { $0.reduce(0) { $0 + reading($1) } } ?? (kind.isSource ? 1 : -1) * watts(id)
                guard value > 0 else { return nil }
                let node = "\(kind.rawValue):\(id)"
                nodes.append(Node(id: node, kind: kind, value: value, source: source, index: index, entityID: (measured?.count ?? 1) == 1 ? id : nil))
                return measured == nil ? (node, value) : nil
            }
        }
        group(.battery, .battery, total: power.fromBattery) { [$0.batteryToHome, $0.batteryToGrid] }
        group(.batteryIn, .battery, total: power.toBattery) { [$0.gridToBattery, $0.solarToBattery] }
        group(.grid, .grid, total: power.fromGrid)
        group(.solar, .solar, total: power.solar)
        group(.gridReturn, .grid, total: power.toGrid)

        let home: [Share] = [(Self.home, 1)]
        if isSplit(.battery) {
            // One battery charging another; the type's net power doesn't show it.
            let out = members[.battery] ?? [], into = members[.batteryIn] ?? []
            add(min(out.reduce(0) { $0 + $1.weight }, into.reduce(0) { $0 + $1.weight }), from: out, to: into)
            for rates in prefs.sources(.battery).map(\.batteryFlowRates) where !rates.isEmpty {
                if let id = rates.batteryToHome ?? rates.batteryToGrid {
                    let battery: [Share] = [("\(Kind.battery.rawValue):\(id)", 1)]
                    add(reading(rates.batteryToHome), from: battery, to: home)
                    add(reading(rates.batteryToGrid), from: battery, to: members[.gridReturn] ?? [])
                }
                if let id = rates.gridToBattery ?? rates.solarToBattery {
                    let battery: [Share] = [("\(Kind.batteryIn.rawValue):\(id)", 1)]
                    add(reading(rates.gridToBattery), from: members[.grid] ?? [], to: battery)
                    add(reading(rates.solarToBattery), from: members[.solar] ?? [], to: battery)
                }
            }
        }
        for (from, to, flow, measured) in Self.flows {
            let exact = isSplit(.battery) ? power.measured.flatMap { values in measured.map { $0(values) } } ?? 0 : 0
            add(flow(power.flows) - exact, from: members[from] ?? [], to: to.map { members[$0] ?? [] } ?? home)
        }
    }
}

// MARK: - Distribution

/// The values of the distribution diagram (`hui-energy-distribution-card`), in kWh. What isn't
/// configured stays nil.
public struct EnergyDistribution: Sendable, Equatable {
    public enum RingPart: String, Sendable { case solar, battery, lowCarbon, grid }

    public var solar: Double?
    public var fromGrid: Double?
    public var toGrid: Double?
    public var toBattery: Double?
    public var fromBattery: Double?
    public var gas: Double?
    public var water: Double?
    /// Grid energy from low-carbon sources, when the CO2 Signal integration tells it.
    public var lowCarbon: Double?
    public var home = 0.0
    public var flows = EnergyFlows()
    /// Export that neither solar nor battery explain, from a source that isn't configured.
    public var homeToGrid = 0.0
    /// Shares of the energy used at home, clockwise; empty without consumption.
    public var ring: [(part: RingPart, share: Double)] = []

    public init(_ data: EnergyData) {
        let prefs = data.prefs, sums = data.sums
        flows = EnergyConsumption(sums).total
        let hasGrid = prefs.sources(.grid).contains { $0.statEnergyFrom != nil || $0.statEnergyTo != nil }
        func meters(_ type: EnergyPreferences.SourceType) -> Double? {
            let sources = prefs.sources(type)
            return sources.isEmpty ? nil : sources.compactMap { data.total($0.statEnergyFrom) }.reduce(0, +)
        }
        if !prefs.sources(.solar).isEmpty { solar = sums.total(.solar) ?? 0 }
        if hasGrid { fromGrid = sums.total(.fromGrid) ?? 0 }
        if prefs.sources(.grid).contains(where: { $0.statEnergyTo != nil }) { toGrid = sums.total(.toGrid) ?? 0 }
        if prefs.hasBattery {
            toBattery = sums.total(.toBattery) ?? 0
            fromBattery = sums.total(.fromBattery) ?? 0
        }
        gas = meters(.gas)
        water = meters(.water)
        home = max(0, flows.usedTotal)
        homeToGrid = max(0, (toGrid ?? 0) - (solar == nil ? 0 : flows.solarToGrid) - (fromBattery == nil ? 0 : flows.batteryToGrid))

        let usedSolar = max(0, flows.usedSolar), usedBattery = max(0, flows.usedBattery), usedGrid = max(0, flows.usedGrid)
        var highCarbonUsed: Double?
        if hasGrid, data.co2SignalEntity != nil, let fossil = data.fossil {
            let highCarbon = fossil.values.reduce(0, +), total = fromGrid ?? 0
            lowCarbon = total - highCarbon
            // Only what was used at home, not what went into the battery.
            highCarbonUsed = total > 0 ? min(usedGrid, max(0, highCarbon * usedGrid / total)) : 0
        }
        let used = usedSolar + usedBattery + usedGrid
        if used > 0 {
            let parts: [(part: RingPart, share: Double)] = [
                (.solar, usedSolar / used), (.battery, usedBattery / used),
                (.lowCarbon, highCarbonUsed.map { (usedGrid - $0) / used } ?? 0), (.grid, (highCarbonUsed ?? usedGrid) / used),
            ]
            ring = parts.filter { $0.share > 0 }
        }
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.solar == rhs.solar && lhs.fromGrid == rhs.fromGrid && lhs.toGrid == rhs.toGrid && lhs.toBattery == rhs.toBattery
            && lhs.fromBattery == rhs.fromBattery && lhs.gas == rhs.gas && lhs.water == rhs.water && lhs.lowCarbon == rhs.lowCarbon
            && lhs.home == rhs.home && lhs.flows == rhs.flows && lhs.homeToGrid == rhs.homeToGrid
            && lhs.ring.elementsEqual(rhs.ring) { $0 == $1 }
    }

    /// The unit of the largest value, used for all of them.
    public var unit: String {
        EnergyFormat.energyUnit([lowCarbon, solar, toGrid, fromGrid, home, toBattery, fromBattery].compactMap { $0 }.max() ?? 0)
    }

    /// Seconds a dot needs for its line: 6 for a trickle down to 1 for everything.
    public func duration(_ value: Double) -> Double {
        let total = max(0, flows.usedGrid) + homeToGrid + flows.usedSolar + flows.solarToGrid + flows.solarToBattery
            + max(0, flows.usedBattery) + flows.gridToBattery + flows.batteryToGrid
        return total > 0 ? 6 - min(1, value / total) * 5 : 6
    }

    /// Less than a Wh is noise from subtracting sums.
    public static func isFlowing(_ value: Double) -> Bool { (value * 1000).rounded() > 0 }

    /// State of charge of all batteries in %, weighted by capacity. Batteries without one count
    /// like the mean of the others.
    /// - Parameter reading: value and unit of a sensor.
    public static func stateOfCharge(_ prefs: EnergyPreferences, reading: (String) -> (value: Double, unit: String?)?) -> Double? {
        let batteries = prefs.sources(.battery).compactMap { source -> (soc: Double, capacity: Double?)? in
            guard let soc = source.statSoc.flatMap(reading)?.value, soc.isFinite else { return nil }
            let sensor = source.capacityEntity.flatMap(reading).flatMap { reading -> Double? in
                ["Wh": 0.001, "kWh": 1, "MWh": 1000][reading.unit ?? ""].map { reading.value * $0 }
            }
            return (soc, (source.capacityEntity == nil ? source.capacity : sensor).flatMap { $0 > 0 ? $0 : nil })
        }
        guard !batteries.isEmpty else { return nil }
        let known = batteries.compactMap(\.capacity)
        let mean = known.isEmpty ? 1 : known.reduce(0, +) / Double(known.count)
        let weights = batteries.map { $0.capacity ?? mean }
        return zip(batteries, weights).reduce(0) { $0 + $1.0.soc * $1.1 } / weights.reduce(0, +)
    }
}
