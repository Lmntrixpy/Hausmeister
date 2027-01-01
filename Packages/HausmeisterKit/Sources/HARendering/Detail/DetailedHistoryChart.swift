import Charts
import HACore
import HADashboard
import SwiftUI

/// Time ranges of the detailed history (more-info and graph detail).
enum HistoryRange: String, CaseIterable, Identifiable, Sendable {
    case hour, day, week, month

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hour: String(localized: "1 Std.")
        case .day: String(localized: "24 Std.")
        case .week: String(localized: "7 Tage")
        case .month: String(localized: "30 Tage")
        }
    }

    var duration: TimeInterval {
        switch self {
        case .hour: 3600
        case .day: 86400
        case .week: 7 * 86400
        case .month: 30 * 86400
        }
    }

    /// Statistics period used for entities with long-term statistics. One hour uses the
    /// state history instead: it is finer than 5-minute statistics.
    var statisticPeriod: String? {
        switch self {
        case .hour: nil
        case .day: "5minute"
        case .week: "hour"
        case .month: "day"
        }
    }

    var periodLength: TimeInterval {
        switch statisticPeriod {
        case "5minute": 300
        case "hour": 3600
        default: 86400
        }
    }

    /// The range that best fits a card's `hours_to_show` / `days_to_show`.
    nonisolated static func closest(hours: Double) -> HistoryRange {
        allCases.min { abs($0.duration / 3600 - hours) < abs($1.duration / 3600 - hours) } ?? .day
    }
}

/// History of one or more entities in the detail views, like `ha-more-info-history`:
/// entities with a `state_class` use long-term statistics (mean with min/max band), others
/// the state history. Numeric series are grouped by unit; other entities are shown as a
/// state timeline. Touching the chart shows the values at that time.
struct DetailedHistoryChart: View {
    @Environment(DashboardContext.self) private var context
    let entities: [GraphEntity]
    let window: HistoryWindow
    /// `statistics-graph`: always statistics, also for statistic ids without an entity.
    var forceStatistics = false
    var chartHeight: CGFloat = 220
    var showsTimeline = true

    @State private var history: [String: [HAHistoryPoint]] = [:]
    @State private var statistics: [String: [HAStatisticPoint]] = [:]
    @State private var loaded = false
    @State private var selection: Date?

    private var start: Date { window.start }
    private var end: Date { window.end }

    var body: some View {
        let numeric = entities.filter { isNumeric($0.entityID) }
        let timeline = entities.filter { !isNumeric($0.entityID) }
        let units = Dictionary(grouping: numeric) { unit(of: $0.entityID) }
        VStack(alignment: .leading, spacing: 14) {
            if !loaded {
                ProgressView().frame(maxWidth: .infinity, minHeight: chartHeight)
            } else if history.values.allSatisfy(\.isEmpty) && statistics.values.allSatisfy(\.isEmpty) {
                Label("Keine Verlaufsdaten in diesem Zeitraum", systemImage: "chart.xyaxis.line")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                ForEach(units.keys.sorted(), id: \.self) { unit in
                    chart(units[unit] ?? [], unit: unit)
                }
                if showsTimeline && !timeline.isEmpty {
                    StateTimeline(entities: timeline, history: history, start: start, end: end, showNames: entities.count > 1)
                }
            }
        }
        .task(id: "\(entities.map(\.entityID))|\(Int(start.timeIntervalSince1970 / 60))|\(Int(end.timeIntervalSince1970 / 60))|\(context.client.connectionEpoch)") {
            await load()
        }
    }

    // MARK: Data

    private func usesStatistics(_ id: String) -> Bool {
        guard window.statisticPeriod != nil else { return false }
        if forceStatistics || !id.contains(".") { return true }
        return context.entities.state(id)?.attributes["state_class"] != nil
    }

    private func isNumeric(_ id: String) -> Bool {
        if forceStatistics || !id.contains(".") { return true }
        guard let state = context.entities.state(id) else { return false }
        return state.attributes["unit_of_measurement"] != nil || state.attributes["state_class"] != nil
    }

    private func unit(of id: String) -> String {
        context.entities.state(id)?.attributes["unit_of_measurement"]?.stringValue ?? ""
    }

