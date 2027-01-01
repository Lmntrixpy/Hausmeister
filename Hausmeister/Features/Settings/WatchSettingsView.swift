import HACore
import SwiftUI

/// Settings → Apple Watch: connection state and the favourites the watch shows first.
struct WatchSettingsView: View {
    private var sync: WatchSync { WatchSync.shared }
    @State private var catalog = HAWidgetCatalogStore.active?.load() ?? .empty
    @State private var picking = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Status") {
                    Text(statusText)
                }
            } footer: {
                if sync.isPaired, !sync.isWatchAppInstalled, !sync.watchAppAsked {
                    Text("Installiere Hausmeister in der Watch-App des iPhone unter „Verfügbare Apps“. Danach öffne Hausmeister einmal auf der Watch.")
                } else {
                    Text("Die Watch bekommt Server und Anmeldung von diesem iPhone und fragt Home Assistant danach selbst ab, auch wenn das iPhone nicht in der Nähe ist.")
                }
            }
            Section {
                ForEach(sync.favorites, id: \.self) { id in
                    let entity = catalog.entity(id)
                    Label {
                        VStack(alignment: .leading) {
                            Text(entity?.name ?? id)
                            if let area = entity?.area {
                                Text(area).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } icon: {
                        Image(systemName: EntityIcon.symbol(icon: entity?.icon, state: nil, entityID: id))
                    }
                }
                .onDelete { offsets in update { $0.remove(atOffsets: offsets) } }
                .onMove { from, to in update { $0.move(fromOffsets: from, toOffset: to) } }
                Button {
                    picking = true
                } label: {
                    Label("Hinzufügen", systemImage: "plus.circle.fill")
                }
            } header: {
                Text("Favoriten")
            } footer: {
                Text("Erscheinen auf der Watch zuerst. Tippen schaltet oder führt aus, Wischen öffnet die Details.")
                if HAServerStore().homes().count > 1 { Text("Jedes Zuhause hat eigene Favoriten.") }
            }
        }
        .navigationTitle("Apple Watch")
        .toolbar { EditButton() }
        .sheet(isPresented: $picking) {
            WatchFavoritePicker(catalog: catalog, chosen: sync.favorites) { id in
                update { list in if !list.contains(id) { list.append(id) } }
            }
        }
        .onAppear { sync.activate() }
    }

    private var statusText: LocalizedStringKey {
        if !sync.isPaired { return "Keine Apple Watch gekoppelt" }
        // iOS reports a fresh install late; a watch that already asked us is clearly there.
        if !sync.isWatchAppInstalled, !sync.watchAppAsked { return "App nicht auf der Watch installiert" }
        return "Verbunden"
    }

    private func update(_ change: (inout [String]) -> Void) {
        var list = sync.favorites
        change(&list)
        sync.setFavorites(list)
    }
}

private struct WatchFavoritePicker: View {
    let catalog: HAWidgetCatalog
    let chosen: [String]
    let add: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var matches: [HAWidgetCatalog.Entity] {
        let all = catalog.entities(domains: nil).filter { !chosen.contains($0.id) }
        guard !query.isEmpty else { return all }
        return all.filter {
            $0.name.localizedStandardContains(query) || $0.id.localizedStandardContains(query)
                || ($0.area?.localizedStandardContains(query) ?? false)
        }
    }

    var body: some View {
        NavigationStack {
            List(matches) { entity in
                Button {
                    add(entity.id)
                    dismiss()
                } label: {
                    Label {
                        VStack(alignment: .leading) {
                            Text(entity.name).foregroundStyle(.primary)
                            Text(entity.area ?? entity.id).font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: EntityIcon.symbol(icon: entity.icon, state: nil, entityID: entity.id))
                    }
                }
            }
            .searchable(text: $query)
            .navigationTitle("Favorit hinzufügen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
            }
        }
    }
}
