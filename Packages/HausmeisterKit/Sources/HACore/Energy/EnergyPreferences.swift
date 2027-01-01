import Foundation

/// The energy dashboard configuration (`energy/get_prefs`), in the format of HA 2025.12+
/// (`energy_sources` with one object per grid connection). The older grid format with
/// `flow_from` / `flow_to` lists is flattened into the same shape.
public struct EnergyPreferences: Sendable, Equatable {
    public enum SourceType: String, Sendable {
        case grid, solar, battery, gas, water, home
    }

    /// One source; fields not used by a type stay nil.
    public struct Source: Sendable, Equatable {
        public let type: SourceType
        public var name: String?
        /// Import / production / out of the battery / usage meter.
        public var statEnergyFrom: String?
        /// Export / into the battery / home meter.
        public var statEnergyTo: String?
        public var statCost: String?
        public var statCompensation: String?
        public var numberEnergyPrice: Double?
        public var numberEnergyPriceExport: Double?
        public var entityEnergyPrice: String?
        public var entityEnergyPriceExport: String?
        /// Power or flow rate sensor (signed: grid + import, battery + discharge).
        public var statRate: String?
        public var solarForecastEntries: [String] = []
        /// Batteries configured per direction instead of totals.
        public var batteryFlows = BatteryFlows()
        public var batteryFlowRates = BatteryFlows()
        public var statSoc: String?
        /// Capacity of a battery in kWh, or the sensor that has it.
        public var capacity: Double?
        public var capacityEntity: String?

        public init(type: SourceType) { self.type = type }
    }

    /// Direction statistics of a battery (`stat_energy_from_grid`, …).
    public struct BatteryFlows: Sendable, Equatable {
        public var gridToBattery: String?
        public var solarToBattery: String?
        public var batteryToHome: String?
        public var batteryToGrid: String?
        public var isEmpty: Bool { gridToBattery == nil && solarToBattery == nil && batteryToHome == nil && batteryToGrid == nil }
        public init() {}
    }

    public struct Device: Sendable, Equatable, Identifiable {
        public let statConsumption: String
        public let statRate: String?
        public let name: String?
        /// Parent device whose meter already contains this one.
        public let includedInStat: String?
        public var id: String { statConsumption }
    }

    public var sources: [Source] = []
    public var devices: [Device] = []
    public var waterDevices: [Device] = []
    public var gasDevices: [Device] = []

    public static let empty = EnergyPreferences()

    public init() {}

    public init(json: JSONValue) {
        for item in json["energy_sources"]?.arrayValue ?? [] {
            sources += Self.parseSources(item)
        }
        devices = Self.parseDevices(json["device_consumption"])
        waterDevices = Self.parseDevices(json["device_consumption_water"])
        gasDevices = Self.parseDevices(json["device_consumption_gas"])
    }

    public func sources(_ type: SourceType) -> [Source] { sources.filter { $0.type == type } }
    /// Several sources of one type, which cards can show as one (`hasCombinableEnergySources`).
    public func hasCombinableSources(_ types: Set<SourceType>) -> Bool { types.contains { sources($0).count > 1 } }
    public var hasBattery: Bool { sources.contains { $0.type == .battery } }

    private static func parseSources(_ item: JSONValue) -> [Source] {
        guard let typeName = item["type"]?.stringValue, let type = SourceType(rawValue: typeName) else { return [] }
        func base() -> Source {
            var source = Source(type: type)
            source.name = item["name"]?.stringValue
            source.statRate = item["stat_rate"]?.stringValue ?? item["power_config"]?["stat_rate"]?.stringValue
            source.statCost = item["stat_cost"]?.stringValue
            source.entityEnergyPrice = item["entity_energy_price"]?.stringValue
            source.numberEnergyPrice = item["number_energy_price"]?.doubleValue
            return source
        }
        // Legacy grid: lists of import and export meters.
        if type == .grid, item["flow_from"] != nil || item["flow_to"] != nil {
            var result: [Source] = []
            for flow in item["flow_from"]?.arrayValue ?? [] {
                var source = Source(type: .grid)
                source.statEnergyFrom = flow["stat_energy_from"]?.stringValue
                source.statCost = flow["stat_cost"]?.stringValue
                source.entityEnergyPrice = flow["entity_energy_price"]?.stringValue
                source.numberEnergyPrice = flow["number_energy_price"]?.doubleValue
                result.append(source)
            }
            for flow in item["flow_to"]?.arrayValue ?? [] {
                var source = Source(type: .grid)
                source.statEnergyTo = flow["stat_energy_to"]?.stringValue
                source.statCompensation = flow["stat_compensation"]?.stringValue
                source.entityEnergyPriceExport = flow["entity_energy_price"]?.stringValue
                source.numberEnergyPriceExport = flow["number_energy_price"]?.doubleValue
                result.append(source)
            }
            if let rate = item["power"]?.arrayValue?.first?["stat_rate"]?.stringValue, !result.isEmpty {
                result[0].statRate = rate
            }
            return result
        }
        var source = base()
        source.statEnergyFrom = item["stat_energy_from"]?.stringValue
        source.statEnergyTo = item["stat_energy_to"]?.stringValue
        source.statCompensation = item["stat_compensation"]?.stringValue
        source.entityEnergyPriceExport = item["entity_energy_price_export"]?.stringValue
        source.numberEnergyPriceExport = item["number_energy_price_export"]?.doubleValue
        source.solarForecastEntries = item["config_entry_solar_forecast"]?.arrayValue?.compactMap(\.stringValue) ?? []
        source.statSoc = item["stat_soc"]?.stringValue
        source.capacity = item["capacity"]?.doubleValue
        source.capacityEntity = item["entity_capacity"]?.stringValue
        if type == .battery {
            source.batteryFlows.gridToBattery = item["stat_energy_from_grid"]?.stringValue
            source.batteryFlows.solarToBattery = item["stat_energy_from_solar"]?.stringValue
            source.batteryFlows.batteryToHome = item["stat_energy_to_home"]?.stringValue
            source.batteryFlows.batteryToGrid = item["stat_energy_to_grid"]?.stringValue
            let rates = item["power_config"]
            source.batteryFlowRates.gridToBattery = rates?["stat_rate_from_grid"]?.stringValue
            source.batteryFlowRates.solarToBattery = rates?["stat_rate_from_solar"]?.stringValue
            source.batteryFlowRates.batteryToHome = rates?["stat_rate_to_home"]?.stringValue
            source.batteryFlowRates.batteryToGrid = rates?["stat_rate_to_grid"]?.stringValue
        }
        return [source]
    }

