import AppIntents
import HACore
import SwiftUI
import WidgetKit

struct EntitiesWidgetIntent: nonisolated WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Entitäten"
    static let description = IntentDescription("Zeigt Geräte und Sensoren. Tippen schaltet Geräte und führt Skripte und Szenen aus.")

    @Parameter(title: "Entitäten", size: [.systemSmall: 3, .systemMedium: 6, .systemLarge: 12, .systemExtraLarge: 16])
    var entities: [HAEntityAppEntity]?
}

nonisolated struct EntitiesProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: WidgetLoader.placeholder(count: capacity(context.family)))
    }

    func snapshot(for configuration: EntitiesWidgetIntent, in context: Context) async -> SnapshotEntry {
        if context.isPreview, configuration.entities?.isEmpty ?? true { return placeholder(in: context) }
        return SnapshotEntry(date: .now, snapshot: await load(configuration, family: context.family))
    }

    func timeline(for configuration: EntitiesWidgetIntent, in context: Context) async -> Timeline<SnapshotEntry> {
        snapshotTimeline(await load(configuration, family: context.family))
    }

    private func load(_ configuration: EntitiesWidgetIntent, family: WidgetFamily) async -> WidgetSnapshot {
        await WidgetLoader.load(Array((configuration.entities ?? []).map(\.id).prefix(capacity(family))),
                                demo: DemoExamples.entities.prefix(capacity(family)))
    }

    func capacity(_ family: WidgetFamily) -> Int {
        switch family {
        case .systemSmall: 3
        case .systemMedium: 6
        case .systemLarge: 12
        default: 16
        }
    }
}

struct EntitiesWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        let snapshot = entry.snapshot
        if snapshot.items.isEmpty {
            WidgetStatusView(status: snapshot.status)
        } else {
            let columns = family == .systemSmall ? 1 : 2
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                ForEach(rows(snapshot.items, columns: columns), id: \.self) { row in
                    GridRow {
                        ForEach(row) { item in EntityRow(item: item) }
                        if row.count < columns { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(alignment: .topTrailing) { if snapshot.status == .offline { OfflineBadge() } }
        }
    }

    private func rows(_ items: [WidgetItem], columns: Int) -> [[WidgetItem]] {
        stride(from: 0, to: items.count, by: columns).map { Array(items[$0..<min($0 + columns, items.count)]) }
    }
}

struct EntitiesWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "entities", intent: EntitiesWidgetIntent.self, provider: EntitiesProvider()) { entry in
            EntitiesWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Entitäten")
        .description("Geräte und Sensoren mit ihrem Zustand. Tippen schaltet Geräte direkt.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
    }
}
