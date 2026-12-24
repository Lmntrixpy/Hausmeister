import HACore
import HARendering
import SwiftUI

/// All entities with their live state. Useful to verify the real-time sync.
struct EntityListView: View {
    let client: HomeAssistantClient
    @State private var searchText = ""

    var body: some View {
        let store = client.entities
        let ids = filteredIDs(store)
        List(ids, id: \.self) { id in
            EntityRow(entry: store.entry(id), translations: client.translations, precision: client.registry.entities[id]?.displayPrecision)
        }
        .overlay {
            if !store.hasSnapshot {
                ProgressView()
            } else if ids.isEmpty {
                ContentUnavailableView.search(text: searchText)
            }
        }
        .searchable(text: $searchText, prompt: "Entität suchen")
        .navigationTitle("Entitäten (\(store.count))")
    }

    private func filteredIDs(_ store: EntityStore) -> [String] {
        let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return store.entityIDs }
        return store.entityIDs.filter { id in
            id.lowercased().contains(query) || (store.state(id)?.friendlyName.lowercased().contains(query) ?? false)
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
