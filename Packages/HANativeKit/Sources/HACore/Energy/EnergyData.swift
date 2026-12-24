import Foundation

/// Everything the energy cards of one collection need for a period (`EnergyData` of the
/// frontend's `getEnergyData`).
public struct EnergyData: Sendable, Equatable {
    public var start: Date
    public var end: Date?
    public var period: String
    public var prefs: EnergyPreferences
    public var info: EnergyInfo
    /// Energy (kWh), water and gas (in their units) as `change`; power (kW) as `mean`.
    public var stats: [String: [HAStatisticPoint]] = [:]
    public var statsCompare: [String: [HAStatisticPoint]]?
    public var startCompare: Date?
    public var endCompare: Date?
    public var units: [String: String] = [:]
    public var co2SignalEntity: String?
    public var fossil: [String: Double]?
    public var waterUnit = "L"
    public var gasUnit = "m³"

    public init(start: Date, end: Date?, period: String, prefs: EnergyPreferences, info: EnergyInfo) {
        self.start = start
        self.end = end
        self.period = period
        self.prefs = prefs
        self.info = info
    }

    public var sums: EnergySums { EnergySums(prefs: prefs, stats: stats) }
    public var compareSums: EnergySums? { statsCompare.map { EnergySums(prefs: prefs, stats: $0) } }

    /// Sum of a statistic's `change` over the period (`calculateStatisticSumGrowth`).
    public func total(_ statID: String?, compare: Bool = false) -> Double? {
        guard let statID, let rows = (compare ? statsCompare : stats)?[statID], !rows.isEmpty else { return nil }
        let values = rows.compactMap(\.change)
        return values.isEmpty ? nil : values.reduce(0, +)
    }
}

public enum EnergyCompareMode: String, Sendable {
    case none = "", previous, yoy
}

extension HomeAssistantClient {
    public func energyPreferences() async throws -> EnergyPreferences {
        EnergyPreferences(json: try await send(["type": "energy/get_prefs"]))
    }

    public func energyInfo() async throws -> EnergyInfo {
        EnergyInfo(json: try await send(["type": "energy/info"]))
    }

    /// Unit of each statistic (`recorder/get_statistics_metadata`).
    public func statisticUnits(_ ids: [String]) async throws -> [String: String] {
        let json = try await send(["type": "recorder/get_statistics_metadata", "statistic_ids": .array(ids.map(JSONValue.string))])
        var units: [String: String] = [:]
        for item in json.arrayValue ?? [] {
            if let id = item["statistic_id"]?.stringValue {
                units[id] = item["statistics_unit_of_measurement"]?.stringValue ?? item["display_unit_of_measurement"]?.stringValue
            }
        }
        return units
    }

    /// Solar forecasts per config entry: Wh per period start (`energy/solar_forecast`).
    public func solarForecasts() async throws -> [String: [Date: Double]] {
        let json = try await send(["type": "energy/solar_forecast"])
        var result: [String: [Date: Double]] = [:]
        for (entry, value) in json.objectValue ?? [:] {
            var hours: [Date: Double] = [:]
            for (time, wh) in value["wh_hours"]?.objectValue ?? [:] {
                if let date = HADate.parse(time), let wh = wh.doubleValue { hours[date] = wh }
            }
            result[entry] = hours
        }
        return result
    }

