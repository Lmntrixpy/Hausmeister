import HACore
import SwiftUI

/// The rows of a favourites list (app and watch): reorder, remove, add. For a `Section`.
struct FavoriteEntityRows: View {
    let ids: [String]
    let catalog: HAWidgetCatalog
    let update: ((inout [String]) -> Void) -> Void
    @State private var picking = false

    var body: some View {
        ForEach(ids, id: \.self) { id in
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
        .sheet(isPresented: $picking) {
            FavoriteEntityPicker(catalog: catalog, chosen: ids) { id in
                update { list in if !list.contains(id) { list.append(id) } }
            }
        }
    }
}

struct FavoriteEntityPicker: View {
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
