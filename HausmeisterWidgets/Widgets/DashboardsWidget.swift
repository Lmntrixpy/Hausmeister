import AppIntents
import HACore
import SwiftUI
import WidgetKit

struct DashboardsWidgetIntent: nonisolated WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Dashboards"
    static let description = IntentDescription("Springt direkt in ein Dashboard der App.")

    @Parameter(title: "Dashboards", size: [.systemSmall: 2, .systemMedium: 4, .systemLarge: 8])
    var dashboards: [DashboardAppEntity]?
}

nonisolated struct DashboardsEntry: TimelineEntry {
    let date: Date
    let dashboards: [DashboardAppEntity]
}

nonisolated struct DashboardsProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DashboardsEntry {
        DashboardsEntry(date: .now, dashboards: [DashboardAppEntity(id: "lovelace", title: String(localized: "Übersicht"), icon: nil)])
    }

    func snapshot(for configuration: DashboardsWidgetIntent, in context: Context) async -> DashboardsEntry {
        entry(configuration, context.family)
    }

    func timeline(for configuration: DashboardsWidgetIntent, in context: Context) async -> Timeline<DashboardsEntry> {
        // Only titles; they change when the app rewrites the catalogue (which reloads widgets).
        Timeline(entries: [entry(configuration, context.family)], policy: .never)
    }

    private func entry(_ configuration: DashboardsWidgetIntent, _ family: WidgetFamily) -> DashboardsEntry {
        let limit = family == .systemSmall ? 2 : family == .systemMedium ? 4 : 8
        let known = Dictionary(IntentBackend.catalog.dashboards.map { ($0.id, $0) }) { a, _ in a }
        let chosen = (configuration.dashboards ?? []).map { known[$0.id].map(DashboardAppEntity.init) ?? $0 }
        let fallback = IntentBackend.catalog.dashboards.map(DashboardAppEntity.init)
        return DashboardsEntry(date: .now, dashboards: Array((chosen.isEmpty ? fallback : chosen).prefix(limit)))
    }
}

struct DashboardsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DashboardsEntry

    var body: some View {
        if entry.dashboards.isEmpty {
            WidgetStatusView(status: .notSignedIn)
        } else {
            let columns = family == .systemSmall ? 1 : 2
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
                ForEach(entry.dashboards, id: \.id) { dashboard in
                    Link(destination: HADeepLink.dashboard(dashboard.id, view: nil).url) {
                        HStack(spacing: 8) {
                            Image(systemName: dashboard.icon.flatMap(EntityIcon.mdi) ?? "rectangle.grid.2x2")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.tint)
                                .widgetAccentable()
                            Text(dashboard.title)
                                .font(.caption.weight(.semibold))
                                .lineLimit(2)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.fill.secondary))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

struct DashboardsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "dashboards", intent: DashboardsWidgetIntent.self, provider: DashboardsProvider()) { entry in
            DashboardsWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Dashboards")
        .description("Öffnet ein Dashboard mit einem Tipp.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