    private func load() async {
        let statIDs = entities.map(\.entityID).filter(usesStatistics)
        let historyIDs = forceStatistics ? [] : entities.map(\.entityID).filter { !statIDs.contains($0) }
        let client = context.client
        let (start, end, period) = (start, end, window.statisticPeriod ?? "hour")
        async let stats: [String: [HAStatisticPoint]] = statIDs.isEmpty ? [:]
            : ((try? await client.statistics(ids: statIDs, start: start, end: end, period: period, types: ["mean", "min", "max", "state"])) ?? [:])
        async let states: [String: [HAHistoryPoint]] = historyIDs.isEmpty ? [:]
            : ((try? await client.history(entityIDs: historyIDs, start: start, end: end)) ?? [:])
        let (s, h) = await (stats, states)
        guard !Task.isCancelled else { return }
        statistics = s
        history = h
        loaded = true
    }

    // MARK: Chart

    private func color(_ entity: GraphEntity) -> Color {
        GraphPalette.color(entities.firstIndex { $0.entityID == entity.entityID } ?? 0, custom: entity.color, context: context)
    }

    private func name(_ entity: GraphEntity) -> String {
        context.name(entity.name, entityID: entity.entityID)
    }

    private func chart(_ series: [GraphEntity], unit: String) -> some View {
        Chart {
            ForEach(series) { entity in
                let label = name(entity)
                if let rows = statistics[entity.entityID], !rows.isEmpty {
                    ForEach(rows, id: \.start) { row in
                        if let low = row.min, let high = row.max {
                            AreaMark(x: .value("Zeit", row.start), yStart: .value("Min", low), yEnd: .value("Max", high),
                                     series: .value("Band", label + " (Band)"))
                                .foregroundStyle(color(entity).opacity(0.16))
                                .interpolationMethod(.monotone)
                        }
                    }
                    ForEach(rows, id: \.start) { row in
                        if let value = row.mean ?? row.state {
                            LineMark(x: .value("Zeit", row.start), y: .value(unit, value), series: .value("Entität", label))
                                .foregroundStyle(by: .value("Entität", label))
                                .interpolationMethod(.monotone)
                                .lineStyle(StrokeStyle(lineWidth: 2))
                        }
                    }
                } else {
                    let points = Self.numericPoints(history[entity.entityID] ?? [], end: end)
                    ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                        LineMark(x: .value("Zeit", point.date), y: .value(unit, point.value), series: .value("Entität", label))
                            .foregroundStyle(by: .value("Entität", label))
                            .interpolationMethod(.stepEnd)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                    }
                }
            }
            if let selection {
                RuleMark(x: .value("Auswahl", selection))
                    .foregroundStyle(Color.secondary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        selectionLabel(series, unit: unit, at: selection)
                    }
            }
        }
        .chartForegroundStyleScale(domain: series.map(name), range: series.map(color))
        .chartXScale(domain: start...end)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxisLabel(unit)
        .chartLegend(series.count > 1 ? .visible : .hidden)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: scale == .week ? 7 : 4)) { _ in
                AxisGridLine()
                AxisValueLabel(format: axisFormat)
            }
        }
        .chartXSelection(value: $selection)
        .frame(height: chartHeight)
        .sensoryFeedback(.selection, trigger: selection.map { Int($0.timeIntervalSince1970 / scale.periodLength) })
    }

    /// The preset whose axis labels fit the span best (also for a chosen span).
    private var scale: HistoryRange { window.preset ?? .closest(hours: window.duration / 3600) }

    private var axisFormat: Date.FormatStyle {
        if window.duration > 60 * 86400 { return .dateTime.month(.abbreviated).year(.twoDigits) }
        if window.preset == nil, window.duration > 8 * 86400 { return .dateTime.day().month(.abbreviated) }
        switch scale {
        case .hour, .day: return .dateTime.hour().minute()
        case .week: return .dateTime.weekday(.abbreviated)
        case .month: return .dateTime.day().month(.abbreviated)
        }
    }

    private func selectionLabel(_ series: [GraphEntity], unit: String, at date: Date) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(date.formatted(scale == .month ? .dateTime.day().month().hour() : .dateTime.weekday(.abbreviated).hour().minute()))
                .font(.caption2).foregroundStyle(.secondary)
            ForEach(series) { entity in
                if let text = valueText(entity, unit: unit, at: date) {
                    HStack(spacing: 4) {
                        Circle().fill(color(entity)).frame(width: 6, height: 6)
                        if series.count > 1 { Text(name(entity)).lineLimit(1) }
                        Text(text).fontWeight(.semibold).monospacedDigit()
                    }
                    .font(.caption)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func valueText(_ entity: GraphEntity, unit: String, at date: Date) -> String? {
        if let rows = statistics[entity.entityID], !rows.isEmpty {
            guard let row = Self.row(at: date, in: rows), let mean = row.mean ?? row.state else { return nil }
            var text = format(mean, entity: entity, unit: unit)
            if let low = row.min, let high = row.max, high > low {
                text += "  (\(format(low, entity: entity, unit: nil)) – \(format(high, entity: entity, unit: nil)))"
            }
            return text
        }
        guard let value = Self.value(at: date, in: history[entity.entityID] ?? []) else { return nil }
        return format(value, entity: entity, unit: unit)
    }

    private func format(_ value: Double, entity: GraphEntity, unit: String?) -> String {
        let precision = context.client.registry.entities[entity.entityID]?.displayPrecision
        let digits = precision ?? (abs(value) >= 100 ? 0 : abs(value) >= 10 ? 1 : 2)
        let number = value.formatted(.number.precision(.fractionLength(0...digits)))
        guard let unit, !unit.isEmpty else { return number }
        return unit == "%" ? "\(number) %" : "\(number) \(unit)"
    }

    // MARK: Lookup (tested)

    struct Point: Equatable {
        let date: Date
        let value: Double
    }

    /// Numeric history points, the last value extended to `end` like the frontend.
    nonisolated static func numericPoints(_ history: [HAHistoryPoint], end: Date) -> [Point] {
        let points = history.compactMap { point in Double(point.state).map { Point(date: point.lastChanged, value: $0) } }
        guard let last = points.last, last.date < end else { return points }
        return points + [Point(date: end, value: last.value)]
    }

    /// The state in effect at `date`.
    nonisolated static func value(at date: Date, in history: [HAHistoryPoint]) -> Double? {
        history.last { $0.lastChanged <= date }.flatMap { Double($0.state) }
    }

    /// The statistics row whose period contains `date`.
    nonisolated static func row(at date: Date, in rows: [HAStatisticPoint]) -> HAStatisticPoint? {
        rows.last { $0.start <= date }
    }
}

/// Range presets, a calendar button for a chosen day or span, and previous / next; shared
/// by the detail views.
struct HistoryRangeControls: View {
    @Binding var window: HistoryWindow
    @State private var choosing = false

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Picker("Zeitraum", selection: Binding(
                    get: { window.preset },
                    set: { if let preset = $0 { window = HistoryWindow(preset: preset) } }
                )) {
                    ForEach(HistoryRange.allCases) { Text($0.title).tag(Optional($0)) }
                }
                .pickerStyle(.segmented)
                Button {
                    choosing = true
                } label: {
                    Image(systemName: window.preset == nil ? "calendar.circle.fill" : "calendar")
                        .font(.title3)
                        .frame(width: 34, height: 30)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Datum wählen")
            }
            HStack {
                Button("Früher", systemImage: "chevron.left") { window = window.shifted(by: -1) }
                    .labelStyle(.iconOnly)
                Spacer()
                Button {
                    choosing = true
                } label: {
                    Text(HistoryRangeControls.label(window))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Später", systemImage: "chevron.right") { window = window.shifted(by: 1) }
                    .labelStyle(.iconOnly)
                    .disabled(window.isNow)
            }
            .buttonStyle(.borderless)
        }
        .sheet(isPresented: $choosing) {
            HistoryDatePickerSheet(window: window) { window = $0 }
        }
    }

    static func label(_ window: HistoryWindow) -> String {
        let calendar = Calendar.current
        let start = window.start, end = window.end
        let sameDay = calendar.isDate(start, inSameDayAs: end.addingTimeInterval(-1))
        let startText = start.formatted(.dateTime.day().month().hour().minute())
        if window.isNow { return startText + " – " + String(localized: "Jetzt") }
        if sameDay {
            if calendar.startOfDay(for: start) == start, end.timeIntervalSince(start) >= 86399 {
                return start.formatted(.dateTime.weekday(.abbreviated).day().month().year())
            }
            return startText + " – " + end.formatted(.dateTime.hour().minute())
        }
        return startText + " – " + end.formatted(.dateTime.day().month().hour().minute())
    }
}
