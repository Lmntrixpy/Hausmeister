import Charts
import HACore
import HADashboard
import SwiftUI

/// `trend-graph`: the entity's history as a sparkline (default 24 h).
struct TrendGraphFeature: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let config: JSONValue
    let tint: Color
    @State private var buckets: [Double?] = []

    var body: some View {
        let hours = config["hours_to_show"]?.doubleValue ?? 24
        let detail = config["detail"]?.boolValue == false ? 1 : 2
        SparkLine(values: buckets, color: tint)
            .frame(height: FeatureMetrics.height)
            .task(id: "\(entityID)|\(hours)|\(detail)|\(context.client.connectionEpoch)") {
                while !Task.isCancelled {
                    let end = Date(), start = end.addingTimeInterval(-hours * 3600)
                    if let history = try? await context.client.history(entityIDs: [entityID], start: start, end: end) {
                        buckets = SensorGraphModel.buckets(history[entityID] ?? [], start: start, end: end, hoursToShow: hours, detail: detail)
                    }
                    try? await Task.sleep(for: .seconds(300))
                }
            }
    }
}

/// `bar-gauge`: a horizontal bar from `min` to `max`, coloured by `segments` or `severity`.
struct BarGaugeFeature: View {
    @Environment(DashboardContext.self) private var context
    let state: HAEntityState
    let config: JSONValue
    let tint: Color

    var body: some View {
        let minValue = config["min"]?.doubleValue ?? 0, maxValue = config["max"]?.doubleValue ?? 100
        if let value = Double(state.state), minValue < maxValue {
            let fraction = Swift.min(1, Swift.max(0, (value - minValue) / (maxValue - minValue)))
            let color = Self.color(config: config, value: value, context: context) ?? tint
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    color.opacity(0.2)
                    color.frame(width: proxy.size.width * fraction)
                }
            }
            .frame(height: FeatureMetrics.height)
            .clipShape(RoundedRectangle(cornerRadius: FeatureMetrics.cornerRadius, style: .continuous))
            .animation(.snappy, value: fraction)
            .accessibilityElement()
            .accessibilityValue("\(Int(fraction * 100)) %")
        }
    }

    @MainActor
    static func color(config: JSONValue, value: Double, context: DashboardContext) -> Color? {
        if let segments = config["segments"]?.arrayValue {
            let match = segments.compactMap { s -> (Double, String)? in
                guard let from = s["from"]?.doubleValue, let color = s["color"]?.stringValue else { return nil }
                return (from, color)
            }.filter { value >= $0.0 }.max { $0.0 < $1.0 }
            return match.flatMap { context.namedColor($0.1) }
        }
        let map = ["green": Color.green, "yellow": Color.yellow, "red": Color.red]
        let best = (config["severity"]?.objectValue ?? [:]).compactMap { key, level -> (Double, Color)? in
            guard let color = map[key], let level = level.doubleValue, value >= level else { return nil }
            return (level, color)
        }.max { $0.0 < $1.0 }
        return best?.1
    }
}

/// `temperature-forecast` / `precipitation-forecast`: a compact forecast chart of a weather entity.
struct ForecastFeature: View {
    @Environment(DashboardContext.self) private var context
    let entityID: String
    let state: HAEntityState
    let config: JSONValue
    let precipitation: Bool
    let tint: Color
    @State private var forecast: [JSONValue] = []

    var body: some View {
        let type = Self.resolvedType(state, configured: config["forecast_type"]?.stringValue)
        let hourly = type == "hourly"
        let limit = hourly ? Int(config["hours_to_show"]?.doubleValue ?? 24) : Int(config["days_to_show"]?.doubleValue ?? 7) * (type == "twice_daily" ? 2 : 1)
        let items: [(date: Date, high: Double?, low: Double?, value: Double?)] = forecast.prefix(limit).compactMap { item in
            guard let date = item["datetime"]?.stringValue.flatMap({ try? Date($0, strategy: .iso8601) }) else { return nil }
            let precipitationKey = config["precipitation_type"]?.stringValue == "probability" ? "precipitation_probability" : "precipitation"
            return (date, item["temperature"]?.doubleValue, item["templow"]?.doubleValue, item[precipitationKey]?.doubleValue)
        }
        let color = config["color"]?.stringValue.flatMap { context.namedColor($0) } ?? (precipitation ? Color.blue : tint)
        Chart {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                if precipitation {
                    BarMark(x: .value("t", item.date, unit: hourly ? .hour : .day), y: .value("p", item.value ?? 0))
                        .foregroundStyle(color.gradient)
                } else if let high = item.high, let low = item.low, !hourly {
                    BarMark(x: .value("t", item.date, unit: .day), yStart: .value("low", low), yEnd: .value("high", high), width: .ratio(0.5))
                        .foregroundStyle(LinearGradient(colors: [.blue, .orange], startPoint: .bottom, endPoint: .top))
                        .clipShape(Capsule())
                } else if let high = item.high {
                    LineMark(x: .value("t", item.date), y: .value("temp", high))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(color)
                }
            }
        }
        .chartXAxis(config["show_labels"]?.boolValue == true ? .automatic : .hidden)
        .chartYAxis(.hidden)
        .frame(height: FeatureMetrics.height)
        .task(id: "\(entityID)|\(type)|\(context.client.connectionEpoch)") {
            do {
                for try await list in context.client.subscribeForecast(entityID: entityID, type: type) { forecast = list }
            } catch {
                forecast = []
            }
        }
    }

    /// `resolveForecastResolution`: the configured type when supported, else daily, twice daily, hourly.
    static func resolvedType(_ state: HAEntityState, configured: String?) -> String {
        let supportedFeatures = state.attributes["supported_features"]?.intValue ?? 0
        var supported: [String] = []
        if supportedFeatures & 1 != 0 { supported.append("daily") }
        if supportedFeatures & 4 != 0 { supported.append("twice_daily") }
        if supportedFeatures & 2 != 0 { supported.append("hourly") }
        if let configured, supported.contains(configured) { return configured }
        return supported.first ?? "daily"
    }
}

