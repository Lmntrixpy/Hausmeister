import AppIntents
import HACore
import HADashboard
import SwiftUI
import WidgetKit

/// Complications and Smart Stack widgets of the watch app. Like the iPhone widgets they
/// fetch their own states over REST (`HAExtensionSession`) with what the watch app keeps in
/// the App Group: server, credentials, catalogue and favourites. Offline they show "—".
@main
struct HausmeisterWatchWidgets: WidgetBundle {
    var body: some Widget {
        EntityComplication()
        FavoritesWidget()
        AppComplication()
    }
}

// MARK: - Data

/// One entity as a complication shows it.
nonisolated struct ComplicationItem: Hashable {
    let id: String
    let name: String
    let symbol: String
    let stateText: String
    let isActive: Bool
    let isAvailable: Bool

    var url: URL { HADeepLink.entity(id).url }
}

nonisolated enum ComplicationStatus: Hashable {
    case ok, notSignedIn, offline
}

nonisolated enum ComplicationData {
    static let favoritesKey = "Hausmeister.watchFavorites"
    /// Domains whose "active" state is just "has a value": shown untinted.
    static let neutralDomains: Set<String> = ["sensor", "weather", "sun", "number", "input_number", "input_select", "select",
                                              "input_text", "text", "event", "button", "input_button", "scene"]

    static var catalog: HAWidgetCatalog { HAWidgetCatalogStore().load() ?? .empty }
    static var favorites: [String] { HASharedContainer.defaults.stringArray(forKey: favoritesKey) ?? [] }

    static func load(_ ids: [String]) async -> (items: [ComplicationItem], status: ComplicationStatus) {
        let catalog = catalog
        guard !ids.isEmpty else { return ([], .ok) }
        guard let session = try? await HAExtensionSession.current() else {
            return (ids.map { item($0, state: nil, catalog: catalog) }, .notSignedIn)
        }
        do {
            let states = try await session.states(ids)
            return (ids.map { item($0, state: states[$0], catalog: catalog) }, .ok)
        } catch {
            return (ids.map { item($0, state: nil, catalog: catalog) }, .offline)
        }
    }

    static func item(_ id: String, state: HAEntityState?, catalog: HAWidgetCatalog) -> ComplicationItem {
        let entry = catalog.entity(id)
        let domain = HAEntityID.domain(of: id)
        return ComplicationItem(
            id: id,
            name: entry?.name ?? state?.friendlyName ?? id,
            symbol: EntityIcon.symbol(icon: entry?.icon, state: state, entityID: id),
            stateText: state.map { catalog.stateTranslations.displayState($0, precision: entry?.precision) } ?? "—",
            isActive: HAEntityState.isActive(state) && !neutralDomains.contains(domain),
            isAvailable: state.map { !$0.isUnavailable } ?? false
        )
    }

    static func placeholder(_ index: Int = 0) -> ComplicationItem {
        ComplicationItem(id: "light.placeholder_\(index)", name: String(localized: "Licht"), symbol: "lightbulb.fill",
                         stateText: String(localized: "Ein"), isActive: true, isAvailable: true)
    }
}

// MARK: - Entity picker

/// An entity from the catalogue the watch app received from the iPhone.
nonisolated struct WatchEntityAppEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Entität"
    static let defaultQuery = WatchEntityQuery()

    let id: String
    let name: String
    let icon: String?
    let area: String?

    init(id: String, name: String, icon: String?, area: String?) {
        self.id = id
        self.name = name
        self.icon = icon
        self.area = area
    }

    init(_ entity: HAWidgetCatalog.Entity) {
        self.init(id: entity.id, name: entity.name, icon: entity.icon, area: entity.area)
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(area ?? id)",
                              image: .init(systemName: EntityIcon.symbol(icon: icon, state: nil, entityID: id)))
    }
}

nonisolated struct WatchEntityQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [WatchEntityAppEntity] {
        let catalog = ComplicationData.catalog
        return identifiers.map { id in
            catalog.entity(id).map(WatchEntityAppEntity.init) ?? WatchEntityAppEntity(id: id, name: id, icon: nil, area: nil)
        }
    }

    func entities(matching string: String) async throws -> [WatchEntityAppEntity] {
        ComplicationData.catalog.entities(domains: nil)
            .filter { $0.name.localizedStandardContains(string) || $0.id.localizedStandardContains(string) }
            .map(WatchEntityAppEntity.init)
    }

    /// Favourites first, then everything else.
    func suggestedEntities() async throws -> [WatchEntityAppEntity] {
        let catalog = ComplicationData.catalog
        let favorites = ComplicationData.favorites
        let rest = catalog.entities(domains: nil).filter { !favorites.contains($0.id) }
        return (favorites.compactMap(catalog.entity) + rest).map(WatchEntityAppEntity.init)
    }
}

// MARK: - Entity complication

struct EntityComplicationIntent: nonisolated WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Entität"
    static let description = IntentDescription("Zustand einer Entität auf dem Zifferblatt.")

    @Parameter(title: "Entität") var entity: WatchEntityAppEntity?

    init() {}

    init(entity: WatchEntityAppEntity) {
        self.entity = entity
    }
}

nonisolated struct EntityEntry: TimelineEntry {
    let date: Date
    let item: ComplicationItem?
    let status: ComplicationStatus
}

