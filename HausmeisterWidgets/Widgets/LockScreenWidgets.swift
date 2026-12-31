import AppIntents
import HACore
import SwiftUI
import WidgetKit

// Lock-screen widgets, as the official app's "Gauge" and "Details" widgets.

struct GaugeWidgetIntent: nonisolated WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Anzeige"
    static let description = IntentDescription("Ein Zahlenwert als Ring zwischen Minimum und Maximum.")

    @Parameter(title: "Entität") var entity: HAEntityAppEntity?
    @Parameter(title: "Minimum", default: 0) var minimum: Double
    @Parameter(title: "Maximum", default: 100) var maximum: Double
}

nonisolated struct GaugeEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    let range: ClosedRange<Double>
}

nonisolated struct GaugeProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> GaugeEntry {
        GaugeEntry(date: .now, snapshot: WidgetLoader.placeholder(count: 1), range: 0...100)
    }

    func snapshot(for configuration: GaugeWidgetIntent, in context: Context) async -> GaugeEntry {
        if context.isPreview, configuration.entity == nil { return placeholder(in: context) }
        return await entry(configuration)
    }

    func timeline(for configuration: GaugeWidgetIntent, in context: Context) async -> Timeline<GaugeEntry> {
        Timeline(entries: [await entry(configuration)], policy: .after(.now.addingTimeInterval(widgetRefreshInterval)))
    }

    private func entry(_ configuration: GaugeWidgetIntent) async -> GaugeEntry {
        let low = min(configuration.minimum, configuration.maximum)
        let high = max(configuration.minimum, configuration.maximum, low + 1)
        return GaugeEntry(date: .now, snapshot: await WidgetLoader.load(configuration.entity.map { [$0.id] } ?? [], demo: DemoExamples.gauge[...]), range: low...high)
    }
}

struct GaugeWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: GaugeEntry

    var body: some View {
        if let item = entry.snapshot.items.first {
            let value = min(max(item.number ?? entry.range.lowerBound, entry.range.lowerBound), entry.range.upperBound)
            Gauge(value: value, in: entry.range) {
                Image(systemName: item.symbol)
            } currentValueLabel: {
                Text(item.number.map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "—")
            }
            .gaugeStyle(.accessoryCircular)
            .widgetURL(item.detailsURL)
        } else {
            Image(systemName: entry.snapshot.status == .notSignedIn ? "person.crop.circle.badge.exclamationmark" : "gauge.with.dots.needle.33percent")
                .font(.title2)
                .widgetURL(HADeepLink.open.url)
        }
    }
}

struct GaugeWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "gauge", intent: GaugeWidgetIntent.self, provider: GaugeProvider()) { entry in
            GaugeWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Anzeige")
        .description("Ein Sensorwert als Ring auf dem Sperrbildschirm.")
        .supportedFamilies([.accessoryCircular])
    }
}

struct DetailsWidgetIntent: nonisolated WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Details"
    static let description = IntentDescription("Bis zu drei Zustände als Text auf dem Sperrbildschirm.")

    @Parameter(title: "Entitäten", size: [.accessoryRectangular: 3, .accessoryInline: 1])
    var entities: [HAEntityAppEntity]?
}

nonisolated struct DetailsProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: WidgetLoader.placeholder(count: context.family == .accessoryInline ? 1 : 3))
    }

    func snapshot(for configuration: DetailsWidgetIntent, in context: Context) async -> SnapshotEntry {
        if context.isPreview, configuration.entities?.isEmpty ?? true { return placeholder(in: context) }
        return SnapshotEntry(date: .now, snapshot: await load(configuration, context.family))
    }

    func timeline(for configuration: DetailsWidgetIntent, in context: Context) async -> Timeline<SnapshotEntry> {
        snapshotTimeline(await load(configuration, context.family))
    }

    private func load(_ configuration: DetailsWidgetIntent, _ family: WidgetFamily) async -> WidgetSnapshot {
        await WidgetLoader.load(Array((configuration.entities ?? []).map(\.id).prefix(family == .accessoryInline ? 1 : 3)),
                                demo: DemoExamples.sensors.prefix(family == .accessoryInline ? 1 : 3))
    }
}

struct DetailsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        let items = entry.snapshot.items
        if family == .accessoryInline {
            if let item = items.first {
                Label("\(item.name): \(item.stateText)", systemImage: item.symbol)
            } else {
                Label("Hausmeister", systemImage: "house")
            }
        } else if items.isEmpty {
            Label(entry.snapshot.status == .notSignedIn ? "Anmelden" : "Bearbeiten", systemImage: "house")
                .font(.headline)
                .widgetURL(HADeepLink.open.url)
        } else {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(items) { item in
                    HStack(spacing: 4) {
                        Image(systemName: item.symbol).frame(width: 16)
                        Text(item.name).lineLimit(1)
                        Spacer(minLength: 2)
                        Text(item.stateText).fontWeight(.semibold).lineLimit(1)
                    }
                    .font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(items.count == 1 ? items[0].detailsURL : HADeepLink.open.url)
        }
    }
}

struct DetailsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "details", intent: DetailsWidgetIntent.self, provider: DetailsProvider()) { entry in
            DetailsWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Details")
        .description("Zustände als Text auf dem Sperrbildschirm.")
        .supportedFamilies([.accessoryRectangular, .accessoryInline])
    }
}
