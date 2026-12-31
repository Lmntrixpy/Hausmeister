import AppIntents
import HACore
import SwiftUI
import WidgetKit

struct ActionsWidgetIntent: nonisolated WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Skripte und Szenen"
    static let description = IntentDescription("Knöpfe für Skripte, Szenen, Automationen und Tasten.")

    @Parameter(title: "Ausführen", size: [.systemSmall: 2, .systemMedium: 4, .systemLarge: 8, .systemExtraLarge: 12])
    var targets: [RunnableAppEntity]?
}

nonisolated struct ActionsProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: WidgetLoader.placeholder(count: capacity(context.family)))
    }

    func snapshot(for configuration: ActionsWidgetIntent, in context: Context) async -> SnapshotEntry {
        if context.isPreview, configuration.targets?.isEmpty ?? true { return placeholder(in: context) }
        return SnapshotEntry(date: .now, snapshot: await load(configuration, context.family))
    }

    func timeline(for configuration: ActionsWidgetIntent, in context: Context) async -> Timeline<SnapshotEntry> {
        snapshotTimeline(await load(configuration, context.family))
    }

    private func load(_ configuration: ActionsWidgetIntent, _ family: WidgetFamily) async -> WidgetSnapshot {
        await WidgetLoader.load(Array((configuration.targets ?? []).map(\.id).prefix(capacity(family))),
                                demo: DemoExamples.actions.prefix(capacity(family)))
    }

    func capacity(_ family: WidgetFamily) -> Int {
        switch family {
        case .systemSmall: 2
        case .systemMedium: 4
        case .systemLarge: 8
        default: 12
        }
    }
}

struct ActionsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        let items = entry.snapshot.items
        if items.isEmpty {
            WidgetStatusView(status: entry.snapshot.status)
        } else {
            let columns = family == .systemSmall ? 1 : 2
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
                ForEach(items) { item in
                    Button(intent: RunEntityIntent(entityID: item.id)) {
                        HStack(spacing: 8) {
                            Image(systemName: item.symbol)
                                .font(.subheadline.weight(.semibold))
                                .widgetAccentable()
                            Text(item.name)
                                .font(.caption.weight(.semibold))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.accentColor.opacity(0.16)))
                    }
                    .buttonStyle(.plain)
                    .disabled(!item.isAvailable && entry.snapshot.status == .ok)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

struct ActionsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "actions", intent: ActionsWidgetIntent.self, provider: ActionsProvider()) { entry in
            ActionsWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Skripte und Szenen")
        .description("Führt Skripte, Szenen und Automationen mit einem Tipp aus.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
    }
}