    /// Loads the energy data for a period like the frontend's energy collection.
    public func energyData(prefs: EnergyPreferences, start: Date, end: Date?, compare: EnergyCompareMode = .none, calendar: Calendar = .current) async throws -> EnergyData {
        let info = try await energyInfo()
        let period = EnergyPeriod.suggested(start: start, end: end, calendar: calendar)
        let finePeriod = EnergyPeriod.suggested(start: start, end: end, fine: true, calendar: calendar)
        var data = EnergyData(start: start, end: end, period: period, prefs: prefs, info: info)

        let energyIDs = prefs.referencedStatistics(info: info, include: ["grid", "solar", "home", "battery", "gas", "device"])
        let waterIDs = prefs.referencedStatistics(info: info, include: ["water"])
        let powerIDs = prefs.referencedPowerStatistics
        let all = energyIDs + waterIDs + powerIDs
        data.units = all.isEmpty ? [:] : (try? await statisticUnits(all)) ?? [:]
        data.waterUnit = (prefs.sources(.water).compactMap(\.statEnergyFrom) + prefs.waterDevices.map(\.statConsumption)).lazy.compactMap { data.units[$0] }.first ?? (config?.unitSystem["volume"] == "gal" ? "gal" : "L")
        let gasUnit = (prefs.sources(.gas).compactMap(\.statEnergyFrom) + prefs.gasDevices.map(\.statConsumption)).lazy.compactMap { data.units[$0] }.first
        data.gasUnit = gasUnit ?? "m³"
        let gasIsVolume = ["m³", "ft³", "L", "CCF", "MCF"].contains(data.gasUnit)

        // Rarely used: CO2 Signal provides the fossil share of grid energy.
        data.co2SignalEntity = registry.entities.values.first { entity in
            entity.platform == "co2signal" && entities.state(entity.entityID)?.attributes["unit_of_measurement"]?.stringValue == "%"
        }?.entityID

        var energyUnits = ["energy": "kWh"]
        if gasIsVolume { energyUnits["volume"] = data.gasUnit }
        let waterUnits = ["volume": data.waterUnit]
        async let energy = energyIDs.isEmpty ? [:] : statistics(ids: energyIDs, start: start, end: end, period: period, types: ["change"], units: energyUnits)
        async let water = waterIDs.isEmpty ? [:] : statistics(ids: waterIDs, start: start, end: end, period: period, types: ["change"], units: waterUnits)
        async let power = powerIDs.isEmpty ? [:] : statistics(ids: powerIDs, start: start, end: end, period: finePeriod, types: ["mean"], units: ["power": "kW"])
        data.stats = try await energy.merging(water) { a, _ in a }.merging(power) { a, _ in a }

        if compare != .none {
            let (compareStart, compareEnd) = Self.compareRange(start: start, end: end, mode: compare, calendar: calendar)
            data.startCompare = compareStart
            data.endCompare = compareEnd
            async let energyCompare = energyIDs.isEmpty ? [:] : statistics(ids: energyIDs, start: compareStart, end: compareEnd, period: period, types: ["change"], units: energyUnits)
            async let waterCompare = waterIDs.isEmpty ? [:] : statistics(ids: waterIDs, start: compareStart, end: compareEnd, period: period, types: ["change"], units: waterUnits)
            data.statsCompare = try await energyCompare.merging(waterCompare) { a, _ in a }
        }

        let gridImports = prefs.sources(.grid).compactMap(\.statEnergyFrom)
        if let co2 = data.co2SignalEntity, !gridImports.isEmpty {
            var command: [String: JSONValue] = [
                "type": "energy/fossil_energy_consumption",
                "start_time": .string(HADate.format(start)),
                "end_time": .string(HADate.format(end ?? Date())),
                "energy_statistic_ids": .array(gridImports.map(JSONValue.string)),
                "co2_statistic_id": .string(co2),
                "period": .string(period),
            ]
            if period == "5minute" { command["period"] = "hour" }
            if let json = try? await send(command) {
                data.fossil = (json.objectValue ?? [:]).compactMapValues(\.doubleValue)
            }
        }
        return data
    }

    /// The period to compare with (`CompareMode.PREVIOUS` / `YOY`).
    public nonisolated static func compareRange(start: Date, end: Date?, mode: EnergyCompareMode, calendar: Calendar = .current, now: Date = Date()) -> (Date, Date) {
        let endDate = end ?? now
        if mode == .yoy {
            return (calendar.date(byAdding: .year, value: -1, to: start) ?? start,
                    calendar.date(byAdding: .year, value: -1, to: endDate) ?? endDate)
        }
        let isFirstOfMonth = calendar.component(.day, from: start) == 1
        let isLastOfMonth = calendar.component(.day, from: calendar.date(byAdding: .day, value: 1, to: endDate) ?? endDate) == 1
        let compareStart: Date
        if isFirstOfMonth && isLastOfMonth {
            let months = calendar.dateComponents([.month], from: start, to: endDate).month ?? 0
            compareStart = calendar.date(byAdding: .month, value: -months - 1, to: start) ?? start
        } else {
            let days = calendar.dateComponents([.day], from: start, to: endDate).day ?? 0
            compareStart = calendar.date(byAdding: .day, value: -(days + 1), to: start) ?? start
        }
        return (compareStart, start.addingTimeInterval(-0.001))
    }
}

