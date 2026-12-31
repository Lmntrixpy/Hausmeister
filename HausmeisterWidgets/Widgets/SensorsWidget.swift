import AppIntents
import HACore
import SwiftUI
import WidgetKit

struct SensorsWidgetIntent: nonisolated WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Sensoren"
    static let description = IntentDescription("Große Werte von bis zu vier Sensoren.")

    @Parameter(title: "Sensoren", size: [.systemSmall: 2, .systemMedium: 4, .systemLarge: 8])
    var sensors: [HAEntityAppEntity]?
}

nonisolated struct SensorsProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: WidgetLoader.placeholder(count: capacity(context.family)))
    }

    func snapshot(for configuration: SensorsWidgetIntent, in context: Context) async -> SnapshotEntry {
        if context.isPreview, configuration.sensors?.isEmpty ?? true { return placeholder(in: context) }
        return SnapshotEntry(date: .now, snapshot: await load(configuration, context.family))
    }

    func timeline(for configuration: SensorsWidgetIntent, in context: Context) async -> Timeline<SnapshotEntry> {
        snapshotTimeline(await load(configuration, context.family))
    }

    private func load(_ configuration: SensorsWidgetIntent, _ family: WidgetFamily) async -> WidgetSnapshot {
        await WidgetLoader.load(Array((configuration.sensors ?? []).map(\.id).prefix(capacity(family))),
                                demo: DemoExamples.sensors.prefix(capacity(family)))
    }

    func capacity(_ family: WidgetFamily) -> Int {
        switch family {
        case .systemSmall: 2
        case .systemMedium: 4
        default: 8
        }
    }
}

struct SensorsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        let items = entry.snapshot.items
        if items.isEmpty {
            WidgetStatusView(status: entry.snapshot.status)
        } else {
            let columns = family == .systemSmall ? 1 : 2
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .topLeading), count: columns), alignment: .leading, spacing: 10) {
                ForEach(items) { item in
                    Link(destination: item.detailsURL) {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(item.name, systemImage: item.symbol)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Text(item.stateText)
                                .font(.system(family == .systemSmall && items.count == 1 ? .largeTitle : .title2, design: .rounded).weight(.semibold))
                                .minimumScaleFactor(0.5)
                                .lineLimit(1)
                                .contentTransition(.numericText())
                                .widgetAccentable()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(alignment: .topTrailing) { if entry.snapshot.status == .offline { OfflineBadge() } }
        }
    }
}

struct SensorsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "sensors", intent: SensorsWidgetIntent.self, provider: SensorsProvider()) { entry in
            SensorsWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Sensoren")
        .description("Zeigt Messwerte groß an, z. B. Temperatur oder Verbrauch.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
