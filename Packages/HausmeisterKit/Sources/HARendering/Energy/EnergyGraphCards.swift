import Charts
import HACore
import HADashboard
import SwiftUI

/// A stacked bar series value.
struct EnergyBar: Identifiable {
    let series: String
    let date: Date
    let value: Double
    var id: String { "\(series)|\(date.timeIntervalSince1970)" }

    /// The bars of all series added up per period, as one series.
    static func combined(_ bars: [EnergyBar], as series: String) -> [EnergyBar] {
        Dictionary(grouping: bars, by: \.date).sorted { $0.key < $1.key }
            .map { EnergyBar(series: series, date: $0.key, value: $0.value.reduce(0) { $0 + $1.value }) }
    }
}

extension EnergyData {
    /// Bar width of the statistics period.
    var chartUnit: Calendar.Component {
        switch period {
        case "month": .month
        case "day": .day
        default: .hour
        }
    }
}

/// Stacked bars with a fixed colour per series, positive above and negative below zero.
struct EnergyBarChart: View {
    let bars: [EnergyBar]
    let colors: [(String, Color)]
    let unit: String
    let data: EnergyData
    var line: [EnergyBar] = []
    var lineColor: Color = .secondary

    var body: some View {
        let start = data.start, end = data.end ?? Date()
        Chart {
            ForEach(bars) { bar in
                BarMark(x: .value("Zeit", bar.date, unit: data.chartUnit), y: .value(unit, bar.value))
                    .foregroundStyle(by: .value("Reihe", bar.series))
            }
            ForEach(line) { point in
                LineMark(x: .value("Zeit", point.date), y: .value(unit, point.value), series: .value("Prognose", point.series))
                    .foregroundStyle(lineColor)
                    .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 3]))
                    .interpolationMethod(.monotone)
            }
            RuleMark(y: .value("Null", 0)).foregroundStyle(.secondary.opacity(0.4)).lineStyle(StrokeStyle(lineWidth: 0.5))
        }
        .chartForegroundStyleScale(domain: colors.map(\.0), range: colors.map(\.1))
        .chartXScale(domain: start...end)
        .chartYAxisLabel(unit)
        .chartLegend(position: .bottom, alignment: .leading)
        .frame(minHeight: 180, maxHeight: .infinity)
    }
}

// MARK: - Usage

/// `type: energy-usage-graph` – consumption by source per period, export and battery
/// charging below zero.
struct EnergyUsageGraphCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        EnergyCardShell(card: card) { collection, data in
            let sums = data.sums
            let consumption = EnergyConsumption(sums)
            let exported = sums.total(.toGrid) ?? 0
            let series = labeled(EnergyUsageSeries.build(prefs: data.prefs, stats: data.stats, combine: collection.combines(card)), prefs: data.prefs)
            EnergyTotalsHeader(items: [
                (String(localized: "Verbrauch"), consumption.total.usedTotal, Color.primary),
                (String(localized: "Netz"), sums.total(.fromGrid) ?? 0, EnergyColors.gridImport(context)),
            ] + (exported > 0 ? [(String(localized: "Einspeisung"), exported, EnergyColors.gridExport(context))] : []))
            EnergyBarChart(bars: series.flatMap { item in
                item.series.values.sorted { $0.key < $1.key }.map { EnergyBar(series: item.label, date: $0.key, value: $0.value) }
            }, colors: series.map { ($0.label, color($0.series)) }, unit: "kWh", data: data)
        }
    }

    private typealias Labeled = (series: EnergyUsageSeries, label: String)

    /// The chart tells series apart by their label, so every one is used once.
    private func labeled(_ series: [EnergyUsageSeries], prefs: EnergyPreferences) -> [Labeled] {
        var used: Set<String> = []
        return series.map { item in
            let name = label(item, prefs: prefs)
            var label = name, number = 2
            while !used.insert(label).inserted {
                label = "\(name) (\(number))"
                number += 1
            }
            return (item, label)
        }
    }

    private func label(_ series: EnergyUsageSeries, prefs: EnergyPreferences) -> String {
        /// The only source of its type needs no name of its own.
        func source(_ type: EnergyPreferences.SourceType, _ direction: EnergySourceName.Direction, _ plain: String) -> String {
            let sources = prefs.sources(type).filter { direction != .exported || $0.statEnergyTo != nil }
            guard let source = series.source, sources.count > 1 else { return plain }
            return EnergySourceName.label(source, direction, index: series.index ?? 0, context: context)
        }
        return switch series.kind {
        case .fromGrid: source(.grid, .imported, String(localized: "Netz"))
        case .toGrid: source(.grid, .exported, String(localized: "Einspeisung"))
        case .fromBattery: source(.battery, .discharged, String(localized: "Batterie"))
        case .toBattery: source(.battery, .charged, String(localized: "In Batterie"))
        case .usedSolar: String(localized: "Solar")
        case .usedGrid: String(localized: "Netz (gesamt)")
        case .usedBattery: String(localized: "Batterie (gesamt)")
        case .usedHome: prefs.sources(.home).first?.name ?? context.client.config?.locationName ?? String(localized: "Zuhause")
        }
    }

    private func color(_ series: EnergyUsageSeries) -> Color {
        let base = switch series.kind {
        case .fromGrid, .usedGrid: EnergyColors.gridImport(context)
        case .toGrid: EnergyColors.gridExport(context)
        case .fromBattery, .usedBattery: EnergyColors.batteryOut(context)
        case .toBattery: EnergyColors.batteryIn(context)
        case .usedSolar: EnergyColors.solar(context)
        case .usedHome: Color.accentColor
        }
        // For all sources together: between the shades of the single ones.
        if series.kind == .usedGrid || series.kind == .usedBattery { return base.opacity(0.85) }
        return EnergyColors.shade(base, series.index ?? 0)
    }
}

