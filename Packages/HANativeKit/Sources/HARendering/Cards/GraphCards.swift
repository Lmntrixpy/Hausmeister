import Charts
import HACore
import HADashboard
import SwiftUI

/// One configured graph entity (`entities` entry as string or `{entity, name, color}`).
struct GraphEntity: Identifiable {
    let entityID: String
    let name: JSONValue?
    let color: String?
    var id: String { entityID }

    static func list(_ json: JSONValue?) -> [GraphEntity] {
        (json?.arrayValue ?? []).compactMap { entry in
            if let id = entry.stringValue { return GraphEntity(entityID: id, name: nil, color: nil) }
            guard let id = entry["entity"]?.stringValue else { return nil }
            return GraphEntity(entityID: id, name: entry["name"], color: entry["color"]?.stringValue)
        }
    }
}

/// Distinct series colours, starting with the accent like the frontend's palette.
@MainActor
enum GraphPalette {
    static let colors: [Color] = [.accentColor, .orange, .green, .pink, .purple, .teal, .yellow, .indigo, .brown, .mint]
    static func color(_ index: Int, custom: String?, context: DashboardContext) -> Color {
        if let custom, let color = context.namedColor(custom) ?? CSSColor(custom).map(Color.init(css:)) { return color }
        return colors[index % colors.count]
    }
}

// MARK: - History graph

