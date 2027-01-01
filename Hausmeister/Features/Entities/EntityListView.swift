import HACore
import HARendering
import SwiftUI

/// All entities with their live state: searchable, sortable and filterable. A row opens the
/// same details as a card on a dashboard.
struct EntityListView: View {
    let client: HomeAssistantClient
    @State private var searchText = ""
    @State private var filter = EntityListFilter()
    @State private var showsFilter = false
    @AppStorage("entityListSort") private var sort = EntityListSort.name
    @AppStorage("entityListSortDescending") private var descending = false
    /// Computed outside `body`: reading every state there would re-render the whole list on
    /// each `state_changed`. Nil until the first run.
    @State private var result: Result?

    /// The sections with the order they were computed for, so headings and rows always match.
    private struct Result: Equatable {
        let order: Order
        let sections: [EntityListQuery.Section]
    }

    private struct Order: Hashable {
        let sort: EntityListSort
        let descending: Bool
    }

    private struct RefreshKey: Equatable {
        let query: EntityListQuery
        let ids: [String]
        let registry: HARegistry
        let translations: HATranslations
    }

    var body: some View {
        let store = client.entities
        let query = EntityListQuery(text: searchText, filter: filter, sort: sort, descending: descending)
        let shown = result?.sections.reduce(0) { $0 + $1.entityIDs.count } ?? store.count
        List {
            ForEach(result?.sections ?? []) { section in
                Section {
                    ForEach(section.entityIDs, id: \.self) { id in
                        NavigationLink {
                            EntityDetailsPage(client: client, entityID: id)
                        } label: {
                            EntityRow(entry: store.entry(id), translations: client.translations,
                                      precision: client.registry.entities[id]?.displayPrecision)
                        }
                        .swipeActions(edge: .leading) { favoriteButton(id) }
                        .contextMenu { favoriteButton(id) }
                    }
                } header: {
                    if let title = title(of: section) { Text(title) }
                }
            }
        }
        // A new order starts at the top instead of following the rows that were visible.
        .id(result?.order)
        // On its own view: `.id` replaces the list, and the disappearing old one would stop a
        // task attached to it for good.
        .background {
            Color.clear
                .task(id: RefreshKey(query: query, ids: store.entityIDs, registry: client.registry, translations: client.translations)) {
                    refresh(query)
                    // Order or membership follows the live states: catch up at a calm pace.
                    while query.dependsOnStates {
                        do { try await Task.sleep(for: .seconds(3)) } catch { return }
                        refresh(query)
                    }
                }
        }
        .overlay {
            if !store.hasSnapshot || result == nil {
                ProgressView()
            } else if shown == 0 {
                emptyView
            }
        }
        .searchable(text: $searchText, prompt: "Entität suchen")
        .navigationTitle("Entitäten (\(shown))")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                sortMenu
                Button { showsFilter = true } label: {
                    Label("Filter", systemImage: filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .accessibilityValue(filter.isActive ? Text("Aktiv") : Text("Aus"))
            }
        }
        .sheet(isPresented: $showsFilter) {
            EntityFilterSheet(client: client, filter: $filter)
        }
    }

    private func favoriteButton(_ id: String) -> some View {
        let isFavorite = FavoriteEntities.shared[client.server.id].contains(id)
        return Button(isFavorite ? "Aus Favoriten entfernen" : "Zu Favoriten", systemImage: isFavorite ? "star.slash" : "star") {
            FavoriteEntities.shared.toggle(id, home: client.server.id)
        }
        .tint(.yellow)
    }

    private func refresh(_ query: EntityListQuery) {
        let store = client.entities
        let translations = client.translations
        let sections = query.sections(of: store.entityIDs.compactMap(store.state), registry: client.registry,
                                      domainTitle: translations.entityTypeName)
        let new = Result(order: Order(sort: query.sort, descending: query.descending), sections: sections)
        if new != result { result = new }
    }

    private func title(of section: EntityListQuery.Section) -> String? {
        switch result?.order.sort {
        case .area: client.registry.areas[section.id] ?? String(localized: "Ohne Bereich")
        case .domain: client.translations.entityTypeName(section.id)
        default: nil
        }
    }

    @ViewBuilder
    private var emptyView: some View {
        if filter.isActive {
            ContentUnavailableView {
                Label("Keine passenden Entitäten", systemImage: "line.3.horizontal.decrease.circle")
            } actions: {
                Button("Filter zurücksetzen") { filter = EntityListFilter() }
            }
        } else if !searchText.isEmpty {
            ContentUnavailableView.search(text: searchText)
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sortieren nach", selection: Binding(get: { sort }, set: { new in
                sort = new
                descending = new.startsDescending
            })) {
                ForEach(EntityListSort.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Reihenfolge", selection: $descending) {
                Text(sort == .lastChanged ? "Älteste zuerst" : "Aufsteigend").tag(false)
                Text(sort == .lastChanged ? "Neueste zuerst" : "Absteigend").tag(true)
            }
        } label: {
            Label("Sortieren", systemImage: "arrow.up.arrow.down")
        }
        .pickerStyle(.inline)
    }
}

private extension EntityListSort {
    var title: LocalizedStringKey {
        switch self {
        case .name: "Name"
        case .entityID: "Entitäts-ID"
        case .area: "Bereich"
        case .domain: "Typ"
        case .lastChanged: "Zuletzt geändert"
        }
    }
}

private struct EntityRow: View {
    let entry: EntityStore.Entry
    let translations: HATranslations
    let precision: Int?

    var body: some View {
        HStack {
            Image(systemName: EntityIcon.symbol(icon: nil, state: entry.state, entityID: entry.id))
                .frame(width: 28)
                .foregroundStyle(.tint)
            VStack(alignment: .leading) {
                Text(entry.state?.friendlyName ?? entry.id).lineLimit(1)
                Text(entry.id).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            // Reads only this entry, so only this row re-renders on `state_changed`.
            Text(entry.state.map { translations.displayState($0, precision: precision) } ?? "—")
                .font(.callout.monospacedDigit())
                .foregroundStyle(entry.state?.isUnavailable == true ? .red : .secondary)
                .contentTransition(.numericText())
        }
    }
}