    private static func parseDevices(_ json: JSONValue?) -> [Device] {
        (json?.arrayValue ?? []).compactMap { item in
            guard let stat = item["stat_consumption"]?.stringValue else { return nil }
            return Device(statConsumption: stat, statRate: item["stat_rate"]?.stringValue,
                          name: item["name"]?.stringValue, includedInStat: item["included_in_stat"]?.stringValue)
        }
    }
}

extension EnergyPreferences.Source {
    /// Statistics into (`charge`) and out of (`discharge`) a battery.
    public var batteryEnergyStats: (charge: [String], discharge: [String]) {
        if batteryFlows.isEmpty {
            return ([statEnergyTo].compactMap { $0 }, [statEnergyFrom].compactMap { $0 })
        }
        return ([batteryFlows.gridToBattery, batteryFlows.solarToBattery].compactMap { $0 },
                [batteryFlows.batteryToHome, batteryFlows.batteryToGrid].compactMap { $0 })
    }
}

/// `energy/info`: cost sensors created by the energy integration.
public struct EnergyInfo: Sendable, Equatable {
    public var costSensors: [String: String] = [:]
    public var solarForecastDomains: [String] = []

    public init() {}
    public init(json: JSONValue) {
        for (key, value) in json["cost_sensors"]?.objectValue ?? [:] {
            if let id = value.stringValue { costSensors[key] = id }
        }
        solarForecastDomains = json["solar_forecast_domains"]?.arrayValue?.compactMap(\.stringValue) ?? []
    }
}

extension EnergyPreferences {
    /// `getReferencedStatisticIds`: energy statistics (and cost sensors) of the chosen kinds.
    public func referencedStatistics(info: EnergyInfo, include: Set<String>? = nil) -> [String] {
        var ids: [String] = []
        func wanted(_ kind: String) -> Bool { include?.contains(kind) ?? true }
        for source in sources where wanted(source.type.rawValue) {
            switch source.type {
            case .solar:
                ids += [source.statEnergyFrom].compactMap { $0 }
            case .home:
                ids += [source.statEnergyTo].compactMap { $0 }
            case .gas, .water:
                guard let from = source.statEnergyFrom else { continue }
                ids.append(from)
                ids += [source.statCost, info.costSensors[from]].compactMap { $0 }
            case .battery:
                let stats = source.batteryEnergyStats
                ids += stats.discharge + stats.charge
            case .grid:
                if let from = source.statEnergyFrom {
                    ids.append(from)
                    ids += [source.statCost, info.costSensors[from]].compactMap { $0 }
                }
                if let to = source.statEnergyTo {
                    ids.append(to)
                    ids += [source.statCompensation, info.costSensors[to]].compactMap { $0 }
                }
            }
        }
        if wanted("device") { ids += devices.map(\.statConsumption) }
        if wanted("water") { ids += waterDevices.map(\.statConsumption) }
        if wanted("gas") { ids += gasDevices.map(\.statConsumption) }
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }

    /// `getReferencedStatisticIdsPower`: power / flow-rate sensors.
    public var referencedPowerStatistics: [String] {
        var ids = sources.compactMap(\.statRate)
        ids += (devices + waterDevices + gasDevices).compactMap(\.statRate)
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }
}