/// `type: history-graph` – numeric entities as line charts (one per unit), others as a
/// state timeline, like the frontend.
struct HistoryGraphCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    @State private var history: [String: [HAHistoryPoint]] = [:]
    @State private var loaded = false

    var body: some View {
        let entities = GraphEntity.list(card["entities"])
        let hours = card["hours_to_show"]?.doubleValue ?? 24
        let numeric = entities.filter { isNumeric($0.entityID) }
        let timeline = entities.filter { !isNumeric($0.entityID) }
        let units = Dictionary(grouping: numeric) { context.entities.state($0.entityID)?.attributes["unit_of_measurement"]?.stringValue ?? "" }
        let end = Date()
        let start = end.addingTimeInterval(-hours * 3600)

        VStack(alignment: .leading, spacing: 10) {
            if let title = card["title"]?.stringValue { Text(title).font(.headline) }
            if !loaded {
                ProgressView().frame(maxWidth: .infinity, minHeight: 120)
            } else if history.isEmpty {
                Text("Keine Verlaufsdaten").font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80)
            }
            ForEach(units.keys.sorted(), id: \.self) { unit in
                lineChart(units[unit] ?? [], unit: unit, entities: entities, start: start, end: end)
            }
            if !timeline.isEmpty && loaded {
                StateTimeline(entities: timeline, history: history, start: start, end: end, showNames: card["show_names"]?.boolValue ?? true)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .cardSurface(padding: 14)
        .contentShape(Rectangle())
        .onTapGesture { context.showGraphDetail(title: card["title"]?.stringValue, entities: entities, statistics: false, hours: hours) }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Öffnet den detaillierten Verlauf")
        .task(id: "\(entities.map(\.entityID))|\(hours)|\(context.client.connectionEpoch)") {
            while !Task.isCancelled {
                let end = Date()
                if let result = try? await context.client.history(entityIDs: entities.map(\.entityID), start: end.addingTimeInterval(-hours * 3600), end: end) {
                    history = result
                }
                loaded = true
                try? await Task.sleep(for: .seconds(300))
            }
        }
    }

    private func isNumeric(_ entityID: String) -> Bool {
        guard let state = context.entities.state(entityID) else { return false }
        return state.attributes["unit_of_measurement"] != nil || state.attributes["state_class"] != nil
    }

    private func lineChart(_ series: [GraphEntity], unit: String, entities: [GraphEntity], start: Date, end: Date) -> some View {
        let minY = card["min_y_axis"]?.doubleValue
        let maxY = card["max_y_axis"]?.doubleValue
        return Chart {
            ForEach(series) { entity in
                let name = context.name(entity.name, entityID: entity.entityID)
                let points = (history[entity.entityID] ?? []).compactMap { point in Double(point.state).map { (point.lastChanged, $0) } }
                // Extend the last value to now, like the frontend.
                let extended = points + (points.last.map { [(end, $0.1)] } ?? [])
                ForEach(Array(extended.enumerated()), id: \.offset) { _, point in
                    LineMark(x: .value("Zeit", point.0), y: .value(unit, point.1), series: .value("Entität", name))
                        .foregroundStyle(by: .value("Entität", name))
                        .interpolationMethod(.stepEnd)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
            }
        }
        .chartForegroundStyleScale(domain: series.map { context.name($0.name, entityID: $0.entityID) },
                                   range: series.map { entity in
                                       GraphPalette.color(entities.firstIndex { $0.entityID == entity.entityID } ?? 0, custom: entity.color, context: context)
                                   })
        .chartXScale(domain: start...end)
        .modifier(OptionalYDomain(min: minY, max: maxY, fit: card["fit_y_data"]?.boolValue ?? false))
        .chartYAxisLabel(unit)
        .chartLegend(series.count > 1 ? .visible : .hidden)
        .frame(minHeight: 120, maxHeight: .infinity)
    }
}

private struct OptionalYDomain: ViewModifier {
    let min: Double?
    let max: Double?
    let fit: Bool

    func body(content: Content) -> some View {
        if let min, let max, min < max, !fit {
            content.chartYScale(domain: min...max)
        } else {
            content.chartYScale(domain: .automatic(includesZero: false))
        }
    }
}

/// Coloured state bands per entity (`state-history-chart-timeline`).
struct StateTimeline: View {
    @Environment(DashboardContext.self) private var context
    let entities: [GraphEntity]
    let history: [String: [HAHistoryPoint]]
    let start: Date
    let end: Date
    let showNames: Bool

    var body: some View {
        Chart {
            ForEach(entities) { entity in
                let name = context.name(entity.name, entityID: entity.entityID)
                let points = history[entity.entityID] ?? []
                ForEach(Array(points.enumerated()), id: \.offset) { index, point in
                    let from = max(point.lastChanged, start)
                    let to = index + 1 < points.count ? points[index + 1].lastChanged : end
                    // Current attributes (device class, unit) so states are translated like now.
                    let state = HAEntityState(entityID: entity.entityID, state: point.state,
                                              attributes: context.entities.state(entity.entityID)?.attributes ?? [:])
                    BarMark(xStart: .value("Von", from), xEnd: .value("Bis", to), y: .value("Entität", name))
                        .foregroundStyle(HAColor.isActive(state) ? context.stateColor(state, entityID: entity.entityID) : Color.secondary.opacity(0.35))
                        .cornerRadius(3)
                        .annotation(position: .overlay, alignment: .leading) {
                            if to.timeIntervalSince(from) > (end.timeIntervalSince(start) / 8) {
                                Text(context.client.displayState(state)).font(.caption2).foregroundStyle(.white).lineLimit(1)
                            }
                        }
                }
            }
        }
        .chartXScale(domain: start...end)
        .chartYAxis(showNames ? .automatic : .hidden)
        .frame(height: CGFloat(max(1, entities.count)) * 34 + 24)
    }
}

// MARK: - Statistics graph

/// `type: statistics-graph` – long-term statistics: mean with min/max band for
/// measurements, state/sum for totals, `change` as bars.
struct StatisticsGraphCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    @State private var data: [String: [HAStatisticPoint]] = [:]
    @State private var loaded = false

    var body: some View {
        let entities = GraphEntity.list(card["entities"])
        let days = card["days_to_show"]?.doubleValue ?? 30
        let chartType = card["chart_type"]?.stringValue ?? "line"
        let statTypes = Self.statTypes(card["stat_types"])
        let unit = card["unit"]?.stringValue ?? entities.first.flatMap { context.entities.state($0.entityID)?.attributes["unit_of_measurement"]?.stringValue } ?? ""

        VStack(alignment: .leading, spacing: 10) {
            if let title = card["title"]?.stringValue { Text(title).font(.headline) }
            if !loaded {
                ProgressView().frame(maxWidth: .infinity, minHeight: 120)
            } else if data.values.allSatisfy(\.isEmpty) {
                Text("Keine Statistikdaten").font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80)
            } else {
                Chart {
                    ForEach(Array(entities.enumerated()), id: \.element.id) { index, entity in
                        let name = context.name(entity.name, entityID: entity.entityID)
                        let rows = data[entity.entityID] ?? []
                        let primary = Self.primaryType(rows, chartType: chartType, allowed: statTypes)
                        if chartType.hasPrefix("bar") {
                            ForEach(rows, id: \.start) { row in
                                if let value = row.value(primary) {
                                    BarMark(x: .value("Zeit", row.start, unit: .hour), y: .value(unit, value))
                                        .foregroundStyle(by: .value("Entität", name))
                                        .position(by: .value("Entität", chartType == "bar" ? name : ""))
                                }
                            }
                        } else {
                            if primary == "mean", statTypes.contains("min"), statTypes.contains("max") {
                                ForEach(rows, id: \.start) { row in
                                    if let low = row.min, let high = row.max {
                                        AreaMark(x: .value("Zeit", row.start), yStart: .value("Min", low), yEnd: .value("Max", high), series: .value("Band", name + "-band"))
                                            .foregroundStyle(GraphPalette.color(index, custom: entity.color, context: context).opacity(0.18))
                                    }
                                }
                            }
                            ForEach(rows, id: \.start) { row in
                                if let value = row.value(primary) {
                                    LineMark(x: .value("Zeit", row.start), y: .value(unit, value), series: .value("Entität", name))
                                        .foregroundStyle(by: .value("Entität", name))
                                        .lineStyle(StrokeStyle(lineWidth: 2))
                                }
                            }
                        }
                    }
                }
                .chartForegroundStyleScale(domain: entities.map { context.name($0.name, entityID: $0.entityID) },
                                           range: entities.enumerated().map { GraphPalette.color($0.offset, custom: $0.element.color, context: context) })
                .chartYScale(domain: .automatic(includesZero: chartType.hasPrefix("bar")))
                .chartYAxisLabel(unit)
                .chartLegend((card["hide_legend"]?.boolValue ?? false) || entities.count < 2 ? .hidden : .visible)
                .frame(minHeight: 140, maxHeight: .infinity)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .cardSurface(padding: 14)
        .contentShape(Rectangle())
        .onTapGesture { context.showGraphDetail(title: card["title"]?.stringValue, entities: entities, statistics: true, hours: days * 24) }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Öffnet die detaillierte Statistik")
        .task(id: "\(entities.map(\.entityID))|\(days)|\(context.client.connectionEpoch)") {
            let period = Self.period(card["period"]?.stringValue, days: days)
            while !Task.isCancelled {
                if let result = try? await context.client.statistics(
                    ids: entities.map(\.entityID), start: Date().addingTimeInterval(-days * 86400),
                    period: period, types: statTypes) {
                    data = result
                }
                loaded = true
                try? await Task.sleep(for: .seconds(period == "5minute" ? 300 : 3600))
            }
        }
    }

    nonisolated static func statTypes(_ json: JSONValue?) -> [String] {
        if let single = json?.stringValue { return [single] }
        return json?.arrayValue?.compactMap(\.stringValue) ?? ["change", "state", "sum", "min", "max", "mean"]
    }

    /// No period (or `auto`): hourly for up to a week, daily up to ~3 months, else monthly.
    nonisolated static func period(_ configured: String?, days: Double) -> String {
        if let configured, configured != "auto" { return configured }
        if days <= 7 { return "hour" }
        if days <= 93 { return "day" }
        return "month"
    }

    /// Which value to draw: bars show `change`, lines `mean` (measurements) or
    /// `state` / `sum` (totals).
    nonisolated static func primaryType(_ rows: [HAStatisticPoint], chartType: String, allowed: [String]) -> String {
        let order = chartType.hasPrefix("bar") ? ["change", "state", "sum", "mean"] : ["mean", "state", "sum", "change", "max", "min"]
        return order.first { type in allowed.contains(type) && rows.contains { $0.value(type) != nil } } ?? "mean"
    }
}

// MARK: - Statistic

/// `type: statistic` – one aggregated value (`change`, `mean`, `min`, `max`) for a period.
struct StatisticCardView: View {
    @Environment(DashboardContext.self) private var context
    let card: CardConfig
    @State private var value: Double?
    @State private var loaded = false

    var body: some View {
        let entityID = card.entity ?? ""
        let state = context.entities.state(entityID)
        let statType = card["stat_type"]?.stringValue ?? "change"
        let unit = card["unit"]?.stringValue ?? state?.attributes["unit_of_measurement"]?.stringValue ?? ""
        let precision = context.client.registry.entities[entityID]?.displayPrecision ?? 2
        let tap = CardAction.parse(card["tap_action"], fallback: CardAction(kind: .moreInfo(entity: nil)))

        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top) {
                Text(context.name(card["name"], entityID: entityID))
                    .font(.subheadline.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Image(systemName: EntityIcon.symbol(icon: card["icon"]?.stringValue, state: state, entityID: entityID))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value.map { $0.formatted(.number.precision(.fractionLength(0...precision))) } ?? (loaded ? "—" : " "))
                    .font(.system(.title, design: .rounded).weight(.semibold).monospacedDigit())
                    .contentTransition(.numericText())
                    .redacted(reason: loaded ? [] : .placeholder)
                Text(unit).font(.subheadline).foregroundStyle(.secondary)
            }
            Text(Self.periodText(card["period"], statType: statType))
                .font(.caption).foregroundStyle(.tertiary)
        }
        .cardSurface(padding: 12)
        .contentShape(Rectangle())
        .onTapGesture { context.perform(tap, entity: entityID) }
        .task(id: "\(entityID)|\(statType)|\(context.client.connectionEpoch)") {
            let period = card["period"]?.objectValue.map(JSONValue.object) ?? ["calendar": ["period": "month"]]
            while !Task.isCancelled {
                let result = try? await context.client.statistic(id: entityID, period: period, types: [statType])
                value = result?[statType]?.doubleValue
                loaded = true
                try? await Task.sleep(for: .seconds(300))
            }
        }
    }

    nonisolated static func periodText(_ period: JSONValue?, statType: String) -> String {
        let kind = ["change": String(localized: "Änderung"), "mean": String(localized: "Mittelwert"), "min": String(localized: "Minimum"), "max": String(localized: "Maximum")][statType] ?? statType
        if let calendar = period?["calendar"]?["period"]?.stringValue {
            let offset = period?["calendar"]?["offset"]?.intValue ?? 0
            let names = ["day": (String(localized: "heute"), String(localized: "gestern")), "week": (String(localized: "diese Woche"), String(localized: "letzte Woche")), "month": (String(localized: "diesen Monat"), String(localized: "letzten Monat")), "year": (String(localized: "dieses Jahr"), String(localized: "letztes Jahr"))]
            let (current, previous) = names[calendar] ?? (calendar, calendar)
            return "\(kind) \(offset == 0 ? current : offset == -1 ? previous : "\(calendar) \(offset)")"
        }
        if period?["fixed_period"] != nil { return "\(kind) im Zeitraum" }
        if period?["rolling_window"] != nil { return String(localized: "\(kind) im gleitenden Zeitraum") }
        return String(localized: "\(kind) diesen Monat")
    }
}
