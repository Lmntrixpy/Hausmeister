import HACore
import SwiftUI

/// Filters of the entity list; changes apply immediately.
struct EntityFilterSheet: View {
    let client: HomeAssistantClient
    @Binding var filter: EntityListFilter
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let ids = client.entities.entityIDs
        let registry = client.registry
        NavigationStack {
            Form {
                Section {
                    Picker("Status", selection: $filter.status) {
                        Text("Alle").tag(EntityListFilter.Status?.none)
                        ForEach(EntityListFilter.Status.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                    }
                } footer: {
                    Text("„Aktiv“ und „Inaktiv“ zeigen nur Entitäten, die ein- und ausgeschaltet sein können, also keine Sensoren.")
                }
                Section {
                    FilterChoiceLink(title: "Typ", selection: $filter.domains,
                                     options: options(ids, key: HAEntityID.domain(of:), title: client.translations.entityTypeName))
                    FilterChoiceLink(title: "Bereich", selection: $filter.areas,
                                     options: options(ids, key: { registry.areaID(of: $0) ?? EntityListFilter.noArea },
                                                      title: { registry.areas[$0] ?? String(localized: "Ohne Bereich") }))
                    FilterChoiceLink(title: "Gerät", selection: $filter.devices,
                                     options: options(ids, key: { registry.entities[$0]?.deviceID ?? EntityListFilter.noDevice },
                                                      title: { $0.isEmpty ? String(localized: "Ohne Gerät") : registry.devices[$0]?.name ?? $0 }))
                    FilterChoiceLink(title: "Integration", selection: $filter.platforms,
                                     options: options(ids, key: { registry.entities[$0]?.platform },
                                                      title: client.translations.entityTypeName))
                }
                Section {
                    Toggle("Nur Hauptentitäten", isOn: $filter.hidesAuxiliary)
                } footer: {
                    Text("Blendet Konfigurations-, Diagnose- und versteckte Entitäten aus.")
                }
            }
            .navigationTitle("Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Zurücksetzen") { filter = EntityListFilter() }
                        .disabled(!filter.isActive)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// The values that occur, with the number of entities each.
    private func options(_ ids: [String], key: (String) -> String?, title: (String) -> String) -> [FilterOption] {
        ids.reduce(into: [String: Int]()) { counts, id in
            if let key = key(id) { counts[key, default: 0] += 1 }
        }
        .map { FilterOption(id: $0.key, title: title($0.key), count: $0.value) }
        .sorted {
            // "Ohne Bereich" and "Ohne Gerät" last.
            if $0.id.isEmpty != $1.id.isEmpty { return $1.id.isEmpty }
            let order = $0.title.localizedStandardCompare($1.title)
            // Devices can share a name; keep their order stable.
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
}

private struct FilterOption: Identifiable {
    let id: String
    let title: String
    let count: Int
}

/// A row showing the current choice; opens the list to pick several values.
private struct FilterChoiceLink: View {
    let title: LocalizedStringKey
    @Binding var selection: Set<String>
    let options: [FilterOption]

    var body: some View {
        NavigationLink {
            FilterChoiceList(title: title, selection: $selection, options: options)
        } label: {
            LabeledContent(title) {
                if selection.isEmpty {
                    Text("Alle")
                } else {
                    Text(options.filter { selection.contains($0.id) }.map(\.title).joined(separator: ", ")).lineLimit(1)
                }
            }
        }
    }
}

private struct FilterChoiceList: View {
    let title: LocalizedStringKey
    @Binding var selection: Set<String>
    let options: [FilterOption]
    @State private var searchText = ""

    var body: some View {
        let needle = searchText.trimmingCharacters(in: .whitespaces)
        let shown = needle.isEmpty ? options : options.filter { $0.title.localizedStandardContains(needle) }
        List(shown) { option in
            let selected = selection.contains(option.id)
            Button {
                if selected { selection.remove(option.id) } else { selection.insert(option.id) }
            } label: {
                HStack {
                    Text(option.title).foregroundStyle(Color.primary)
                    Spacer()
                    Text(option.count.formatted()).foregroundStyle(Color.secondary).monospacedDigit()
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .opacity(selected ? 1 : 0)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
        .overlay { if shown.isEmpty { ContentUnavailableView.search(text: searchText) } }
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private extension EntityListFilter.Status {
    var title: LocalizedStringKey {
        switch self {
        case .active: "Aktiv"
        case .inactive: "Inaktiv"
        case .unavailable: "Nicht verfügbar"
        }
    }
}