/// Totals above a chart.
struct EnergyTotalsHeader: View {
    let items: [(String, Double, Color)]
    var unit = "kWh"

    var body: some View {
        HStack(spacing: 16) {
            ForEach(items, id: \.0) { item in
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.0).font(.caption).foregroundStyle(.secondary)
                    Text(unit == "kWh" ? EnergyFormat.energy(item.1) : "\(item.1.formatted(.number.precision(.fractionLength(0...2)))) \(unit)")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(item.2)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Solar

/// `type: energy-solar-graph` – production per source with the forecast as dashed line.
struct EnergySolarGraphCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    @State private var forecasts: [String: [Date: Double]] = [:]

    var body: some View {
        EnergyCardShell(card: card) { collection, data in
            let sources = data.prefs.sources(.solar)
            let combine = collection.combines(card) && sources.count > 1
            let separate = sources.enumerated().flatMap { index, source in
                (data.stats[source.statEnergyFrom ?? ""] ?? []).compactMap { row in
                    row.change.map { EnergyBar(series: Self.name(source, index: index, context: context), date: row.start, value: $0) }
                }
            }
            let bars = combine ? EnergyBar.combined(separate, as: String(localized: "Solar")) : separate
            let forecastLine = card["show_forecast"]?.boolValue == false ? [] : Self.forecast(sources, forecasts: forecasts, data: data)
            let total = bars.reduce(0) { $0 + $1.value }
            EnergyTotalsHeader(items: [(String(localized: "Produktion"), total, EnergyColors.solar(context))]
                               + (forecastLine.isEmpty ? [] : [(String(localized: "Prognose"), forecastLine.reduce(0) { $0 + $1.value }, Color.secondary)]))
            let names = combine ? [String(localized: "Solar")] : sources.enumerated().map { Self.name($0.element, index: $0.offset, context: context) }
            EnergyBarChart(bars: bars, colors: names.enumerated().map { ($0.element, EnergyColors.solar(context).opacity(1 - Double($0.offset) * 0.2)) },
                           unit: "kWh", data: data, line: forecastLine, lineColor: EnergyColors.solar(context).opacity(0.7))
        }
        .task(id: context.client.connectionEpoch) {
            forecasts = (try? await context.client.solarForecasts()) ?? [:]
        }
    }

    @MainActor
    static func name(_ source: EnergyPreferences.Source, index: Int, context: DashboardContext) -> String {
        source.name ?? source.statEnergyFrom.flatMap { context.entities.state($0)?.friendlyName } ?? "Solar \(index + 1)"
    }

    /// Forecast Wh per period of the chart, in kWh, within the selected range.
    static func forecast(_ sources: [EnergyPreferences.Source], forecasts: [String: [Date: Double]], data: EnergyData) -> [EnergyBar] {
        let entries = Set(sources.flatMap(\.solarForecastEntries))
        var buckets: [Date: Double] = [:]
        let calendar = Calendar.current
        let end = data.end ?? Date.distantFuture
        for (entry, hours) in forecasts where entries.contains(entry) {
            for (date, wh) in hours where date >= data.start && date <= end {
                let bucket = calendar.dateInterval(of: data.chartUnit, for: date)?.start ?? date
                buckets[bucket, default: 0] += wh / 1000
            }
        }
        return buckets.keys.sorted().map { EnergyBar(series: String(localized: "Prognose"), date: $0, value: buckets[$0] ?? 0) }
    }
}

// MARK: - Gas / water

/// `type: energy-gas-graph` / `energy-water-graph` – usage per source and period.
struct EnergyMeterGraphCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    let type: EnergyPreferences.SourceType

    var body: some View {
        EnergyCardShell(card: card) { collection, data in
            let sources = data.prefs.sources(type)
            let combine = collection.combines(card) && sources.count > 1
            let typeName = type == .gas ? String(localized: "Gas") : String(localized: "Wasser")
            let unit = type == .gas ? data.gasUnit : data.waterUnit
            let base = type == .gas ? EnergyColors.gas(context) : EnergyColors.water(context)
            let sourceNames = sources.enumerated().map { index, source in
                source.name ?? source.statEnergyFrom.flatMap { context.entities.state($0)?.friendlyName } ?? "\(typeName) \(index + 1)"
            }
            let separate = sources.enumerated().flatMap { index, source in
                (data.stats[source.statEnergyFrom ?? ""] ?? []).compactMap { row in
                    row.change.map { EnergyBar(series: sourceNames[index], date: row.start, value: $0) }
                }
            }
            let names = combine ? [typeName] : sourceNames
            let bars = combine ? EnergyBar.combined(separate, as: typeName) : separate
            if sources.isEmpty {
                EnergyMessage(text: type == .gas ? String(localized: "Kein Gaszähler eingerichtet.") : String(localized: "Kein Wasserzähler eingerichtet."), symbol: type == .gas ? "flame" : "drop")
            } else {
                EnergyTotalsHeader(items: [(String(localized: "Verbrauch"), bars.reduce(0) { $0 + $1.value }, base)], unit: unit)
                EnergyBarChart(bars: bars, colors: names.enumerated().map { ($0.element, base.opacity(1 - Double($0.offset) * 0.2)) }, unit: unit, data: data)
            }
        }
    }
}

// MARK: - Devices

extension EnergyPreferences.Device {
    @MainActor
    func label(_ context: DashboardContext) -> String {
        name ?? context.entities.state(statConsumption)?.friendlyName ?? statConsumption
    }
}

/// `type: energy-devices-graph` – total consumption per device, largest first.
struct EnergyDevicesGraphCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        EnergyCardShell(card: card) { _, data in
            let devices = data.prefs.devices
                .map { (device: $0, value: data.total($0.statConsumption) ?? 0, compare: data.total($0.statConsumption, compare: true)) }
                .sorted { $0.value > $1.value }
            let limit = card["max_devices"]?.intValue ?? devices.count
            if devices.isEmpty {
                EnergyMessage(text: String(localized: "Keine Geräte im Energie-Dashboard."), symbol: "powerplug")
            } else {
                let shown = Array(devices.prefix(limit).enumerated())
                let maximum = max(0.000_001, shown.map { max($0.element.value, $0.element.compare ?? 0) }.max() ?? 1)
                VStack(spacing: 10) {
                    ForEach(shown, id: \.offset) { index, item in
                        DeviceBarRow(label: item.device.label(context), value: item.value, compare: item.compare,
                                     fraction: item.value / maximum, compareFraction: (item.compare ?? 0) / maximum,
                                     color: GraphPalette.color(index, custom: nil, context: context))
                        .contentShape(Rectangle())
                        .onTapGesture { context.perform(CardAction(kind: .moreInfo(entity: nil)), entity: item.device.statConsumption) }
                    }
                }
            }
        }
    }
}