// MARK: - Timer list

/// A timer of a `timer_list` entity (`timer_list/item/subscribe`).
public struct HATimerListTimer: Sendable, Equatable, Identifiable {
    public enum Status: String, Sendable { case active, paused, finished, cancelled }
    public let id: String
    public let name: String?
    public let status: Status
    public let createdDuration: Double
    public let totalDuration: Double
    public let finishesAt: Date?
    public let pausedRemaining: Double?
    public let endedAt: Date?

    public init?(json: JSONValue) {
        guard let id = json["timer_id"]?.stringValue,
              let status = json["status"]?.stringValue.flatMap(Status.init(rawValue:)) else { return nil }
        self.id = id
        name = json["name"]?.stringValue
        self.status = status
        createdDuration = json["created_duration"]?.doubleValue ?? 0
        totalDuration = json["total_duration"]?.doubleValue ?? 0
        finishesAt = json["finishes_at"]?.stringValue.flatMap(HADate.parse)
        pausedRemaining = json["paused_remaining"]?.doubleValue
        endedAt = json["ended_at"]?.stringValue.flatMap(HADate.parse)
    }

    /// Seconds left (`timerListTimerRemaining`).
    public func remaining(at now: Date = Date()) -> Double {
        switch status {
        case .active: finishesAt.map { max(0, $0.timeIntervalSince(now)) } ?? 0
        case .paused: pausedRemaining ?? 0
        default: 0
        }
    }

    /// Active and paused timers, and those finished in the last 5 minutes.
    public func isVisible(at now: Date = Date()) -> Bool {
        switch status {
        case .active, .paused: true
        case .finished: endedAt.map { now.timeIntervalSince($0) < 300 } ?? false
        case .cancelled: false
        }
    }

    /// "9:53" or "1:02:05" (`formatTimerListRemaining`).
    public static func format(_ seconds: Double) -> String {
        let total = Int(seconds.rounded(.up))
        let hours = total / 3600, minutes = (total % 3600) / 60, secs = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, secs) : String(format: "%d:%02d", minutes, secs)
    }

    /// Finished first, then active and paused, soonest first (`sortTimerListTimers`).
    public static func sorted(_ timers: [HATimerListTimer], at now: Date = Date()) -> [HATimerListTimer] {
        let order: [Status: Int] = [.finished: 0, .active: 1, .paused: 2, .cancelled: 3]
        return timers.sorted { a, b in
            let (oa, ob) = (order[a.status] ?? 9, order[b.status] ?? 9)
            return oa != ob ? oa < ob : a.remaining(at: now) < b.remaining(at: now)
        }
    }

    /// Applies a subscription message (`applyTimerListMessage`).
    public static func apply(_ message: JSONValue, to timers: [HATimerListTimer]) -> [HATimerListTimer] {
        if message["type"]?.stringValue == "timers" {
            return (message["timers"]?.arrayValue ?? []).compactMap(HATimerListTimer.init(json:))
        }
        guard let timer = message["timer"].flatMap(HATimerListTimer.init(json:)) else { return timers }
        if message["event_type"]?.stringValue == "removed" { return timers.filter { $0.id != timer.id } }
        return timers.contains { $0.id == timer.id } ? timers.map { $0.id == timer.id ? timer : $0 } : timers + [timer]
    }
}

extension HomeAssistantClient {
    /// Live timers of a `timer_list` entity.
    public func subscribeTimers(entityID: String) -> AsyncThrowingStream<[HATimerListTimer], Error> {
        let connection = connection
        return AsyncThrowingStream { continuation in
            let task = Task {
                var timers: [HATimerListTimer] = []
                let stream = await connection.subscribe(["type": "timer_list/item/subscribe", "entity_id": .string(entityID)])
                do {
                    for try await message in stream {
                        timers = HATimerListTimer.apply(message, to: timers)
                        continuation.yield(timers)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