nonisolated struct EntityComplicationProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> EntityEntry {
        EntityEntry(date: .now, item: ComplicationData.placeholder(), status: .ok)
    }

    func snapshot(for configuration: EntityComplicationIntent, in context: Context) async -> EntityEntry {
        if context.isPreview, configuration.entity == nil { return placeholder(in: context) }
        return await entry(for: configuration)
    }

    func timeline(for configuration: EntityComplicationIntent, in context: Context) async -> Timeline<EntityEntry> {
        Timeline(entries: [await entry(for: configuration)], policy: .after(.now.addingTimeInterval(15 * 60)))
    }

    /// watchOS offers configurable complications as ready-made choices: one per favourite.
    func recommendations() -> [AppIntentRecommendation<EntityComplicationIntent>] {
        let catalog = ComplicationData.catalog
        return ComplicationData.favorites.compactMap(catalog.entity).map { entity in
            AppIntentRecommendation(intent: EntityComplicationIntent(entity: WatchEntityAppEntity(entity)),
                                    description: Text(entity.name))
        }
    }

    private func entry(for configuration: EntityComplicationIntent) async -> EntityEntry {
        guard let id = configuration.entity?.id else { return EntityEntry(date: .now, item: nil, status: .ok) }
        let result = await ComplicationData.load([id])
        return EntityEntry(date: .now, item: result.items.first, status: result.status)
    }
}

struct EntityComplication: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "watch.entity", intent: EntityComplicationIntent.self, provider: EntityComplicationProvider()) { entry in
            EntityComplicationView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Entität")
        .description("Zustand einer Entität. Tippen öffnet die Details.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryInline, .accessoryRectangular])
    }
}

struct EntityComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: EntityEntry

    var body: some View {
        if let item = entry.item {
            content(item)
                .widgetURL(item.url)
        } else {
            Image(systemName: "house.fill")
                .widgetLabel("Hausmeister")
        }
    }

    @ViewBuilder
    private func content(_ item: ComplicationItem) -> some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: item.symbol)
                        .font(.system(size: 16, weight: .semibold))
                        .widgetAccentable(item.isActive)
                    Text(item.stateText)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(.horizontal, 3)
                }
            }
        case .accessoryCorner:
            Image(systemName: item.symbol)
                .font(.system(size: 20, weight: .semibold))
                .widgetAccentable(item.isActive)
                .widgetLabel(item.stateText)
        case .accessoryInline:
            Label("\(item.name): \(item.stateText)", systemImage: item.symbol)
        default:
            ItemRow(item: item, prominent: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Icon, name and state in one line; the rectangular complications are built from it.
private struct ItemRow: View {
    let item: ComplicationItem
    var prominent = false

    var body: some View {
        if prominent {
            HStack(spacing: 6) {
                Image(systemName: item.symbol)
                    .font(.title3)
                    .widgetAccentable(item.isActive)
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.name)
                        .font(.headline)
                        .lineLimit(1)
                    Text(item.stateText)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        } else {
            HStack(spacing: 4) {
                Image(systemName: item.symbol)
                    .frame(width: 16)
                    .widgetAccentable(item.isActive)
                Text(item.name)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text(item.stateText)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            .font(.footnote)
        }
    }
}

// MARK: - Favourites

nonisolated struct FavoritesEntry: TimelineEntry {
    let date: Date
    let items: [ComplicationItem]
    let status: ComplicationStatus
}

nonisolated struct FavoritesProvider: TimelineProvider {
    func placeholder(in context: Context) -> FavoritesEntry {
        FavoritesEntry(date: .now, items: (0..<3).map(ComplicationData.placeholder), status: .ok)
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (FavoritesEntry) -> Void) {
        Task { completion(await entry()) }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<FavoritesEntry>) -> Void) {
        Task { completion(Timeline(entries: [await entry()], policy: .after(.now.addingTimeInterval(15 * 60)))) }
    }

    private func entry() async -> FavoritesEntry {
        let result = await ComplicationData.load(Array(ComplicationData.favorites.prefix(3)))
        return FavoritesEntry(date: .now, items: result.items, status: result.status)
    }
}

struct FavoritesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "watch.favorites", provider: FavoritesProvider()) { entry in
            FavoritesWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Favoriten")
        .description("Die ersten drei Watch-Favoriten.")
        .supportedFamilies([.accessoryRectangular])
    }
}

struct FavoritesWidgetView: View {
    let entry: FavoritesEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if entry.status == .notSignedIn {
                Text("Hausmeister").font(.headline)
                Text("Auf dem iPhone anmelden").font(.footnote).foregroundStyle(.secondary)
            } else if entry.items.isEmpty {
                Text("Favoriten").font(.headline)
                Text("Auf dem iPhone wählen").font(.footnote).foregroundStyle(.secondary)
            } else {
                ForEach(entry.items, id: \.id) { item in
                    ItemRow(item: item)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - App

nonisolated struct AppEntry: TimelineEntry {
    let date: Date
}

nonisolated struct AppProvider: TimelineProvider {
    func placeholder(in context: Context) -> AppEntry { AppEntry(date: .now) }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (AppEntry) -> Void) {
        completion(AppEntry(date: .now))
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<AppEntry>) -> Void) {
        completion(Timeline(entries: [AppEntry(date: .now)], policy: .never))
    }
}

/// Opens the app from the watch face.
struct AppComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "watch.app", provider: AppProvider()) { _ in
            AppComplicationView()
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Hausmeister")
        .description("Öffnet die App.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner])
    }
}

struct AppComplicationView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if family == .accessoryCorner {
            Image(systemName: "house.fill")
                .font(.system(size: 20, weight: .semibold))
                .widgetAccentable()
                .widgetLabel("Hausmeister")
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "house.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .widgetAccentable()
            }
        }
    }
}