/// One device: name and energy on a line, a proportional bar below (compare bar underneath).
private struct DeviceBarRow: View {
    let label: String
    let value: Double
    let compare: Double?
    let fraction: Double
    let compareFraction: Double
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).font(.subheadline).lineLimit(1)
                Spacer(minLength: 8)
                Text(EnergyFormat.energy(value)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            GeometryReader { proxy in
                VStack(alignment: .leading, spacing: 2) {
                    Capsule().fill(color).frame(width: max(4, proxy.size.width * fraction))
                    if compare != nil {
                        Capsule().fill(.secondary.opacity(0.35)).frame(width: max(4, proxy.size.width * compareFraction))
                    }
                }
            }
            .frame(height: compare == nil ? 8 : 18)
        }
        .accessibilityElement(children: .combine)
    }
}

/// `type: energy-devices-detail-graph` – stacked consumption of each device per period,
/// plus untracked consumption.
struct EnergyDevicesDetailGraphCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        EnergyCardShell(card: card) { _, data in
            let topLevel = data.prefs.devices.filter { $0.includedInStat == nil }
            let sorted = topLevel.sorted { (data.total($0.statConsumption) ?? 0) > (data.total($1.statConsumption) ?? 0) }
            let shown = Array(sorted.prefix(card["max_devices"]?.intValue ?? sorted.count))
            let consumption = EnergyConsumption(data.sums)
            let deviceBars = shown.flatMap { device in
                (data.stats[device.statConsumption] ?? []).compactMap { row in
                    row.change.map { EnergyBar(series: device.label(context), date: row.start, value: max(0, $0)) }
                }
            }
            let showUntracked = !(card["hide_untracked"]?.boolValue ?? false)
            let tracked = Dictionary(grouping: topLevel.flatMap { data.stats[$0.statConsumption] ?? [] }, by: \.start)
                .mapValues { $0.compactMap(\.change).reduce(0, +) }
            let untracked = showUntracked ? consumption.perPeriod.compactMap { t, flows -> EnergyBar? in
                let rest = flows.usedTotal - (tracked[t] ?? 0)
                return rest > 0 ? EnergyBar(series: String(localized: "Nicht erfasst"), date: t, value: rest) : nil
            } : []
            let names = shown.map { $0.label(context) } + (untracked.isEmpty ? [] : [String(localized: "Nicht erfasst")])
            if shown.isEmpty {
                EnergyMessage(text: String(localized: "Keine Geräte im Energie-Dashboard."), symbol: "powerplug")
            } else {
                EnergyBarChart(bars: deviceBars + untracked, colors: names.enumerated().map { index, name in
                    (name, index == shown.count ? Color.secondary.opacity(0.35) : GraphPalette.color(index, custom: nil, context: context))
                }, unit: "kWh", data: data)
            }
        }
    }
}