/// `area-controls`: toggles all lights / fans / switches / covers of a kind in an area.
struct AreaControlsFeature: View {
    @Environment(DashboardContext.self) private var context
    let areaID: String
    let config: JSONValue
    let excluded: Set<String>
    let inline: Bool

    static let symbols: [String: String] = [
        "light": "lightbulb.fill", "fan": "fan.fill", "switch": "light.switch.on.fill",
        "cover-shutter": "window.shade.closed", "cover-blind": "blinds.horizontal.closed", "cover-curtain": "curtains.closed",
        "cover-shade": "roller.shade.closed", "cover-awning": "awning.closed", "cover-garage": "door.garage.closed",
        "cover-gate": "door.sliding.right.hand.closed", "cover-door": "door.left.hand.closed", "cover-window": "window.vertical.closed",
        "cover-damper": "square.split.diagonal",
    ]

    var body: some View {
        // Only the area's entities are read, so the card redraws only when one of them changes.
        let registryOnly = StrategyContext(states: [:], registry: context.client.registry, translations: context.client.translations)
        let areaEntities = AreasStrategy.areaEntityIDs(areaID, excluding: excluded, context: registryOnly)
        let areaStates = Dictionary(uniqueKeysWithValues: areaEntities.compactMap { id in context.entities.state(id).map { (id, $0) } })
        let strategy = StrategyContext(states: areaStates, registry: context.client.registry, translations: context.client.translations)
        let configured = config["controls"]?.arrayValue
        let controls = (configured ?? AreasStrategy.areaControlDomains.map(JSONValue.string))
        let resolved: [(id: String, entities: [String], symbol: String, domain: String)] = controls.compactMap { control in
            if let id = control["entity_id"]?.stringValue {
                guard context.entities.state(id) != nil, !excluded.contains(id) else { return nil }
                return (id, [id], EntityIcon.symbol(icon: nil, state: context.entities.state(id), entityID: id), HAEntityID.domain(of: id))
            }
            guard let name = control.stringValue else { return nil }
            let entities = AreasStrategy.areaControlEntities(areaEntities, control: name, context: strategy)
            guard !entities.isEmpty else { return nil }
            return (name, entities, Self.symbols[name] ?? "square.grid.2x2", name.hasPrefix("cover") ? "cover" : name)
        }
        let shown = configured == nil ? Array(resolved.prefix(4)) : resolved
        HStack(spacing: 8) {
            ForEach(shown, id: \.id) { control in
                let states = control.entities.compactMap { context.entities.state($0) }
                let group = GroupState.compute(states)
                let active = group == "on" || group == "open" || group == "opening" || group == "closing"
                Button { GroupState.toggle(states, context: context) } label: {
                    Image(systemName: control.symbol)
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: inline ? FeatureMetrics.height : .infinity, minHeight: FeatureMetrics.height)
                        .frame(width: inline ? FeatureMetrics.height : nil)
                        .foregroundStyle(active ? Color.white : .secondary)
                        .background(active ? context.stateColor(states.first, entityID: control.entities[0]) : Color.secondary.opacity(0.15),
                                    in: RoundedRectangle(cornerRadius: FeatureMetrics.cornerRadius, style: .continuous))
                }
                .buttonStyle(PressableButtonStyle())
                .sensoryFeedback(.impact(weight: .light), trigger: active)
                .accessibilityLabel(control.id)
                .accessibilityValue(active ? String(localized: "Ein") : String(localized: "Aus"))
            }
        }
    }
}

/// `computeGroupEntitiesState` / `toggleGroupEntities` of the frontend.
enum GroupState {
    static func compute(_ states: [HAEntityState]) -> String {
        guard !states.isEmpty, !states.allSatisfy({ $0.state == "unavailable" }) else { return "unavailable" }
        guard states.contains(where: { $0.state != "unavailable" && $0.state != "unknown" }) else { return "unknown" }
        if states[0].domain == "cover" {
            for value in ["opening", "closing", "open"] where states.contains(where: { $0.state == value }) { return value }
            return "closed"
        }
        return states.contains { $0.state == "on" } ? "on" : "off"
    }

    @MainActor
    static func toggle(_ states: [HAEntityState], context: DashboardContext) {
        guard let first = states.first else { return }
        let state = compute(states)
        let isOn = state == "on" || state == "open"
        let domain = first.domain
        var service: String
        if domain == "cover" {
            service = state == "opening" || state == "closing" ? "stop_cover" : isOn ? "close_cover" : "open_cover"
        } else {
            service = isOn ? "turn_off" : "turn_on"
        }
        let ids = states.map { JSONValue.string($0.entityID) }
        context.run(HAServiceCall(domain: domain, service: service, data: [:], target: ["entity_id": .array(ids)]), entity: nil)
    }
}