// MARK: - Power sources

/// `type: power-sources-graph` – power of solar, grid and battery over the period (mean of
/// the power statistics; + import / discharge, − export / charge).
struct PowerSourcesGraphCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig

    var body: some View {
        EnergyCardShell(card: card) { _, data in
            let series: [(String, [EnergyPreferences.Source], Color)] = [
                (String(localized: "Solar"), data.prefs.sources(.solar), EnergyColors.solar(context)),
                (String(localized: "Netz"), data.prefs.sources(.grid), EnergyColors.gridImport(context)),
                (String(localized: "Batterie"), data.prefs.sources(.battery), EnergyColors.batteryOut(context)),
            ].filter { !$0.1.compactMap(\.statRate).isEmpty }
            let points = series.flatMap { name, sources, _ -> [EnergyBar] in
                let rows = sources.compactMap(\.statRate).flatMap { data.stats[$0] ?? [] }
                return Dictionary(grouping: rows, by: \.start).map { start, rows in
                    EnergyBar(series: name, date: start, value: rows.compactMap(\.mean).reduce(0, +))
                }.sorted { $0.date < $1.date }
            }
            if series.isEmpty {
                EnergyMessage(text: String(localized: "Keine Leistungssensoren im Energie-Dashboard."), symbol: "bolt")
            } else {
                Chart {
                    ForEach(points) { point in
                        AreaMark(x: .value("Zeit", point.date), y: .value("kW", point.value), series: .value("Quelle", point.series), stacking: .unstacked)
                            .foregroundStyle(by: .value("Quelle", point.series))
                            .opacity(0.25)
                            .interpolationMethod(.monotone)
                        LineMark(x: .value("Zeit", point.date), y: .value("kW", point.value), series: .value("Quelle", point.series))
                            .foregroundStyle(by: .value("Quelle", point.series))
                            .lineStyle(StrokeStyle(lineWidth: 1.5))
                            .interpolationMethod(.monotone)
                    }
                    RuleMark(y: .value("Null", 0)).foregroundStyle(.secondary.opacity(0.4)).lineStyle(StrokeStyle(lineWidth: 0.5))
                }
                .chartForegroundStyleScale(domain: series.map(\.0), range: series.map(\.2))
                .chartXScale(domain: data.start...(data.end ?? Date()))
                .chartYAxisLabel("kW")
                .chartLegend(position: .bottom, alignment: .leading)
                .frame(minHeight: 180, maxHeight: .infinity)
            }
        }
    }
}
